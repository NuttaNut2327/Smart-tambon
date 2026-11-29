require "test_helper"
require_relative "../support/finance_fixtures"

class FiscalYearBudgetWorkflowTest < ActiveSupport::TestCase
  include FinanceFixtures

  setup do
    @users = finance_org
    @budget = FiscalYearBudget.build_for(organization_key: @users[:admin].organization_key, fiscal_year: 2570, user: @users[:admin])
    @budget.save!
  end

  teardown do
    @budget&.delete
    cleanup_finance_org(@users)
  end

  def workflow(role)
    FiscalYearBudgetWorkflow.new(FiscalYearBudget.find(@budget.id), @users[role])
  end

  test "staff edits drafts but cannot approve" do
    wf = workflow(:staff)
    assert_empty wf.update_values!("plan" => { "tax" => "1,500,000.50" })
    assert_equal BigDecimal("1500000.5"), @budget.reload.line("tax").planned
    assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.approve!("plan", confirmed: true) }
  end

  test "admin may approve figures they entered themselves without submitting" do
    wf = workflow(:admin)
    wf.update_values!("q1" => { "central" => "100" })
    wf.approve!("q1", confirmed: true)
    period = @budget.reload.period("q1")
    assert_equal "locked", period.status
    assert_equal @users[:admin].id, period.approved_by_id
    assert_equal @users[:admin].id, period.last_edited_by_id
  end

  test "submit and approve require the e-LAAS confirmation but no attachment" do
    wf = workflow(:staff)
    wf.update_values!("q1" => { "central" => "100" })
    assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.submit!("q1", confirmed: false) }
    wf.submit!("q1", confirmed: true)
    assert_equal "submitted", @budget.reload.period("q1").status
  end

  test "submit needs data and a draft period" do
    error = assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:staff).submit!("q2", confirmed: true) }
    assert_includes error.message, "Q2"
    wf = workflow(:staff)
    wf.update_values!("q1" => { "central" => "1" })
    wf.submit!("q1", confirmed: true)
    assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:staff).submit!("q1", confirmed: true) }
  end

  test "a plan with only amendments has data and can be submitted" do
    workflow(:staff).add_amendment!(kind: "supplementary", occurred_on: "2027-01-05", to_category: "investment", amount: "500")
    assert @budget.reload.period_has_data?("plan")
    workflow(:staff).submit!("plan", confirmed: true)
    assert_equal "submitted", @budget.reload.period("plan").status
  end

  test "approve needs data" do
    error = assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:admin).approve!("q2", confirmed: true) }
    assert_includes error.message, "Q2"
    assert_includes error.message, "ยังไม่มีข้อมูล"
    assert_equal "draft", @budget.reload.period("q2").status
  end

  test "negative text is rejected as an invalid number naming the category" do
    error = assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:staff).update_values!("plan" => { "tax" => "-5" }) }
    assert_equal "ตัวเลขไม่ถูกต้อง: #{FiscalYearBudget::CATEGORIES['tax']}", error.message
  end

  test "line validation errors name the category" do
    error = assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:staff).update_values!("q1" => { "central" => -5 }) }
    assert_includes error.message, "#{FiscalYearBudget::CATEGORIES['central']} ต้องไม่ติดลบ"
    assert_nil @budget.reload.line("central").actual("q1")
  end

  test "locked period values are skipped and unchanged" do
    workflow(:admin).tap { _1.update_values!("q1" => { "central" => "100" }) }.approve!("q1", confirmed: true)
    skipped = workflow(:admin).update_values!("q1" => { "central" => "999" })
    assert_equal ["q1"], skipped
    assert_equal 100, @budget.reload.line("central").actual("q1").to_i
  end

  test "approving a locked period is denied with the period named" do
    wf = workflow(:admin)
    wf.update_values!("plan" => { "tax" => "1" })
    wf.approve!("plan", confirmed: true)
    error = assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:admin).approve!("plan", confirmed: true) }
    assert_includes error.message, "ข้อบัญญัติ"
  end

  test "submitted period is editable only by admin" do
    workflow(:staff).tap { _1.update_values!("q1" => { "central" => "1" }) }.submit!("q1", confirmed: true)
    refute workflow(:staff).can_edit?("q1")
    assert workflow(:admin).can_edit?("q1")
  end

  test "return to draft and unlock" do
    wf = workflow(:staff)
    wf.update_values!("q1" => { "central" => "1" })
    wf.submit!("q1", confirmed: true)
    assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:staff).return_to_draft!("q1") }
    workflow(:admin).return_to_draft!("q1")
    assert_equal "draft", @budget.reload.period("q1").status
  end

  test "unlock needs a reason" do
    wf = workflow(:admin)
    wf.update_values!("plan" => { "tax" => "1" })
    wf.approve!("plan", confirmed: true)
    assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.unlock!("plan", reason: " ") }
    wf.unlock!("plan", reason: "แก้ยอดตามข้อบัญญัติ")
    period = @budget.reload.period("plan")
    assert_equal "draft", period.status
    assert_equal "แก้ยอดตามข้อบัญญัติ", period.unlock_reason
  end

  test "amendments can be added after the plan is locked but not removed" do
    wf = workflow(:admin)
    wf.update_values!("plan" => { "central" => "1000" })
    wf.approve!("plan", confirmed: true)
    amendment = wf.add_amendment!(kind: "transfer", occurred_on: "2027-01-05", from_category: "central",
                                  to_category: "investment", amount: "200", reference: "คำสั่ง 12/2570")
    assert_equal BigDecimal("200"), amendment.amount
    assert_equal @users[:admin].username, amendment.created_by_name
    assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.remove_amendment!(amendment.id) }
  end

  test "amendment removal works while the plan is open and bumps revision" do
    wf = workflow(:admin)
    wf.update_values!("plan" => { "central" => "1,000" })
    amendment = wf.add_amendment!(kind: "supplementary", occurred_on: Date.new(2027, 1, 5), to_category: "investment", amount: "1,500")
    revision = @budget.reload.revision
    workflow(:staff).remove_amendment!(amendment.id)
    assert_empty @budget.reload.amendments
    assert_operator @budget.revision, :>, revision
    assert_equal "remove_amendment", @budget.change_entries.last.action
  end

  test "removal that would make a revised budget negative is denied and keeps the amendment" do
    wf = workflow(:admin)
    wf.update_values!("plan" => { "central" => "1000" })
    wf.add_amendment!(kind: "transfer", occurred_on: "2027-01-05", from_category: "central", to_category: "investment", amount: "200")
    transfer_in = wf.add_amendment!(kind: "supplementary", occurred_on: "2027-01-06", to_category: "investment", amount: "50")
    wf.add_amendment!(kind: "transfer", occurred_on: "2027-01-07", from_category: "investment", to_category: "operations", amount: "240")
    assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:admin).remove_amendment!(transfer_in.id) }
    assert_equal 3, @budget.reload.amendments.size
  end

  test "invalid amendments raise Denied with Thai messages" do
    wf = workflow(:admin)
    error = assert_raises(FiscalYearBudgetWorkflow::Denied) do
      wf.add_amendment!(kind: "transfer", occurred_on: "2027-01-05", from_category: "central", to_category: "investment", amount: "200")
    end
    assert_includes error.message, "ติดลบ"
    assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.add_amendment!(kind: "transfer", occurred_on: "x", to_category: "tax", amount: "1") }
    assert_equal 0, @budget.reload.amendments.size
  end

  test "other organizations and unswitched system admins are denied" do
    refute workflow(:other_admin).member?
    refute workflow(:system_admin).member?
    assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:other_admin).update_values!("plan" => { "tax" => "1" }) }
    assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:system_admin).add_amendment!(kind: "supplementary", occurred_on: "2027-01-05", to_category: "tax", amount: "1") }
  end

  test "unparseable value saves nothing" do
    error = assert_raises(FiscalYearBudgetWorkflow::Denied) do
      workflow(:staff).update_values!("plan" => { "tax" => "5", "fees" => "abc" })
    end
    assert_includes error.message, "ตัวเลขไม่ถูกต้อง"
    assert_includes error.message, FiscalYearBudget::CATEGORIES["fees"]
    assert_nil @budget.reload.line("tax").planned
  end

  test "blank clears a value and only real changes are logged" do
    wf = workflow(:staff)
    wf.update_values!("plan" => { "tax" => "5", "fees" => "" })
    assert_equal 1, @budget.reload.change_entries.size
    workflow(:staff).update_values!("plan" => { "tax" => "5.00" })
    assert_equal 1, @budget.reload.change_entries.size
    workflow(:staff).update_values!("plan" => { "tax" => "" })
    assert_nil @budget.reload.line("tax").planned
    assert_nil @budget.change_entries.last.to
  end

  test "every change is recorded in the change log" do
    workflow(:staff).update_values!("plan" => { "tax" => "5" })
    entry = @budget.reload.change_entries.last
    assert_equal ["edit_value", "plan", "tax", nil], [entry.action, entry.period, entry.category, entry.from]
    assert_equal 5, entry.to
    assert_equal @users[:staff].username, entry.username
  end

  test "state transitions are logged" do
    wf = workflow(:admin)
    wf.update_values!("q1" => { "central" => "1" })
    wf.approve!("q1", confirmed: true)
    workflow(:admin).unlock!("q1", reason: "เหตุผล")
    entries = @budget.reload.change_entries.map { [_1.action, _1.period, _1.note] }
    assert_includes entries, ["approve", "q1", nil]
    assert_includes entries, ["unlock", "q1", "เหตุผล"]
  end

  test "numeric JSON input is accepted for values and amendments" do
    wf = workflow(:admin)
    wf.update_values!("plan" => { "tax" => 100, "fees" => 1.5, "misc_income" => BigDecimal("2.25"), "central" => 1000 })
    line = @budget.reload.line("tax")
    assert_equal BigDecimal("100"), line.planned
    assert_equal BigDecimal("1.5"), @budget.line("fees").planned
    assert_equal BigDecimal("2.25"), @budget.line("misc_income").planned
    amendment = workflow(:admin).add_amendment!(kind: "supplementary", occurred_on: "2027-01-05", to_category: "tax", amount: 1.5)
    assert_equal BigDecimal("1.5"), amendment.amount
    assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.update_values!("plan" => { "tax" => Float::NAN }) }
  end

  test "no-op update_values leaves revision unchanged" do
    workflow(:admin).update_values!("plan" => { "tax" => "5" })
    revision = @budget.reload.revision
    workflow(:admin).update_values!("plan" => { "tax" => "5.0" })
    assert_equal revision, @budget.reload.revision
    workflow(:admin).tap { _1.update_values!("q1" => { "central" => "1" }) }.approve!("q1", confirmed: true)
    revision = @budget.reload.revision
    assert_equal ["q1"], workflow(:staff).update_values!("q1" => { "central" => "2" })
    assert_equal revision, @budget.reload.revision
  end

  test "a failed removal save leaves the amendment in the database" do
    wf = workflow(:admin)
    wf.update_values!("plan" => { "central" => "1000" })
    amendment = wf.add_amendment!(kind: "supplementary", occurred_on: "2027-01-05", to_category: "tax", amount: "5")
    revision = @budget.reload.revision
    failing = workflow(:admin)
    failing.budget.define_singleton_method(:save!) { |*| raise Mongoid::Errors::Validations.new(self) }
    assert_raises(FiscalYearBudgetWorkflow::Denied) { failing.remove_amendment!(amendment.id) }
    @budget.reload
    assert_equal 1, @budget.amendments.size
    assert_equal revision, @budget.revision
  end
end
