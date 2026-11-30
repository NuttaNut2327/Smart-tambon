class FiscalYearBudget
  class Line
    include Mongoid::Document

    SIDES = %w[revenue expense].freeze
    MONEY_FIELDS = %i[planned actual_q1 actual_q2 actual_q3 actual_q4].freeze

    embedded_in :fiscal_year_budget

    field :side, type: String
    field :category, type: String
    field :planned, type: BigDecimal
    field :actual_q1, type: BigDecimal
    field :actual_q2, type: BigDecimal
    field :actual_q3, type: BigDecimal
    field :actual_q4, type: BigDecimal
    field :program, type: String

    validates :side, inclusion: { in: SIDES }
    validates :category, inclusion: { in: FiscalYearBudget::CATEGORIES.keys, message: "ไม่ถูกต้อง" }
    validates(*MONEY_FIELDS, numericality: { greater_than_or_equal_to: 0, message: "ต้องไม่ติดลบ" }, allow_nil: true)
    validate :side_matches_category

    # Quarter amount (not cumulative); nil means not entered yet.
    def actual(quarter) = self["actual_#{quarter}"]

    private

    def side_matches_category
      expected = FiscalYearBudget::REVENUE_CATEGORIES.key?(category) ? "revenue" : "expense"
      errors.add(:side, "ไม่ตรงกับหมวด") if FiscalYearBudget::CATEGORIES.key?(category) && side != expected
    end
  end
end
