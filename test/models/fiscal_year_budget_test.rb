require "test_helper"
require "minitest/mock"
require_relative "../support/finance_fixtures"

class FiscalYearBudgetTest < ActiveSupport::TestCase
  include FinanceFixtures

  setup do
    @users = finance_org
    @demo_flag_before = DemoData.visible_flag
  end

  teardown do
    DemoData.visible_flag = @demo_flag_before
    cleanup_finance_org(@users)
  end

  test "build_for creates every category line and period" do
    budget = FiscalYearBudget.build_for(organization_key: "subdistrict:1", fiscal_year: 2570, user: @users[:admin])
    assert_equal FiscalYearBudget::CATEGORIES.keys.sort, budget.lines.map(&:category).sort
    assert_equal %w[plan q1 q2 q3 q4], budget.periods.map(&:key)
    assert budget.periods.all? { _1.status == "draft" }
    assert_nil budget.line("tax").actual("q1")
  end

  test "rejects negative amounts and unknown categories" do
    budget = build_budget
    budget.line("tax").planned = -1
    refute budget.valid?
    budget.line("tax").planned = 10
    budget.lines.first.category = "bogus"
    refute budget.valid?
  end

  test "one real and one demo document may share an organization and year" do
    build_budget.save!
    assert build_budget(simulated: true).save
    refute build_budget.save # duplicate real -> uniqueness error
  end

  test "transfer larger than the source category's revised budget is invalid" do
    budget = build_budget
    budget.line("central").planned = 1_000
    budget.amendments.build(kind: "transfer", occurred_on: Date.new(2027, 1, 5), from_category: "central",
                            to_category: "investment", amount: 1_500, created_by_id: 1, created_by_name: "a")
    refute budget.valid?
    assert_includes budget.errors.full_messages.join, "งบกลาง"
  end

  test "supplementary amendment needs no source and adds to the target" do
    budget = build_budget
    budget.amendments.build(kind: "supplementary", occurred_on: Date.new(2027, 3, 1), to_category: "investment",
                            amount: 500, created_by_id: 1, created_by_name: "a")
    assert budget.valid?
    assert_equal 500, budget.amendment_delta("investment")
  end

  test "for_organization prefers real data and hides demo data when switched off" do
    demo = build_budget(simulated: true).tap(&:save!)
    DemoData.visible_flag = true
    assert_equal demo, FiscalYearBudget.for_organization("subdistrict:1", 2570)
    real = build_budget.tap(&:save!)
    assert_equal real, FiscalYearBudget.for_organization("subdistrict:1", 2570)
    real.destroy
    DemoData.visible_flag = false
    assert_nil FiscalYearBudget.for_organization("subdistrict:1", 2570)
  end

  test "real_for ignores demo data even while it is visible" do
    build_budget(simulated: true).save!
    DemoData.visible_flag = true
    assert_nil FiscalYearBudget.real_for("subdistrict:1", 2570)
    real = build_budget.tap(&:save!)
    assert_equal real, FiscalYearBudget.real_for("subdistrict:1", 2570)
  end

  test "find_or_create_real_for! creates the real document beside a demo one" do
    demo = build_budget(simulated: true).tap(&:save!)
    created = FiscalYearBudget.find_or_create_real_for!(organization_key: "subdistrict:1", fiscal_year: 2570, user: @users[:admin])
    assert created.persisted?
    refute created.simulated?
    refute_equal demo, created
  end

  test "find_or_create_real_for! returns the document a concurrent request created first" do
    winner = build_budget.tap(&:save!)
    calls = 0
    original = FiscalYearBudget.method(:real_for)
    # The first lookup misses, as if the other request saved just after it; the save then fails on uniqueness.
    racing_lookup = ->(*args) { (calls += 1) == 1 ? nil : original.call(*args) }
    FiscalYearBudget.stub(:real_for, racing_lookup) do
      result = FiscalYearBudget.find_or_create_real_for!(organization_key: "subdistrict:1", fiscal_year: 2570, user: @users[:admin])
      assert_equal winner, result
    end
    assert_equal 1, FiscalYearBudget.where(organization_key: "subdistrict:1", fiscal_year: 2570).count
  end

  test "find_or_create_real_for! also recovers from a duplicate key error" do
    winner = build_budget.tap(&:save!)
    calls = 0
    original = FiscalYearBudget.method(:real_for)
    racing_lookup = ->(*args) { (calls += 1) == 1 ? nil : original.call(*args) }
    duplicate = Mongo::Error::OperationFailure.new("E11000 duplicate key error", nil, code: 11_000)
    FiscalYearBudget.stub(:real_for, racing_lookup) do
      FiscalYearBudget.stub(:build_for, ->(**) { Object.new.tap { |o| o.define_singleton_method(:save!) { raise duplicate } } }) do
        assert_equal winner, FiscalYearBudget.find_or_create_real_for!(organization_key: "subdistrict:1", fiscal_year: 2570, user: @users[:admin])
      end
    end
  end

  test "years_for lists years newest first and respects the demo switch" do
    build_budget.save!
    build_budget(fiscal_year: 2571, simulated: true).save!
    DemoData.visible_flag = true
    assert_equal [2571, 2570], FiscalYearBudget.years_for("subdistrict:1")
    DemoData.visible_flag = false
    assert_equal [2570], FiscalYearBudget.years_for("subdistrict:1")
  end

  test "revision goes up when only an embedded line changes and the parent is saved" do
    budget = build_budget.tap(&:save!)
    first = budget.revision
    budget.line("tax").planned = 100
    budget.save!
    assert_equal first + 1, budget.reload.revision
  end

  test "a duplicate category line is invalid" do
    budget = build_budget
    budget.lines.build(side: "revenue", category: "tax")
    refute budget.valid?
    assert_includes budget.errors.full_messages.join, "ภาษีอากร ซ้ำกัน"
  end

  test "a missing category line is invalid, even when an amendment targets it" do
    budget = build_budget
    budget.lines.delete(budget.line("investment"))
    budget.amendments.build(kind: "supplementary", occurred_on: Date.new(2027, 3, 1), to_category: "investment",
                            amount: 500, created_by_id: 1, created_by_name: "a")
    refute budget.valid?
    assert_includes budget.errors.full_messages.join, "งบลงทุน"
  end

  test "a duplicate period key is invalid" do
    budget = build_budget
    budget.periods.build(key: "q1")
    refute budget.valid?
    assert_includes budget.errors.full_messages.join, "q1 ซ้ำกัน"
  end

  test "a missing period is invalid" do
    budget = build_budget
    budget.periods.delete(budget.period("q4"))
    refute budget.valid?
    assert_includes budget.errors.full_messages.join, "q4"
  end

  private

  def build_budget(simulated: false, fiscal_year: 2570)
    FiscalYearBudget.build_for(organization_key: "subdistrict:1", fiscal_year: fiscal_year, user: @users[:admin]).tap { _1.simulated = simulated }
  end
end
