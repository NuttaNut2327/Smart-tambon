# One alert received from a Gunpai node. Staff of its organization review it and either confirm it as an incident or
# dismiss it. The organization is copied from the node on receipt and never follows later account changes.
class CameraAlert
  include Mongoid::Document
  include Mongoid::Timestamps

  STATUSES = %w[pending confirming confirmed dismissed].freeze
  LEVELS = %w[info warning critical].freeze
  LATE_AFTER = 5.minutes

  field :node_id, type: BSON::ObjectId
  field :organization_key, type: String
  field :event_id, type: String
  field :station_code, type: String
  field :camera_ref, type: String # The edge's camera_id, which survives a camera rename. Nil when the edge could not tell.
  field :camera_name, type: String
  field :rule_name, type: String
  field :message, type: String
  field :level, type: String
  field :occurred_at, type: Time
  field :received_at, type: Time
  field :status, type: String, default: "pending"
  field :image_key, type: String
  field :thumbnail_key, type: String
  field :image_purged_at, type: Time
  field :claimed_at, type: Time
  field :claimed_by, type: String
  field :incident_id, type: BSON::ObjectId
  field :dismiss_reason, type: String
  field :decided_by, type: String
  field :decided_by_user_id, type: Integer
  field :decided_at, type: Time
  field :duty_notified_at, type: Time
  field :histories, type: Array, default: []

  index({ node_id: 1, event_id: 1 }, { unique: true })
  index({ organization_key: 1, status: 1, occurred_at: -1 })

  validates :node_id, :organization_key, :event_id, :occurred_at, :received_at, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :level, inclusion: { in: LEVELS }

  scope :visible_to, lambda { |user|
    if user.system_admin?
      all
    elsif user.organization_key.present?
      where(organization_key: user.organization_key)
    else
      none
    end
  }

  def node = GunpaiNode.where(_id: node_id).first

  # Looked up on every read, so mapping a camera also applies to the alerts it sent before.
  def cctv_camera = CctvCamera.for_gunpai(node_id, camera_ref)

  def camera_label
    cctv_camera&.name || (node&.reported_camera(camera_ref)&.fetch("title", nil) if camera_ref) || camera_name
  end

  # False when the edge clock runs ahead, because the difference is then negative.
  def late? = received_at - occurred_at > LATE_AFTER
end
