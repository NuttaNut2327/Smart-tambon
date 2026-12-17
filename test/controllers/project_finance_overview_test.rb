require "test_helper"
require_relative "../support/finance_fixtures"

class ProjectFinanceOverviewTest < ActionDispatch::IntegrationTest
  include FinanceFixtures

  setup { @users = finance_org }
  teardown { cleanup_finance_org(@users) }

  test "overview shows cards, spend table and as-of note" do
    seed_year(2570, planned: { "central" => 1000 }, q1: { "central" => 250, "tax" => 400 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570)
    assert_response :success
    assert_select ".finance-card", minimum: 4
    assert_select "td", text: "งบกลาง"
    assert_select ".finance-note", text: /ข้อมูลจ่ายจริงถึง\s+Q1/
    assert_match "ยังไม่อนุมัติ", response.body
  end

  test "overview draws the Sankey when there are figures and an empty-state note otherwise" do
    seed_year(2570, planned: { "tax" => 2_000_000, "central" => 1_500_000 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570)
    assert_select "svg.sankey[role=img][aria-label]" do
      assert_select "path.sankey-link", minimum: 1
      assert_select "path.sankey-link title", text: /ภาษี|รายได้จัดเก็บเอง/
    end
    assert_select "svg.sankey text", text: "รวม 2.0 ล้านบาท"

    seed_year(2569, planned: {})
    get project_finance_overview_path(fiscal_year: 2569)
    assert_response :success
    assert_select "svg.sankey", count: 0
    assert_select ".sankey-empty", text: /ยังไม่มีตัวเลขสำหรับแผนภาพ/
  end

  test "compare adds compare columns; missing or same compare year is ignored" do
    seed_year(2570, q1: { "central" => 250 })
    seed_year(2569, q4: { "central" => 200 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570, compare: 2569)
    assert_select "th", text: /2569/
    assert_select "th.compare-col"
    get project_finance_overview_path(fiscal_year: 2570, compare: 2560)
    assert_response :success
    assert_select "th", text: /2560/, count: 0
    get project_finance_overview_path(fiscal_year: 2570, compare: 2570)
    assert_select "th.compare-col", count: 0
  end

  test "empty year shows start button" do
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2571)
    assert_response :success
    assert_select "a[href=?]", project_finance_edit_budget_path(2571), text: /เริ่มกรอกปีงบ 2571/
  end

  test "year dropdown includes selected empty year and new year opens its entry page" do
    seed_year(2569, planned: { "central" => 100 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2572)

    assert_response :success
    assert_select "form.finance-year-form select[name='fiscal_year'] option[value='2572'][selected]"
    assert_select "form.finance-year-form select[name='fiscal_year'] option[value='2569']"
    assert_select "form.finance-new-year-form[action='#{project_finance_new_budget_path}'] input[name='fiscal_year'][type='number']"

    get project_finance_new_budget_path(fiscal_year: 2572)
    assert_redirected_to project_finance_edit_budget_path(2572)
    follow_redirect!
    assert_response :success
    assert_select "h1", text: /2572/
    assert FiscalYearBudget.real_for(@users[:staff].organization_key, 2572)
  end

  test "investment row links to projects tab filtered by year" do
    seed_year(2570, planned: { "investment" => 10 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570)
    assert_select "a[href=?]", projects_path(fiscal_year: 2570)
  end

  test "system admin without switching sees the switch hint only" do
    sign_in @users[:system_admin]
    get project_finance_overview_path
    assert_response :success
    assert_select "a[href=?]", admin_organizations_path
    assert_select ".finance-card", count: 0
  end

  test "another organization's figures are never shown" do
    seed_year(2570, planned: { "central" => 123_456 })
    sign_in @users[:other_admin]
    get project_finance_overview_path(fiscal_year: 2570)
    assert_no_match "123,456", response.body
  end

  test "invalid year falls back to the current fiscal year and unknown mode to planned" do
    seed_year(Project.current_fiscal_year, planned: { "central" => 100 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: "abc", mode: "weird")
    assert_response :success
    assert_select "h1", text: /#{Project.current_fiscal_year}/
    assert_select "a.finance-mode.active", text: /ตามข้อบัญญัติ/
  end

  test "planned cards show revised totals with the original and adjustment note; actual cards show actuals" do
    budget = seed_year(2570, planned: { "tax" => 5000, "central" => 1000 }, q1: { "central" => 300, "tax" => 700 })
    FiscalYearBudgetWorkflow.new(budget, @users[:admin]).add_amendment!(
      kind: "supplementary", occurred_on: "2027-01-05", to_category: "investment", amount: "250"
    )
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570)
    assert_select "a.finance-mode.active", text: /ตามข้อบัญญัติ/
    assert_equal "รายจ่าย 1,250.00 ตั้งต้น 1,000.00 · ปรับ +250.00", card_text("รายจ่าย")
    assert_equal "รายรับ 5,000.00", card_text("รายรับ")
    assert_match(/^คงเหลือ 3,750\.00/, card_text("คงเหลือ"))
    assert_select "td.numeric", text: "1,250.00"

    get project_finance_overview_path(fiscal_year: 2570, mode: "actual")
    assert_select "a.finance-mode.active", text: /จ่ายจริง/
    assert_equal "รายจ่าย 300.00", card_text("รายจ่าย")
    assert_equal "รายรับ 700.00", card_text("รายรับ")
    assert_match(/^คงเหลือ 400\.00/, card_text("คงเหลือ"))
    assert_select ".finance-card .negative", count: 0
  end

  test "negative actual balance is red" do
    seed_year(2570, planned: { "tax" => 100 }, q1: { "central" => 300 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570, mode: "actual")
    assert_select ".finance-card .negative", text: /300\.00/
  end

  test "change percent card needs compare" do
    seed_year(2570, planned: { "central" => 1000 }, q1: { "central" => 300 })
    seed_year(2569, q4: { "central" => 200 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570)
    assert_no_match "% เปลี่ยนแปลง", response.body
    get project_finance_overview_path(fiscal_year: 2570, compare: 2569)
    assert_equal "% เปลี่ยนแปลง +50.0% รายจ่ายจริงเทียบปี 2569", card_text("% เปลี่ยนแปลง")
  end

  test "slow spending row gets the warning and others do not" do
    seed_year(2570, planned: { "investment" => 1000, "central" => 1000 }, q1: { "investment" => 100, "central" => 900 })
    sign_in @users[:staff]
    travel_to Date.new(2027, 1, 15) do
      get project_finance_overview_path(fiscal_year: 2570)
    end
    assert_select "td", text: /เบิกจ่ายช้า/
    assert_select "tr", text: /งบลงทุน.*เบิกจ่ายช้า/m do |rows|
      assert_equal 1, rows.size
    end
    assert_select "tr", text: /งบกลาง.*เบิกจ่ายช้า/m, count: 0
    assert_select "tr", text: /งบกลาง.*900\.00.*90\.0%/m
  end

  test "another organization's compare year is ignored" do
    seed_year(2569, planned: { "central" => 987_654 }, q4: { "central" => 987_654 })
    other = @users[:other_admin]
    budget = FiscalYearBudget.build_for(organization_key: other.organization_key, fiscal_year: 2570, user: other).tap(&:save!)
    FiscalYearBudgetWorkflow.new(budget, other).update_values!("plan" => { "central" => "10" })
    sign_in other
    get project_finance_overview_path(fiscal_year: 2570, compare: 2569)
    assert_response :success
    assert_select "th.compare-col", count: 0
    assert_no_match "987,654", response.body
  end

  test "missing quarters are labelled" do
    seed_year(2560, planned: { "central" => 100 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2560)
    assert_match "ยังไม่ได้กรอก Q1", response.body
  end

  private

  def card_text(label)
    card = css_select(".finance-card").find { |node| node.at_css("span").text == label }
    card.element_children.map(&:text).join(" ").squish
  end

  def seed_year(year, planned: {}, **quarters)
    budget = FiscalYearBudget.build_for(organization_key: @users[:admin].organization_key, fiscal_year: year, user: @users[:admin])
    budget.save!
    values = { "plan" => planned.transform_values(&:to_s) }
    quarters.each { |quarter, figures| values[quarter.to_s] = figures.transform_values(&:to_s) }
    values.reject! { |_, figures| figures.empty? }
    FiscalYearBudgetWorkflow.new(budget, @users[:admin]).update_values!(values)
    budget.reload
  end
end
