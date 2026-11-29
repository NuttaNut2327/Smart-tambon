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
    assert_match "ข้อมูลจ่ายจริงถึง Q1", response.body
    assert_match "ยังไม่อนุมัติ", response.body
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

  test "actual mode shows actual totals and negative balance is red" do
    seed_year(2570, planned: { "tax" => 100 }, q1: { "central" => 300 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570, mode: "actual")
    assert_select "a.finance-mode.active", text: /จ่ายจริง/
    assert_select ".finance-card .negative"
  end

  test "amendments are noted on the planned cards and the change percent needs compare" do
    budget = seed_year(2570, planned: { "central" => 1000 })
    FiscalYearBudgetWorkflow.new(budget, @users[:admin]).add_amendment!(
      kind: "transfer", occurred_on: "2027-01-05", from_category: "central", to_category: "investment", amount: "200"
    )
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570)
    assert_no_match "% เปลี่ยนแปลง", response.body
    seed_year(2569, q4: { "central" => 200 })
    get project_finance_overview_path(fiscal_year: 2570, compare: 2569)
    assert_match "% เปลี่ยนแปลง", response.body
  end

  test "missing quarters are labelled" do
    seed_year(2560, planned: { "central" => 100 })
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2560)
    assert_match "ยังไม่ได้กรอก Q1", response.body
  end

  private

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
