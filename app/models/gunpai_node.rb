# One Gunpai camera edge machine. It belongs to a single organization and authenticates with its own token.
class GunpaiNode
  include Mongoid::Document
  include Mongoid::Timestamps

  ONLINE_WINDOW = 5.minutes
  DUTY_TIME_ZONE = "Asia/Bangkok"
  CLOCK_FORMAT = /\A([01]\d|2[0-3]):[0-5]\d\z/

  field :name, type: String
  field :organization_key, type: String
  field :subdistrict_id, type: Integer
  field :responsible_user_id, type: Integer
  field :token_digest, type: String
  field :revoked_at, type: Time
  field :last_seen_at, type: Time
  field :reported_cameras, type: Array, default: []
  field :duty_from, type: String, default: "18:00"
  field :duty_to, type: String, default: "06:00"
  field :histories, type: Array, default: []

  # Sparse, because a node has no digest until its first token is issued.
  index({ token_digest: 1 }, { unique: true, sparse: true })
  index({ organization_key: 1 })

  # Set by the controller so the area and organization can be checked against the editor's.
  attr_accessor :acting_user

  before_validation :normalize_name
  before_validation :fix_organization_key

  validates :name, :organization_key, :subdistrict_id, :responsible_user_id, presence: true
  validates :duty_from, :duty_to, format: { with: CLOCK_FORMAT, message: "ต้องเป็นเวลา 24 ชั่วโมง เช่น 18:00" }
  validate :responsible_user_must_be_valid
  validate :node_must_be_inside_acting_user_scope

  scope :visible_to, lambda { |user|
    if user.system_admin?
      all
    elsif user.organization_key.present?
      where(organization_key: user.organization_key)
    else
      none
    end
  }

  def self.digest(token) = Digest::SHA256.hexdigest(token)

  def self.authenticate(token)
    return if token.blank?

    where(token_digest: digest(token.to_s), revoked_at: nil).first
  end

  # Token, revocation and history writes are atomic and skip validation, so they still work after the
  # responsible user became invalid and never move the node to another organization.
  def issue_token!
    token = SecureRandom.urlsafe_base64(32)
    set(token_digest: self.class.digest(token))
    token
  end

  def revoke! = set(revoked_at: Time.current)
  def revoked? = revoked_at.present?

  def record_history!(title, actor)
    push(histories: { "title" => title, "occurred_at" => Time.current.utc.iso8601, "actor" => actor.username })
  end

  def online?(now = Time.current)
    last_seen_at.present? && last_seen_at >= now - ONLINE_WINDOW
  end

  def status
    return "revoked" if revoked?

    online? ? "online" : "offline"
  end

  def status_label = { "online" => "ออนไลน์", "offline" => "ออฟไลน์", "revoked" => "ยกเลิกแล้ว" }.fetch(status)

  # Nil when the account was deleted, became a system admin, or left the node's organization or area.
  def responsible_user
    user = User.find_by(id: responsible_user_id)
    user if user && eligible_responsible_user?(user)
  end

  # From inclusive, to exclusive. Equal values mean all day.
  def duty_time?(time)
    clock = time.in_time_zone(DUTY_TIME_ZONE).strftime("%H:%M")
    return true if duty_from == duty_to
    return clock >= duty_from && clock < duty_to if duty_from < duty_to

    clock >= duty_from || clock < duty_to
  end

  def manageable_by?(user)
    return true if user.system_admin?

    user.subdistrict_admin? && user.organization_key.present? && user.organization_key == organization_key
  end

  # The camera as the edge last described it, or nil when it is not in the latest heartbeat.
  def reported_camera(camera_id) = reported_cameras.find { |camera| camera["camera_id"] == camera_id }

  def subdistrict = subdistrict_id && Subdistrict.find_by(id: subdistrict_id)

  private

  def normalize_name
    self.name = name.to_s.strip.presence
  end

  # Copied from the responsible user on creation and never changed afterwards, so a node and its alerts
  # cannot move to another organization when that account does.
  def fix_organization_key
    return self.organization_key = organization_key_was unless new_record?

    user = User.find_by(id: responsible_user_id)
    self.organization_key = (user.organization_key if user && !user.system_admin?)
  end

  def eligible_responsible_user?(user)
    !user.system_admin? && user.organization_key == organization_key && user.accessible_subdistrict_ids.include?(subdistrict_id)
  end

  def responsible_user_must_be_valid
    return if responsible_user_id.blank? || subdistrict_id.blank? || responsible_user

    errors.add(:responsible_user_id, "ต้องเป็นบัญชีของ อบต. ที่ดูแลตำบลของโหนด และไม่ใช่ผู้ดูแลระบบ")
  end

  def node_must_be_inside_acting_user_scope
    return if acting_user.nil? || acting_user.system_admin?

    if subdistrict_id.present? && acting_user.accessible_subdistrict_ids.exclude?(subdistrict_id)
      errors.add(:subdistrict_id, "อยู่นอกพื้นที่ที่คุณดูแล")
    end
    if organization_key.present? && organization_key != acting_user.organization_key
      errors.add(:responsible_user_id, "ต้องเป็นบัญชีในองค์กรของคุณ")
    end
  end
end
