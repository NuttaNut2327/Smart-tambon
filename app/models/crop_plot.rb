class CropPlot
  include Mongoid::Document
  include Mongoid::Timestamps

  STATUSES = { "planting" => "เตรียมปลูก", "growing" => "กำลังเพาะปลูก", "harvested" => "เก็บเกี่ยวแล้ว" }.freeze
  IMPACT_STATUSES = { "pending" => "รอตรวจสอบ", "affected" => "ได้รับผลกระทบจริง", "unaffected" => "ไม่ได้รับผลกระทบ" }.freeze

  field :organization_key, type: String
  field :owner_user_id, type: Integer
  field :subdistrict_id, type: Integer
  field :name, type: String
  field :parcel_id, type: String
  field :tax_map_number, type: String
  field :latitude, type: Float
  field :longitude, type: Float
  field :village, type: String
  field :subdistrict_name, type: String
  field :district_name, type: String
  field :owner_name, type: String
  field :owner_citizen_id, type: String
  field :owner_phone, type: String
  field :cultivator_type, type: String
  field :cultivator_name, type: String
  field :cultivator_phone, type: String
  field :right_document_type, type: String
  field :right_document_number, type: String
  field :land_number, type: String
  field :survey_page_number, type: String
  field :map_sheet_number, type: String
  field :farmer_name, type: String
  field :farmer_phone, type: String
  field :water_source, type: String
  field :geometry, type: Hash
  field :area_rai, type: Float
  field :document_area_sqw, type: Float
  field :agricultural_area_sqw, type: Float
  field :unused_area_sqw, type: Float
  field :water_road_area_sqw, type: Float
  field :farm_activities, type: Array, default: []
  field :buildings, type: Array, default: []
  field :photos, type: Array, default: []
  field :owner_signature, type: Hash
  field :surveyor_signature, type: Hash
  field :surveyor_name, type: String
  field :surveyed_on, type: Date
  field :crop_cycles, type: Array, default: []
  field :impact_reviews, type: Array, default: []

  index({ organization_key: 1, updated_at: -1 })
  before_validation :assign_default_name
  validates :organization_key, :name, :geometry, presence: true
  validates :area_rai, numericality: { greater_than: 0 }, allow_nil: true
  validates :latitude, numericality: { in: -90..90 }, allow_nil: true
  validates :longitude, numericality: { in: -180..180 }, allow_nil: true
  validates :owner_citizen_id, format: { with: /\A\d{13}\z/, message: "ต้องเป็นตัวเลข 13 หลัก" }, allow_blank: true
  validates :document_area_sqw, :agricultural_area_sqw, :unused_area_sqw, :water_road_area_sqw,
    numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :area_parts_within_document
  validate :activity_areas_within_plot
  validate :dates_are_consistent

  scope :visible_to, ->(user) { user.system_admin? ? all : where(organization_key: user.organization_key) }

  def current_cycle
    crop_cycles.max_by { |cycle| cycle["planted_on"].to_s }
  end

  def display_code
    "AG-#{id.to_s.last(8).upcase}"
  end

  def impact_review_for(incident)
    impact_reviews.find { |review| review["incident_id"] == incident.id.to_s }
  end

  private

  def assign_default_name
    return if name.present?

    self.name = if parcel_id.present?
      "แปลง #{parcel_id}"
    elsif tax_map_number.present?
      "แปลง #{tax_map_number}"
    else
      "แปลง #{id.to_s.last(6).upcase}"
    end
  end

  def area_parts_within_document
    return if document_area_sqw.blank? || document_area_sqw.zero?

    used = agricultural_area_sqw.to_f + unused_area_sqw.to_f + water_road_area_sqw.to_f
    errors.add(:base, "พื้นที่แต่ละส่วนรวมกันต้องไม่เกินเนื้อที่ตามเอกสารสิทธิ์") if used > document_area_sqw + 0.01
  end

  def activity_areas_within_plot
    return unless area_rai.to_f.positive?

    used = Array(farm_activities).sum do |activity|
      activity["area_rai"].to_f + activity["area_ngan"].to_f / 4 + activity["area_wah"].to_f / 400
    end
    errors.add(:farm_activities, "พื้นที่กิจกรรมรวมกันต้องไม่เกินพื้นที่แปลงจากแผนที่") if used > area_rai + 0.01
    if agricultural_area_sqw.to_f.positive? && used > agricultural_area_sqw / 400 + 0.01
      errors.add(:farm_activities, "พื้นที่กิจกรรมรวมกันต้องไม่เกินเนื้อที่ทำเกษตรจริง")
    end
  end

  def dates_are_consistent
    errors.add(:surveyed_on, "ต้องไม่เป็นวันที่ในอนาคต") if surveyed_on.present? && surveyed_on > Date.current

    activities = Array(farm_activities)
    activities.each_with_index do |activity, index|
      ended = parse_plot_date(activity["ended_on"], "วันที่เลิกทำกิจกรรมรายการที่ #{index + 1}")
      next unless ended

      linked = Array(crop_cycles).select do |cycle|
        cycle["activity_id"] == (activity["id"].presence || "legacy-#{index}") ||
          (cycle["activity_id"].blank? && activities.size == 1)
      end
      linked.each do |cycle|
        started = parse_plot_date(cycle["planted_on"], "วันที่เริ่มของข้อมูลผลผลิต")
        finished = parse_plot_date(cycle["expected_harvest_on"], "วันที่คาดว่าจะสิ้นสุดของข้อมูลผลผลิต")
        if started && ended < started
          errors.add(:base, "วันที่เลิกทำกิจกรรม #{activity['kind']} ต้องไม่ก่อนวันที่เริ่มของข้อมูลผลผลิต")
        end
        if finished && ended < finished
          errors.add(:base, "วันที่เลิกทำกิจกรรม #{activity['kind']} ต้องไม่ก่อนวันที่คาดว่าจะสิ้นสุดของข้อมูลผลผลิต")
        end
      end
    end

    Array(crop_cycles).each_with_index do |cycle, index|
      started = parse_plot_date(cycle["planted_on"], "วันที่เริ่มของข้อมูลผลผลิตรายการที่ #{index + 1}")
      finished = parse_plot_date(cycle["expected_harvest_on"], "วันที่คาดว่าจะสิ้นสุดของข้อมูลผลผลิตรายการที่ #{index + 1}")
      errors.add(:base, "วันที่คาดว่าจะสิ้นสุดต้องไม่ก่อนวันที่เริ่มของข้อมูลผลผลิตรายการที่ #{index + 1}") if started && finished && finished < started
    end

    Array(buildings).each_with_index do |building, index|
      next if building["built_year"].blank?

      year = Integer(building["built_year"], exception: false)
      unless year && year.between?(2400, Date.current.year + 543)
        errors.add(:base, "ปีที่สร้างสิ่งปลูกสร้างรายการที่ #{index + 1} ต้องอยู่ระหว่าง พ.ศ. 2400 ถึงปีปัจจุบัน")
      end
    end
  end

  def parse_plot_date(value, label)
    return if value.blank?

    Date.iso8601(value.to_s)
  rescue Date::Error
    errors.add(:base, "#{label} ไม่ถูกต้อง")
    nil
  end
end
