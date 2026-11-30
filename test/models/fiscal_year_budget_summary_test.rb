require "test_helper"

class FiscalYearBudgetSummaryTest < ActiveSupport::TestCase
  Actor = Struct.new(:id)

  test "revised budget, cumulative actual and percent per row" do
    budget = budget_with(planned: { "investment" => 7_000_000, "central" => 15_500_000 },
                         actual: { q1: { "investment" => 300_000, "central" => 3_900_000 } })
    add_transfer(budget, from: "central", to: "investment", amount: 500_000)
    row = summary(budget, today: Date.new(2027, 1, 10)).rows(:expense).find { _1.category == "investment" }
    assert_equal [7_000_000, 500_000, 7_500_000, 300_000], [row.original, row.adjustment, row.revised, row.actual].map(&:to_i)
    assert_in_delta 4.0, row.percent, 0.01
  end

  test "zero revised budget yields nil percent and no warning" do
    row = summary(budget_with(actual: { q1: { "subsidy" => 100 } }), today: Date.new(2027, 1, 10)).rows(:expense).find { _1.category == "subsidy" }
    assert_nil row.percent
    assert_nil row.warning
  end

  test "slow warning counts entered quarters, not calendar quarters" do
    budget = budget_with(planned: { "investment" => 1_000, "central" => 1_000 },
                         actual: { q1: { "investment" => 140, "central" => 250 } })
    s = summary(budget, today: Date.new(2027, 5, 20))
    assert_equal :slow, s.rows(:expense).find { _1.category == "investment" }.warning
    assert_nil s.rows(:expense).find { _1.category == "central" }.warning
    assert_equal ["q2"], s.missing_quarters
    assert_equal "q1", s.latest_quarter
  end

  test "quarter ending less than 45 days ago is not missing" do
    assert_empty summary(budget_with(actual: { q1: { "central" => 1 } }), today: Date.new(2027, 4, 30)).missing_quarters
  end

  test "closed year warns below 85 percent" do
    budget = budget_with(year: 2569, planned: { "operations" => 100 }, actual: { q4: { "operations" => 84 } })
    assert_equal :slow, summary(budget, today: Date.new(2027, 1, 10)).rows(:expense).find { _1.category == "operations" }.warning
  end

  test "balance can be negative and compare columns appear only with a compare year" do
    budget = budget_with(actual: { q1: { "tax" => 100, "central" => 250 } })
    assert_equal(-150, summary(budget).balance(:actual).to_i)
    refute summary(budget).compare?
    prev = budget_with(year: 2569, actual: { q1: { "central" => 200 } })
    s = summary(budget, compare: prev)
    assert s.compare?
    assert_equal 50, s.rows(:expense).find { _1.category == "central" }.delta.to_i
  end

  test "quarter_end maps fiscal quarters to calendar dates" do
    assert_equal Date.new(2026, 12, 31), FiscalYearBudgetSummary.quarter_end(2570, "q1")
    assert_equal Date.new(2027, 3, 31), FiscalYearBudgetSummary.quarter_end(2570, "q2")
    assert_equal Date.new(2027, 6, 30), FiscalYearBudgetSummary.quarter_end(2570, "q3")
    assert_equal Date.new(2027, 9, 30), FiscalYearBudgetSummary.quarter_end(2570, "q4")
  end

  test "totals, spend percent, change percent and unapproved periods" do
    budget = budget_with(planned: { "central" => 200, "tax" => 500 }, actual: { q1: { "central" => 50, "tax" => 60 } })
    prev = budget_with(year: 2569, actual: { q1: { "central" => 40 } })
    s = summary(budget, compare: prev, today: Date.new(2027, 1, 10))
    assert_equal [200, 200, 50], s.totals(:expense).values_at(:original, :revised, :actual).map(&:to_i)
    assert_in_delta 25.0, s.spend_percent, 0.01
    assert_in_delta 25.0, s.change_percent(:expense), 0.01
    assert_nil s.change_percent(:revenue)
    assert_equal %w[plan q1], s.unapproved_periods
    budget.period("q1").status = "locked"
    budget.period("plan").status = "locked"
    assert_equal [], s.unapproved_periods
    budget.period("plan").status = "submitted"
    assert_equal ["plan"], summary(budget).unapproved_periods
  end

  private

  def budget_with(year: 2570, planned: {}, actual: {})
    FiscalYearBudget.build_for(organization_key: "subdistrict:1", fiscal_year: year, user: Actor.new(1)).tap do |budget|
      planned.each { |category, amount| budget.line(category).planned = amount }
      actual.each { |quarter, amounts| amounts.each { |category, amount| budget.line(category)["actual_#{quarter}"] = amount } }
    end
  end

  def add_transfer(budget, from:, to:, amount:)
    budget.amendments.build(kind: "transfer", occurred_on: Date.new(2026, 11, 1), from_category: from, to_category: to, amount: amount)
  end

  def summary(budget, today: Date.new(2027, 1, 10), compare: nil)
    FiscalYearBudgetSummary.new(budget, today: today, compare: compare)
  end
end
