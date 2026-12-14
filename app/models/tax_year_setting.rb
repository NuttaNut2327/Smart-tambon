class TaxYearSetting
  include Mongoid::Document
  include Mongoid::Timestamps

  TAX_TYPES = { "sign" => "ภาษีป้าย", "land" => "ภาษีที่ดินและสิ่งปลูกสร้าง" }.freeze

  field :organization_key, type: String
  field :tax_year, type: Integer
  field :tax_type, type: String
  field :filing_starts_on, type: Date
  field :filing_ends_on, type: Date
  field :assessment_starts_on, type: Date
  field :assessment_ends_on, type: Date
  field :payment_starts_on, type: Date
  field :payment_ends_on, type: Date
  field :extended_filing_ends_on, type: Date
  field :extended_assessment_ends_on, type: Date
  field :extended_payment_ends_on, type: Date
  field :notes, type: String

  index({ organization_key: 1, tax_year: 1, tax_type: 1 }, unique: true)
  validates :organization_key, :tax_year, :tax_type, presence: true
  validates :tax_type, inclusion: { in: TAX_TYPES.keys }
  validates :tax_year, numericality: { only_integer: true, greater_than_or_equal_to: 2500, less_than_or_equal_to: 2700 }
  validate :ordered_dates

  def effective_payment_due_on = extended_payment_ends_on || payment_ends_on

  private

  def ordered_dates
    %i[filing assessment payment].each do |stage|
      original = public_send("#{stage}_ends_on")
      extended = public_send("extended_#{stage}_ends_on")
      errors.add("extended_#{stage}_ends_on", "ต้องไม่ก่อนกำหนดเดิม") if original && extended && extended < original
    end
    %i[filing assessment payment].each do |stage|
      starts_on = public_send("#{stage}_starts_on")
      ends_on = public_send("#{stage}_ends_on")
      if starts_on && ends_on && starts_on > ends_on
        errors.add("#{stage}_ends_on", "ต้องไม่ก่อนวันเริ่ม")
      end
    end
  end
end
