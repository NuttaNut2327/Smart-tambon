class TaxRecord
  include Mongoid::Document
  include Mongoid::Timestamps

  TAX_TYPES = TaxYearSetting::TAX_TYPES
  REVIEW_STATUSES = { "pending" => "รอรับเรื่อง", "reviewing" => "กำลังตรวจสอบ", "assessed" => "ประเมินแล้ว", "rejected" => "ส่งกลับแก้ไข" }.freeze
  LAND_USES = { "agricultural" => "เกษตรกรรม", "residential" => "ที่อยู่อาศัย", "commercial" => "อื่น ๆ / พาณิชยกรรม", "vacant" => "ที่ดินว่างเปล่า" }.freeze
  SIGN_KINDS = { "thai" => "อักษรไทยทั้งหมด", "mixed" => "อักษรไทยปนต่างประเทศหรือภาพ", "foreign" => "ไม่มีอักษรไทย หรืออักษรไทยอยู่ใต้ตัวอักษรต่างประเทศ" }.freeze

  field :organization_key, type: String
  field :owner_user_id, type: Integer
  field :tax_year, type: Integer
  field :tax_type, type: String
  field :source, type: String, default: "staff"
  field :review_status, type: String, default: "pending"
  field :reference_code, type: String
  field :taxpayer_name, type: String
  field :taxpayer_phone, type: String
  field :taxpayer_identifier, type: String
  field :property_name, type: String
  field :address, type: String
  field :parcel_number, type: String
  field :latitude, type: Float
  field :longitude, type: Float
  field :sign_kind, type: String
  field :sign_width_cm, type: Float
  field :sign_height_cm, type: Float
  field :sign_count, type: Integer
  field :sign_items, type: Array, default: []
  field :land_use, type: String
  field :land_area_sqw, type: Float
  field :building_area_sqm, type: Float
  field :land_appraised_value, type: BigDecimal
  field :building_appraised_value, type: BigDecimal
  field :primary_residence, type: Boolean, default: false
  field :assessed_amount, type: BigDecimal
  field :fine_amount, type: BigDecimal, default: 0
  field :paid_amount, type: BigDecimal, default: 0
  field :due_on, type: Date
  field :paid_on, type: Date
  field :notes, type: String
  field :reporter_line_user_id, type: String
  field :reporter_line_display_name, type: String
  field :reviewed_by_user_id, type: Integer
  field :photos, type: Array, default: []

  index({ organization_key: 1, tax_year: -1, tax_type: 1 })
  index({ organization_key: 1, review_status: 1 })
  index({ reference_code: 1 }, unique: true)

  before_validation :normalize_fields
  validates :organization_key, :tax_year, :tax_type, :taxpayer_name, :taxpayer_phone, :address, presence: true
  validates :tax_type, inclusion: { in: TAX_TYPES.keys }
  validates :review_status, inclusion: { in: REVIEW_STATUSES.keys }
  validates :tax_year, numericality: { only_integer: true, greater_than_or_equal_to: 2500, less_than_or_equal_to: 2700 }
  validates :latitude, numericality: { greater_than_or_equal_to: -90, less_than_or_equal_to: 90 }, allow_nil: true
  validates :longitude, numericality: { greater_than_or_equal_to: -180, less_than_or_equal_to: 180 }, allow_nil: true
  validates :assessed_amount, :fine_amount, :paid_amount, :land_appraised_value, :building_appraised_value,
    numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :paired_coordinates
  validate :tax_specific_fields

  def effective_due_on(setting = nil)
    setting ? setting.effective_payment_due_on : due_on
  end
  def balance = [(assessed_amount || 0).to_d + (fine_amount || 0).to_d - (paid_amount || 0).to_d, 0.to_d].max
  def payment_status(setting = nil, today: Date.current)
    return "รอตรวจสอบ" if %w[pending reviewing rejected].include?(review_status)
    return "ชำระครบ" if assessed_amount.present? && balance.zero?
    return "เกินกำหนด" if effective_due_on(setting) && today > effective_due_on(setting)
    return "ชำระบางส่วน" if paid_amount.to_d.positive?

    "รอชำระ"
  end

  def signs
    return sign_items if sign_items.present?
    return [] if sign_kind.blank? && sign_width_cm.blank? && sign_height_cm.blank?

    [{ "kind" => sign_kind, "width_cm" => sign_width_cm, "height_cm" => sign_height_cm }]
  end

  def estimated_sign_tax
    TaxSignTaxCalculator.total(signs, tax_year: tax_year)
  end

  private

  def normalize_fields
    %i[taxpayer_name taxpayer_phone taxpayer_identifier property_name address parcel_number notes].each do |key|
      self[key] = self[key].to_s.strip.presence
    end
    self.reference_code ||= "TAX-#{SecureRandom.hex(5).upcase}"
  end

  def paired_coordinates
    errors.add(:base, "กรุณาระบุทั้งละติจูดและลองจิจูด") if latitude.present? != longitude.present?
  end

  def tax_specific_fields
    if tax_type == "sign"
      errors.add(:sign_items, "กรุณาเพิ่มข้อมูลป้ายอย่างน้อย 1 ป้าย") if signs.empty?
      signs.each_with_index do |item, index|
        errors.add(:sign_items, "ป้ายที่ #{index + 1}: กรุณาเลือกประเภทป้าย") unless SIGN_KINDS.key?(item["kind"])
        %w[width_cm height_cm].each do |key|
          errors.add(:sign_items, "ป้ายที่ #{index + 1}: ขนาดต้องมากกว่า 0") unless item[key].to_f.positive?
        end
        if item["installed_on"].present? && (Date.iso8601(item["installed_on"]).year + 543 > tax_year.to_i rescue true)
          errors.add(:sign_items, "ป้ายที่ #{index + 1}: วันที่ติดตั้งต้องไม่เกินปีภาษี")
        end
      end
    elsif tax_type == "land"
      errors.add(:land_use, "กรุณาเลือกการใช้ประโยชน์") unless LAND_USES.key?(land_use)
      errors.add(:land_area_sqw, "ต้องมากกว่า 0") unless land_area_sqw.to_f.positive?
      errors.add(:building_area_sqm, "ต้องไม่ติดลบ") if building_area_sqm.present? && building_area_sqm.negative?
    end
  end
end
