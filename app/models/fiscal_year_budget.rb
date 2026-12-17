# One อบต.'s budget figures for a fiscal year (พ.ศ.): planned and quarterly actual amounts per category,
# budget amendments, per-period workflow state and an audit trail. Real and demo documents may coexist.
class FiscalYearBudget
  include Mongoid::Document
  include Mongoid::Timestamps

  REVENUE_CATEGORIES = {
    "tax" => "ภาษีอากร",
    "fees" => "ค่าธรรมเนียม ค่าปรับ และใบอนุญาต",
    "property_income" => "รายได้จากทรัพย์สิน",
    "misc_income" => "รายได้เบ็ดเตล็ด",
    "shared_tax" => "ภาษีจัดสรร",
    "general_grant" => "เงินอุดหนุนทั่วไป"
  }.freeze
  EXPENSE_CATEGORIES = {
    "central" => "งบกลาง",
    "personnel" => "งบบุคลากร",
    "operations" => "งบดำเนินงาน",
    "investment" => "งบลงทุน",
    "other_expense" => "งบรายจ่ายอื่น",
    "subsidy" => "งบเงินอุดหนุน"
  }.freeze
  CATEGORIES = REVENUE_CATEGORIES.merge(EXPENSE_CATEGORIES).freeze
  OWN_REVENUE = %w[tax fees property_income misc_income].freeze
  PERIODS = %w[plan q1 q2 q3 q4].freeze
  QUARTERS = %w[q1 q2 q3 q4].freeze

  field :organization_key, type: String
  field :fiscal_year, type: Integer
  field :simulated, type: Boolean, default: false
  field :created_by_id, type: Integer
  field :updated_by_id, type: Integer
  # Optimistic-lock token: bumped on every save, including saves that only touch embedded documents.
  field :revision, type: Integer, default: 0

  embeds_many :lines, class_name: "FiscalYearBudget::Line"
  embeds_many :amendments, class_name: "FiscalYearBudget::Amendment"
  embeds_many :periods, class_name: "FiscalYearBudget::Period"
  embeds_many :change_entries, class_name: "FiscalYearBudget::ChangeEntry"

  index({ organization_key: 1, fiscal_year: 1, simulated: 1 }, { unique: true })

  validates :organization_key, presence: true
  validates :fiscal_year, numericality: { only_integer: true, greater_than_or_equal_to: 2500, less_than_or_equal_to: 2700 }
  validates :fiscal_year, uniqueness: { scope: %i[organization_key simulated], message: "นี้มีข้อมูลอยู่แล้ว" }
  validate :lines_and_periods_complete
  validate :amendment_categories_have_lines
  validate :revised_budgets_not_negative

  before_save { self.revision = revision.to_i + 1 }

  def self.build_for(organization_key:, fiscal_year:, user:)
    new(organization_key: organization_key, fiscal_year: fiscal_year, created_by_id: user&.id, updated_by_id: user&.id).tap do |budget|
      REVENUE_CATEGORIES.each_key { |category| budget.lines.build(side: "revenue", category: category) }
      EXPENSE_CATEGORIES.each_key { |category| budget.lines.build(side: "expense", category: category) }
      PERIODS.each { |key| budget.periods.build(key: key) }
    end
  end

  # Real data wins; demo data is only returned while demo data is switched on.
  def self.for_organization(organization_key, fiscal_year)
    scope = where(organization_key: organization_key, fiscal_year: fiscal_year)
    scope.where(:simulated.ne => true).first || (DemoData.visible? ? scope.where(simulated: true).first : nil)
  end

  # The organization's own (non-demo) document. Entry and every write path use this, never demo data.
  def self.real_for(organization_key, fiscal_year)
    where(organization_key: organization_key, fiscal_year: fiscal_year, :simulated.ne => true).first
  end

  # Returns the real document, creating it if needed. When a concurrent request creates the same
  # organization-and-year document first, the save fails on uniqueness and that document is returned.
  def self.find_or_create_real_for!(organization_key:, fiscal_year:, user:)
    real_for(organization_key, fiscal_year) ||
      build_for(organization_key: organization_key, fiscal_year: fiscal_year, user: user).tap(&:save!)
  rescue Mongoid::Errors::Validations, Mongo::Error::OperationFailure => error
    raise if error.is_a?(Mongo::Error::OperationFailure) && error.code != 11_000

    real_for(organization_key, fiscal_year) || raise
  end

  def self.years_for(organization_key)
    DemoData.filter(where(organization_key: organization_key)).distinct(:fiscal_year).sort.reverse
  end

  def line(category) = lines.detect { |line| line.category == category.to_s }
  def period(key) = periods.detect { |period| period.key == key.to_s }

  # The single definition of "this period holds figures": any planned amount or any amendment for the
  # plan, any actual amount for a quarter. Used by the workflow (submit/approve) and the summary.
  def period_has_data?(key)
    if key.to_s == "plan"
      lines.any? { |line| !line.planned.nil? } || amendments.any?
    else
      lines.any? { |line| !line.actual(key).nil? }
    end
  end

  def amendment_delta(category)
    category = category.to_s
    amendments.sum(BigDecimal("0")) do |amendment|
      delta = amendment.to_category == category ? amendment.amount.to_d : BigDecimal("0")
      delta -= amendment.amount.to_d if amendment.kind == "transfer" && amendment.from_category == category
      delta
    end
  end

  private

  # Later code relies on exactly one line per category and one period per key.
  def lines_and_periods_complete
    check_exactly_once(lines.map(&:category), CATEGORIES.keys, "หมวด")
    check_exactly_once(periods.map(&:key), PERIODS, "ช่วงเวลา")
  end

  def check_exactly_once(present, expected, noun)
    (present.tally.select { |_, count| count > 1 }.keys).each do |key|
      errors.add(:base, "#{noun} #{CATEGORIES[key] || key} ซ้ำกัน")
    end
    (expected - present).each { |key| errors.add(:base, "ไม่มี#{noun} #{CATEGORIES[key] || key}") }
  end

  def amendment_categories_have_lines
    amendments.each do |amendment|
      [amendment.from_category, amendment.to_category].compact_blank.each do |category|
        next unless CATEGORIES.key?(category) && line(category).nil?

        errors.add(:base, "การปรับงบอ้างหมวด #{CATEGORIES[category]} ที่ไม่มีรายการ")
      end
    end
  end

  def revised_budgets_not_negative
    lines.each do |line|
      next unless CATEGORIES.key?(line.category)
      next if line.planned.to_d + amendment_delta(line.category) >= 0

      errors.add(:base, "งบหลังปรับของ#{CATEGORIES[line.category]}ติดลบไม่ได้")
    end
  end
end
