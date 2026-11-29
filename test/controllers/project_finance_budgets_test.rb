require "test_helper"
require_relative "../support/finance_fixtures"
require_relative "../support/object_store_stub"

class ProjectFinanceBudgetsTest < ActionDispatch::IntegrationTest
  include FinanceFixtures
  include ObjectStoreStub

  setup { @users = finance_org }
  teardown do
    restore_object_store
    cleanup_finance_org(@users)
  end

  test "staff saves figures with commas and sees them again" do
    sign_in @users[:staff]
    get project_finance_edit_budget_path(2570)
    assert_response :success
    version = css_select("input[name=version]").first["value"]
    patch project_finance_budget_path(2570), params: { version:, values: { plan: { tax: "1,500,000.50" } } }
    assert_redirected_to project_finance_edit_budget_path(2570)
    assert_equal BigDecimal("1500000.5"), FiscalYearBudget.for_organization(@users[:staff].organization_key, 2570).line("tax").planned
    follow_redirect!
    assert_select "input[name='values[plan][tax]'][value='1500000.50']"
  end

  test "stale form is rejected instead of overwriting" do
    sign_in @users[:staff]
    get project_finance_edit_budget_path(2570)
    stale = css_select("input[name=version]").first["value"]
    patch project_finance_budget_path(2570), params: { version: stale, values: { plan: { tax: "1" } } }
    patch project_finance_budget_path(2570), params: { version: stale, values: { plan: { tax: "2" } } }
    assert_response :unprocessable_entity
    assert_select ".cctv-flash.alert", text: /ข้อมูลถูกแก้โดยผู้อื่น/
    assert_select "input[name='values[plan][tax]'][value='2']"
    assert_equal 1, FiscalYearBudget.last.line("tax").planned.to_i
  end

  test "a parse error re-renders the page with every typed value kept" do
    sign_in @users[:staff]
    get project_finance_edit_budget_path(2570)
    version = css_select("input[name=version]").first["value"]
    patch project_finance_budget_path(2570), params: { version:, values: { plan: { tax: "1,234", fees: "abc" }, q1: { central: "50" } } }
    assert_response :unprocessable_entity
    assert_select ".cctv-flash.alert", text: /ตัวเลขไม่ถูกต้อง: #{FiscalYearBudget::CATEGORIES['fees']}/
    assert_select "input[name='values[plan][tax]'][value='1,234']"
    assert_select "input[name='values[plan][fees]'][value='abc']"
    assert_select "input[name='values[q1][central]'][value='50']"
    assert_select "form.finance-entry-form[data-finance-dirty=true]"
    assert_nil FiscalYearBudget.last.line("tax").planned
  end

  test "a negative value is reported with the category label" do
    sign_in @users[:staff]
    get project_finance_edit_budget_path(2570)
    version = css_select("input[name=version]").first["value"]
    patch project_finance_budget_path(2570), params: { version:, values: { plan: { tax: "-5" } } }
    assert_response :unprocessable_entity
    assert_select ".cctv-flash.alert", text: "ตัวเลขไม่ถูกต้อง: #{FiscalYearBudget::CATEGORIES['tax']}"
    assert_select "input[name='values[plan][tax]'][value='-5']"
  end

  test "other forms on the entry page warn before discarding unsaved figures" do
    seed_q1(central: 100)
    sign_in @users[:admin]
    get project_finance_edit_budget_path(2570)
    assert_select "form.finance-entry-form[data-finance-entry-form]"
    assert_select "form.finance-entry-form[data-finance-dirty]", count: 0
    assert_includes response.body, "มีตัวเลขที่ยังไม่ได้บันทึก ต้องการทิ้งการแก้ไขหรือไม่?"
  end

  test "transition forms carry the version the page was rendered from" do
    budget = seed_q1(central: 100)
    sign_in @users[:admin]
    get project_finance_edit_budget_path(2570)
    %w[submit approve].each do |transition|
      assert_select "form[action='#{project_finance_period_transition_path(2570, 'q1', transition)}'] input[name=version][value='#{budget.reload.revision}']"
    end
    FiscalYearBudgetWorkflow.new(budget.reload, @users[:admin]).submit!("q1", confirmed: true)
    get project_finance_edit_budget_path(2570)
    assert_select "form[action='#{project_finance_period_transition_path(2570, 'q1', 'return')}'] input[name=version][value='#{budget.reload.revision}']"
    FiscalYearBudgetWorkflow.new(budget.reload, @users[:admin]).approve!("q1", confirmed: true)
    get project_finance_edit_budget_path(2570)
    assert_select "form[action='#{project_finance_period_transition_path(2570, 'q1', 'unlock')}'] input[name=version][value='#{budget.reload.revision}']"
  end

  test "a stale approve leaves the period in draft" do
    budget = seed_q1(central: 100)
    sign_in @users[:admin]
    get project_finance_edit_budget_path(2570)
    seen = css_select("form[action='#{project_finance_period_transition_path(2570, 'q1', 'approve')}'] input[name=version]").first["value"]
    FiscalYearBudgetWorkflow.new(budget.reload, @users[:staff]).update_values!("q1" => { "central" => "999" })
    post project_finance_period_transition_path(2570, "q1", "approve"), params: { confirmed: "1", version: seen }
    assert_redirected_to project_finance_edit_budget_path(2570)
    assert_equal ProjectFinance::BaseController::STALE_MESSAGE, flash[:alert]
    assert_equal "draft", budget.reload.period("q1").status
  end

  test "the entry page shows who approved and the change history" do
    budget = seed_q1(central: 100)
    sign_in @users[:admin]
    post project_finance_period_transition_path(2570, "q1", "approve"), params: { confirmed: "1", version: budget.reload.revision }
    follow_redirect!
    assert_select ".finance-period.locked .finance-period-meta", text: /อนุมัติโดย #{@users[:admin].username} เมื่อ \d{4}-\d{2}-\d{2} \d{2}:\d{2}/
    assert_select "details.finance-history summary", text: /ประวัติการแก้ไข/
    assert_select "details.finance-history tbody tr", 2
    assert_select "details.finance-history tbody tr:first-child td", text: "อนุมัติ"
    assert_select "details.finance-history tbody tr:last-child td", text: "แก้ไขตัวเลข"
    assert_select "details.finance-history tbody tr:last-child td", text: FiscalYearBudget::CATEGORIES["central"]
    assert_select "details.finance-history tbody tr:last-child td", text: /- → 100\.00/
  end

  test "crafted patch to a locked quarter leaves it unchanged" do
    budget = locked_q1_budget(central: 100)
    sign_in @users[:admin]
    patch project_finance_budget_path(2570), params: { version: budget.reload.revision, values: { q1: { central: "999" } } }
    assert_equal 100, budget.reload.line("central").actual("q1").to_i
    assert_match "Q1", flash[:alert]
  end

  test "locked quarter inputs are read-only on the entry page" do
    locked_q1_budget(central: 100)
    sign_in @users[:admin]
    get project_finance_edit_budget_path(2570)
    assert_select "input[name='values[q1][central]'][readonly]"
    assert_select "input[name='values[q2][central]']:not([readonly])"
  end

  test "entry page offers period actions and the amendment form" do
    seed_q1(central: 100)
    sign_in @users[:admin]
    get project_finance_edit_budget_path(2570)
    assert_select "form[action='#{project_finance_period_transition_path(2570, 'q1', 'approve')}'] input[name=confirmed]"
    assert_select "select[name='amendment[from_category]'] optgroup", 2
    assert_select "input[name='amendment[amount]'][inputmode=decimal]"
  end

  test "admin approves q1 via transition route" do
    sign_in @users[:admin]
    budget = seed_q1(central: 100)
    post project_finance_period_transition_path(2570, "q1", "approve"), params: { confirmed: "1", version: budget.reload.revision }
    assert_redirected_to project_finance_edit_budget_path(2570)
    assert_equal "locked", FiscalYearBudget.last.period("q1").status
  end

  test "approval without the e-LAAS confirmation is denied with the workflow message" do
    sign_in @users[:admin]
    budget = seed_q1(central: 100)
    post project_finance_period_transition_path(2570, "q1", "approve"), params: { version: budget.reload.revision }
    assert_redirected_to project_finance_edit_budget_path(2570)
    assert_match "e-LAAS", flash[:alert]
    assert_equal "draft", FiscalYearBudget.last.period("q1").status
  end

  test "admin unlocks with a reason and returns a submitted period to draft" do
    budget = locked_q1_budget(central: 100)
    sign_in @users[:admin]
    post project_finance_period_transition_path(2570, "q1", "unlock"), params: { reason: "แก้ยอดตามรายงานใหม่", version: budget.reload.revision }
    assert_equal "draft", budget.reload.period("q1").status
    FiscalYearBudgetWorkflow.new(budget.reload, @users[:staff]).submit!("q1", confirmed: true)
    post project_finance_period_transition_path(2570, "q1", "return"), params: { version: budget.reload.revision }
    assert_equal "draft", budget.reload.period("q1").status
  end

  test "staff cannot approve" do
    sign_in @users[:staff]
    budget = seed_q1(central: 100)
    post project_finance_period_transition_path(2570, "q1", "approve"), params: { confirmed: "1", version: budget.reload.revision }
    assert_match "ผู้ดูแล", flash[:alert]
    assert_equal "draft", FiscalYearBudget.last.period("q1").status
  end

  test "adding a transfer amendment" do
    sign_in @users[:staff]
    seed_plan(central: 1000)
    post project_finance_amendments_path(2570), params: { amendment: { kind: "transfer", occurred_on: "2027-01-05",
         from_category: "central", to_category: "investment", amount: "200", reference: "คำสั่ง 12/2570" } }
    assert_redirected_to project_finance_edit_budget_path(2570)
    assert_equal 1, FiscalYearBudget.last.amendments.size
  end

  test "removing an amendment" do
    budget = seed_plan(central: 1000)
    amendment = FiscalYearBudgetWorkflow.new(budget, @users[:admin]).add_amendment!(
      kind: "transfer", occurred_on: "2027-01-05", from_category: "central", to_category: "investment", amount: "200"
    )
    sign_in @users[:staff]
    delete project_finance_amendment_path(2570, amendment.id.to_s)
    assert_redirected_to project_finance_edit_budget_path(2570)
    assert_empty budget.reload.amendments
  end

  test "other organization cannot open the entry page of this one" do
    seed_plan(central: 1000)
    sign_in @users[:other_admin]
    get project_finance_edit_budget_path(2570)
    assert_response :success
    assert_no_match(/1,?000\.00/, response.body)
    assert_nil FiscalYearBudget.for_organization(@users[:other_admin].organization_key, 2570)&.line("central")&.planned
  end

  test "entry writes go to the real document, never the demo one" do
    setting = SystemSetting.current
    visible_before = setting.demo_data_visible
    setting.update!(demo_data_visible: true)
    DemoData.visible_flag = true
    demo = FiscalYearBudget.build_for(organization_key: @users[:staff].organization_key, fiscal_year: 2570, user: @users[:admin])
    demo.simulated = true
    demo.line("central").planned = BigDecimal("777")
    demo.save!
    assert_equal demo, FiscalYearBudget.for_organization(@users[:staff].organization_key, 2570)
    demo_revision = demo.reload.revision

    sign_in @users[:staff]
    get project_finance_edit_budget_path(2570)
    assert_response :success
    assert_no_match(/777\.00/, response.body)
    real = FiscalYearBudget.real_for(@users[:staff].organization_key, 2570)
    assert real, "GET edit should create the real document"
    refute real.simulated?
    version = css_select("input[name=version]").first["value"]
    patch project_finance_budget_path(2570), params: { version:, values: { plan: { tax: "1000" } } }
    assert_redirected_to project_finance_edit_budget_path(2570)

    assert_equal BigDecimal("1000"), real.reload.line("tax").planned
    demo.reload
    assert_nil demo.line("tax").planned
    assert_equal BigDecimal("777"), demo.line("central").planned
    assert_equal demo_revision, demo.revision
  ensure
    setting&.update!(demo_data_visible: visible_before)
    DemoData.visible_flag = nil
  end

  test "another organization cannot write to this organization's budget" do
    budget = seed_plan(central: 1000)
    amendment = FiscalYearBudgetWorkflow.new(budget, @users[:admin]).add_amendment!(
      kind: "transfer", occurred_on: "2027-01-05", from_category: "central", to_category: "investment", amount: "200"
    )
    revision = budget.reload.revision
    sign_in @users[:other_admin]

    patch project_finance_budget_path(2570), params: { version: revision, values: { plan: { central: "5" } } }
    delete project_finance_amendment_path(2570, amendment.id.to_s)
    assert_match "ไม่พบรายการปรับงบ", flash[:alert]
    post project_finance_period_transition_path(2570, "plan", "approve"), params: { confirmed: "1" }

    budget.reload
    assert_equal BigDecimal("1000"), budget.line("central").planned
    assert_equal "draft", budget.period("plan").status
    assert_equal [amendment.id], budget.amendments.map(&:id)
    assert_equal revision, budget.revision
  end

  test "system admin is sent to the overview" do
    sign_in @users[:system_admin]
    get project_finance_edit_budget_path(2570)
    assert_redirected_to project_finance_overview_path
  end

  test "user without an organization key is redirected" do
    @users[:staff].update_column(:organization_key, "")
    sign_in @users[:staff]
    get project_finance_edit_budget_path(2570)
    assert_redirected_to projects_path
    assert flash[:alert].present?
  end

  test "projects page shows the finance tab" do
    sign_in @users[:staff]
    get projects_path
    assert_select "a[href='#{project_finance_overview_path}']", text: /ภาพรวมการเงิน/
  end

  test "staff attaches a report, sees it listed and downloads it" do
    stub_object_store
    seed_q1(central: 100)
    sign_in @users[:staff]
    post project_finance_attachments_path(2570, "q1"), params: { file: pdf_upload }
    assert_redirected_to project_finance_edit_budget_path(2570)
    attachment = FiscalYearBudget.last.period("q1").attachments.first
    assert_equal "report.pdf", attachment["filename"]
    follow_redirect!
    assert_select "a[href='#{project_finance_attachment_path(2570, attachment['id'])}']", text: /report\.pdf/
    assert_select "form[action='#{project_finance_attachments_path(2570, 'q1')}'][enctype='multipart/form-data']"
    get project_finance_attachment_path(2570, attachment["id"])
    assert_response :success
    assert_equal "%PDF-1.4 test", response.body
    assert_match(/attachment/, response.headers["Content-Disposition"])
    assert_match "report.pdf", response.headers["Content-Disposition"]
  end

  test "invalid upload redirects with an alert" do
    stub_object_store
    seed_q1(central: 100)
    sign_in @users[:staff]
    post project_finance_attachments_path(2570, "q1"), params: { file: exe_upload }
    assert_redirected_to project_finance_edit_budget_path(2570)
    assert flash[:alert].present?
    assert_empty FiscalYearBudget.last.period("q1").attachments
    post project_finance_attachments_path(2570, "q1")
    assert flash[:alert].present?
  end

  test "cannot attach to or delete from a locked period" do
    stub_object_store
    budget = locked_q1_budget(central: 100)
    sign_in @users[:staff]
    post project_finance_attachments_path(2570, "q1"), params: { file: pdf_upload }
    assert_redirected_to project_finance_edit_budget_path(2570)
    assert_match "Q1", flash[:alert]
    assert_empty budget.reload.period("q1").attachments

    sign_in @users[:admin]
    unlock_and_attach(budget)
    FiscalYearBudgetWorkflow.new(budget.reload, @users[:admin]).approve!("q1", confirmed: true)
    id = budget.reload.period("q1").attachments.first["id"]
    sign_in @users[:staff]
    delete project_finance_attachment_path(2570, id)
    assert_match "Q1", flash[:alert]
    assert_equal 1, budget.reload.period("q1").attachments.size
  end

  test "staff deletes an attachment from an editable period" do
    stub_object_store
    budget = seed_q1(central: 100)
    att = FiscalYearBudgetAttachmentService.attach!(budget:, period_key: "q1", upload: pdf_upload, user: @users[:staff])
    sign_in @users[:staff]
    get project_finance_edit_budget_path(2570)
    assert_select "form[action='#{project_finance_attachment_path(2570, att['id'])}'] input[name=_method][value=delete]"
    delete project_finance_attachment_path(2570, att["id"])
    assert_redirected_to project_finance_edit_budget_path(2570)
    assert_empty budget.reload.period("q1").attachments
    assert_empty @stored_objects
  end

  test "another organization cannot download this organization's attachment" do
    stub_object_store
    budget = seed_q1(central: 100)
    att = FiscalYearBudgetAttachmentService.attach!(budget:, period_key: "q1", upload: pdf_upload, user: @users[:staff])
    sign_in @users[:other_admin]
    get project_finance_attachment_path(2570, att["id"])
    assert_response :not_found
    delete project_finance_attachment_path(2570, att["id"])
    assert_equal 1, budget.reload.period("q1").attachments.size
  end

  test "overview flags periods with data but no attachments" do
    stub_object_store
    budget = seed_q1(central: 100)
    sign_in @users[:staff]
    get project_finance_overview_path(fiscal_year: 2570)
    assert_select ".finance-note.no-attachment", text: /ไม่มีเอกสารอ้างอิง/
    assert_select ".finance-note.no-attachment", text: /Q1/
    FiscalYearBudgetAttachmentService.attach!(budget:, period_key: "q1", upload: pdf_upload, user: @users[:staff])
    get project_finance_overview_path(fiscal_year: 2570)
    assert_select ".finance-note.no-attachment", count: 0
  end

  private

  def unlock_and_attach(budget)
    wf = FiscalYearBudgetWorkflow.new(budget.reload, @users[:admin])
    wf.unlock!("q1", reason: "แนบเอกสาร")
    FiscalYearBudgetAttachmentService.attach!(budget: budget.reload, period_key: "q1", upload: pdf_upload, user: @users[:admin])
  end

  def new_budget
    FiscalYearBudget.build_for(organization_key: @users[:admin].organization_key, fiscal_year: 2570, user: @users[:admin]).tap(&:save!)
  end

  def seed_plan(central:)
    new_budget.tap { |budget| FiscalYearBudgetWorkflow.new(budget, @users[:admin]).update_values!("plan" => { "central" => central.to_s }) }
  end

  def seed_q1(central:)
    new_budget.tap { |budget| FiscalYearBudgetWorkflow.new(budget, @users[:admin]).update_values!("q1" => { "central" => central.to_s }) }
  end

  def locked_q1_budget(central:)
    seed_q1(central:).tap { |budget| FiscalYearBudgetWorkflow.new(budget, @users[:admin]).approve!("q1", confirmed: true) }
  end
end
