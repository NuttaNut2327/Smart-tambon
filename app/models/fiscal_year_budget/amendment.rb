class FiscalYearBudget
  class Amendment
    include Mongoid::Document

    KINDS = %w[transfer supplementary other].freeze

    embedded_in :fiscal_year_budget

    field :kind, type: String
    field :occurred_on, type: Date
    field :from_category, type: String
    field :to_category, type: String
    field :amount, type: BigDecimal
    field :reference, type: String
    field :note, type: String
    field :created_by_id, type: Integer
    field :created_by_name, type: String

    validates :kind, inclusion: { in: KINDS }
    validates :occurred_on, presence: true
    validates :to_category, inclusion: { in: FiscalYearBudget::CATEGORIES.keys, message: "ไม่ถูกต้อง" }
    validates :from_category, inclusion: { in: FiscalYearBudget::CATEGORIES.keys, message: "ไม่ถูกต้อง" }, allow_blank: true
    validates :amount, numericality: { greater_than: 0, message: "ต้องมากกว่า 0" }
    validate :transfer_rules

    private

    def transfer_rules
      return unless kind == "transfer"

      if from_category.blank?
        errors.add(:from_category, "ต้องระบุหมวดต้นทาง")
        return
      end
      errors.add(:to_category, "ต้องต่างจากหมวดต้นทาง") if from_category == to_category
      return if FiscalYearBudget::REVENUE_CATEGORIES.key?(from_category) == FiscalYearBudget::REVENUE_CATEGORIES.key?(to_category)

      errors.add(:to_category, "ต้องอยู่ฝั่งเดียวกับหมวดต้นทาง")
    end
  end
end
