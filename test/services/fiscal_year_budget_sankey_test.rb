require "test_helper"

class FiscalYearBudgetSankeyTest < ActiveSupport::TestCase
  Actor = Struct.new(:id)

  test "flows conserve amounts and heights are proportional" do
    s = sankey(revenue: { "tax" => 30, "fees" => 10, "shared_tax" => 40, "general_grant" => 20 },
               expense: { "central" => 50, "investment" => 30 })
    assert_equal %w[own shared_tax general_grant], s.nodes.select { _1.column == 0 }.map(&:key)
    assert_equal 100, s.nodes.find { _1.key == "total" }.amount
    assert_equal 20, s.nodes.find { _1.key == "balance" }.amount
    assert_equal 100, s.links.select { _1.to == "total" }.sum(&:amount)
    own, shared = s.nodes.values_at(0, 1)
    assert_in_delta own.height / shared.height, 1.0, 0.01 # 40 vs 40
  end

  test "deficit hides balance node and total equals expense" do
    s = sankey(revenue: { "tax" => 50 }, expense: { "central" => 80 })
    assert_nil s.nodes.find { _1.key == "balance" }
    assert_equal 80, s.nodes.find { _1.key == "total" }.amount
  end

  test "empty figures report empty" do
    assert sankey(revenue: {}, expense: {}).empty?
    refute sankey(revenue: { "tax" => 1 }, expense: {}).empty?
  end

  test "columns hold the expected nodes in order and links leave total for each expense" do
    s = sankey(revenue: { "tax" => 100_000_000 }, expense: { "central" => 40_000_000, "personnel" => 30_000_000, "subsidy" => 10_000_000 })
    assert_equal ["total"], s.nodes.select { _1.column == 1 }.map(&:key)
    assert_equal %w[central personnel subsidy balance], s.nodes.select { _1.column == 2 }.map(&:key)
    assert_equal %w[central personnel subsidy balance], s.links.select { _1.from == "total" }.map(&:to)
    assert_equal 100_000_000, s.links.select { _1.from == "total" }.sum(&:amount)
    assert_equal "รายได้จัดเก็บเอง", s.nodes.first.label
    assert_equal "คงเหลือ", s.nodes.last.label
  end

  test "zero amounts are skipped as nodes and links" do
    s = sankey(revenue: { "shared_tax" => 50 }, expense: { "central" => 50 })
    assert_equal %w[shared_tax total central], s.nodes.map(&:key)
    assert_equal [%w[shared_tax total], %w[total central]], s.links.map { [_1.from, _1.to] }
    assert s.links.all? { _1.amount.positive? }
  end

  test "planned mode uses revised amounts and actual mode uses actual amounts" do
    budget = budget_with(planned: { "tax" => 1_000, "central" => 600 }, actual: { q1: { "tax" => 300, "central" => 100 } })
    budget.amendments.build(kind: "supplementary", occurred_on: Date.new(2026, 11, 1), to_category: "central", amount: 200)
    planned = FiscalYearBudgetSankey.new(summary(budget), mode: :planned)
    actual = FiscalYearBudgetSankey.new(summary(budget), mode: "actual")
    assert_equal 800, planned.nodes.find { _1.key == "central" }.amount
    assert_equal 200, planned.nodes.find { _1.key == "balance" }.amount
    assert_equal 100, actual.nodes.find { _1.key == "central" }.amount
    assert_equal 300, actual.nodes.find { _1.key == "total" }.amount
  end

  test "tiny nodes keep a 2px minimum height" do
    s = sankey(revenue: { "tax" => 100_000_000, "misc_income" => 1 }, expense: { "central" => 100_000_000 })
    assert_operator s.nodes.find { _1.key == "own" }.height, :>=, 2
    s = sankey(revenue: { "tax" => 100_000_000, "general_grant" => 1 }, expense: { "central" => 100_000_001 })
    assert_in_delta 2, s.nodes.find { _1.key == "general_grant" }.height, 0.001
  end

  test "in a deficit the revenue nodes are top-aligned against total and leave the rest unfilled" do
    s = sankey(revenue: { "tax" => 30_000_000, "shared_tax" => 20_000_000 }, expense: { "central" => 80_000_000 })
    total = s.nodes.find { _1.key == "total" }
    own = s.nodes.find { _1.key == "own" }
    assert_in_delta total.y, own.y, 0.001
    assert_equal 30_000_000, s.deficit
    incoming = s.links.select { _1.to == "total" }.sum(&:amount)
    assert_operator incoming, :<, total.amount
  end

  test "nodes stay inside the chart and columns keep an 8px gap" do
    s = sankey(revenue: { "tax" => 10_000_000, "shared_tax" => 20_000_000, "general_grant" => 30_000_000 },
               expense: FiscalYearBudget::EXPENSE_CATEGORIES.keys.index_with { 8_000_000 })
    assert_equal 760, s.width
    assert_equal 380, s.height
    s.nodes.each do |node|
      assert_operator node.y, :>=, 0
      assert_operator node.y + node.height, :<=, s.height
      assert_operator node.x, :>, 0
    end
    s.nodes.group_by(&:column).each_value do |column|
      column.each_cons(2) { |a, b| assert_in_delta 8, b.y - (a.y + a.height), 0.001 }
    end
  end

  test "link paths are closed ribbons from the source node edge to the target node edge" do
    s = sankey(revenue: { "tax" => 100 }, expense: { "central" => 100 })
    link = s.links.first
    own = s.nodes.find { _1.key == "own" }
    assert_match(/\AM#{(own.x + FiscalYearBudgetSankey::NODE_WIDTH).to_f.round(2)},#{own.y.to_f.round(2)} C/, link.path)
    assert link.path.end_with?("Z")
  end

  private

  def sankey(revenue:, expense:, mode: :planned)
    FiscalYearBudgetSankey.new(summary(budget_with(planned: revenue.merge(expense))), mode: mode)
  end

  def budget_with(planned: {}, actual: {})
    FiscalYearBudget.build_for(organization_key: "subdistrict:1", fiscal_year: 2570, user: Actor.new(1)).tap do |budget|
      planned.each { |category, amount| budget.line(category).planned = amount }
      actual.each { |quarter, amounts| amounts.each { |category, amount| budget.line(category)["actual_#{quarter}"] = amount } }
    end
  end

  def summary(budget) = FiscalYearBudgetSummary.new(budget, today: Date.new(2027, 1, 10))
end
