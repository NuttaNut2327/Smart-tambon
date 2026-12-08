# How a news programme (BroadcastProgram) or one of its broadcasts (Broadcast) reaches people. Several modes can be on
# at once: the village PA system, outside notifications (LINE, Telegram, Facebook, …) and an in-app alert that pops up
# for every signed-in staff member of the อบต. Channel picks are kept when a mode is switched off, but only channels of
# the active modes are used.
module BroadcastDelivery
  extend ActiveSupport::Concern

  MODES = {
    "pa" => { label: "ส่งออกระบบเสียงตามสาย", icon: "campaign", hint: "ส่งบทอ่านข่าวผ่าน MQTT ให้อุปกรณ์ปลายทางแปลงเป็นเสียง", kinds: %w[pa_mqtt] },
    "notification" => { label: "ระบบแจ้งเตือน LINE OA", icon: "notifications_active", hint: "ส่งข้อความไปกลุ่ม LINE ที่เลือก",
                        kinds: %w[line telegram signal webhook facebook instagram] },
    "internal" => { label: "แจ้งเตือนภายในระบบ (Internal Alert)", icon: "notification_important", hint: "แสดง popup ให้เจ้าหน้าที่ของ อบต. ที่กำลังใช้งานระบบเห็นทันที และคนที่เข้าระบบภายหลังจนกว่าจะหมดเวลา",
                    kinds: [] }
  }.freeze
  INTERNAL_KIND = "internal_alert".freeze
  PA_AUDIO_FIELDS = { pa_intro_id: "เสียงเปิด", pa_outro_id: "เสียงปิด" }.freeze

  included do
    # nil on records saved before modes existed; #delivery_modes then derives them from the chosen channels.
    field :delivery_modes, type: Array
    field :internal_alert_level, type: String, default: "warning"
    field :internal_alert_hours, type: Integer, default: 24
    PA_AUDIO_FIELDS.each_key { |field_name| field field_name, type: String }

    validates :internal_alert_level, inclusion: { in: Announcement::LEVELS.keys }
    validates :internal_alert_hours, numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 168, message: "ต้องอยู่ระหว่าง 1 ถึง 168 ชั่วโมง" }
    before_validation :normalize_delivery_modes
    validate :pa_clips_must_belong_to_organization
  end

  def self.kind_label(kind) = kind == INTERNAL_KIND ? MODES.dig("internal", :label) : NotificationChannel::KINDS.dig(kind, :label)

  def delivery_modes
    super || legacy_delivery_modes
  end

  def delivers?(mode) = delivery_modes.include?(mode.to_s)
  def delivery_mode_labels = delivery_modes.map { |mode| MODES.dig(mode, :label) }
  def delivery_kinds = MODES.values_at(*delivery_modes).compact.flat_map { |mode| mode[:kinds] }

  def selected_channels
    NotificationChannel.for_organization(organization_key).where(:_id.in => Array(channel_ids)).to_a
  end

  # The channels this record will actually publish to.
  def channels = selected_channels.select { |channel| delivery_kinds.include?(channel.kind) }

  def delivery_attributes_for(ids, notify_staff:)
    picked = NotificationChannel.for_organization(organization_key).where(:_id.in => ids).to_a
    previously_selected = channels.map(&:id)
    picked.select! { |channel| channel.enabled? || previously_selected.include?(channel.id) }
    kinds = picked.map(&:kind)
    modes = MODES.filter_map { |mode, config| mode if (kinds & config[:kinds]).any? }
    modes << "internal" if notify_staff
    { channel_ids: picked.map(&:id), delivery_modes: modes }
  end

  def delivery_targets? = channels.any? || delivers?("internal") || (respond_to?(:publish_to_public_web?) && publish_to_public_web?)

  # e.g. "เสียงตามสาย: หอกระจายข่าว ม.1 · แจ้งเตือนภายในระบบ"
  def delivery_summary
    picked = channels
    summaries = delivery_modes.filter_map do |mode|
      config = MODES[mode]
      next config[:label] if mode == "internal"

      names = picked.select { |channel| config[:kinds].include?(channel.kind) }.map(&:name)
      "#{config[:label]}: #{names.join(', ')}" if names.any?
    end
    summaries << "เว็บไซต์ภาพรวมเหตุการณ์ชุมชน" if respond_to?(:publish_to_public_web?) && publish_to_public_web?
    summaries.join(" · ")
  end

  private

  def legacy_delivery_modes
    kinds = selected_channels.map(&:kind)
    MODES.filter_map { |mode, config| mode if (config[:kinds] & kinds).any? }
  end

  def normalize_delivery_modes
    self.delivery_modes = Array(self[:delivery_modes]).compact_blank.map(&:to_s) & MODES.keys unless self[:delivery_modes].nil?
    self.internal_alert_level = "warning" if internal_alert_level.blank?
    PA_AUDIO_FIELDS.each_key { |field_name| self[field_name] = self[field_name].presence }
  end

  def pa_clips_must_belong_to_organization
    PA_AUDIO_FIELDS.each do |field_name, label|
      clip_id = self[field_name]
      next if !attribute_changed?(field_name.to_s) || clip_id.blank?
      next if BroadcastIntro.for_organization(organization_key).in_library.where(id: clip_id).exists?

      errors.add(field_name, "เลือก#{label}จากคลังของ อบต. นี้")
    end
  end
end
