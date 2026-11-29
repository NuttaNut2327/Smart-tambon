# Every figure the finance overview and entry pages show for one FiscalYearBudget, computed on demand.
# Nil planned/actual amounts count as 0. Nothing is persisted.
class FiscalYearBudgetSummary
  EXPECTED_PER_QUARTER = 25
  SLOW_MARGIN = 10
  CLOSED_YEAR_MIN = 85
  MISSING_GRACE_DAYS = 45

  Row = Struct.new(:category, :label, :side, :original, :adjustment, :revised, :actual, :percent, :warning,
                   :compare_actual, :compare_revised, :delta, keyword_init: true)

  attr_reader :budget, :compare, :today

  def initialize(budget, today: Date.current, compare: nil)
    @budget = budget
    @today = today
    @compare = compare
  end

  # Calendar end of a fiscal quarter: FY2570 q1 ends 2026-12-31 (the fiscal year starts 1 October).
  def self.quarter_end(fiscal_year, quarter)
    year = fiscal_year - 543
    case quarter.to_s
    when "q1" then Date.new(year - 1, 12, 31)
    when "q2" then Date.new(year, 3, 31)
    when "q3" then Date.new(year, 6, 30)
    when "q4" then Date.new(year, 9, 30)
    else raise ArgumentError, "unknown quarter #{quarter.inspect}"
    end
  end

  def compare? = compare.present?

  def rows(side)
    categories(side).map { |category, label| build_row(side.to_sym, category, label) }
  end

  def totals(side)
    side_rows = rows(side)
    { original: sum(side_rows, :original), revised: sum(side_rows, :revised), actual: sum(side_rows, :actual) }
  end

  # Revenue minus expense; negative when spending exceeds income.
  def balance(mode)
    key = mode.to_sym == :planned ? :revised : :actual
    totals(:revenue)[key] - totals(:expense)[key]
  end

  def spend_percent
    expense = totals(:expense)
    percent_of(expense[:actual], expense[:revised])
  end

  def entered_quarters
    @entered_quarters ||= FiscalYearBudget::QUARTERS.select do |quarter|
      budget.lines.any? { |line| !line.actual(quarter).nil? }
    end
  end

  def latest_quarter = entered_quarters.last

  def missing_quarters
    FiscalYearBudget::QUARTERS.select do |quarter|
      (today - self.class.quarter_end(budget.fiscal_year, quarter)) > MISSING_GRACE_DAYS && entered_quarters.exclude?(quarter)
    end
  end

  def unapproved_periods
    budget.periods.filter_map do |period|
      period.key if period.status != "locked" && period_has_data?(period.key)
    end
  end

  # Periods (plan, q1..q4) that hold any figures, approved or not.
  def periods_with_data
    budget.periods.map(&:key).select { |key| period_has_data?(key) }
  end

  def change_percent(side)
    return unless compare?

    previous = self.class.new(compare, today: today).totals(side)[:actual]
    return if previous.zero?

    ((totals(side)[:actual] - previous) / previous * 100).to_f
  end

  private

  def categories(side)
    side.to_sym == :revenue ? FiscalYearBudget::REVENUE_CATEGORIES : FiscalYearBudget::EXPENSE_CATEGORIES
  end

  def build_row(side, category, label)
    original = planned(budget, category)
    adjustment = budget.amendment_delta(category)
    revised = original + adjustment
    actual = actual_total(budget, category)
    percent = percent_of(actual, revised)
    row = Row.new(category: category, label: label, side: side, original: original, adjustment: adjustment,
                  revised: revised, actual: actual, percent: percent, warning: (warning_for(percent) if side == :expense))
    add_compare(row) if compare?
    row
  end

  def add_compare(row)
    row.compare_actual = actual_total(compare, row.category)
    row.compare_revised = planned(compare, row.category) + compare.amendment_delta(row.category)
    row.delta = row.actual - row.compare_actual
  end

  def planned(source, category) = source.line(category)&.planned.to_d

  def actual_total(source, category)
    line = source.line(category)
    return BigDecimal("0") unless line

    FiscalYearBudget::QUARTERS.sum(BigDecimal("0")) { |quarter| line.actual(quarter).to_d }
  end

  def percent_of(actual, revised)
    return if revised.zero?

    (actual / revised * 100).to_f
  end

  def warning_for(percent)
    return if percent.nil?

    current = Project.current_fiscal_year(today)
    if budget.fiscal_year == current
      return if entered_quarters.empty?

      :slow if percent < EXPECTED_PER_QUARTER * entered_quarters.size - SLOW_MARGIN
    elsif budget.fiscal_year < current
      :slow if percent < CLOSED_YEAR_MIN
    end
  end

  def period_has_data?(key)
    if key == "plan"
      budget.lines.any? { |line| !line.planned.nil? } || budget.amendments.any?
    else
      entered_quarters.include?(key)
    end
  end

  def sum(side_rows, field) = side_rows.sum(BigDecimal("0")) { |row| row.public_send(field) }
end
