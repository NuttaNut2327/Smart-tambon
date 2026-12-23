# One alert received from a Gunpai node. Staff of its organization review it and either confirm it as an incident or
# dismiss it. The organization is copied from the node on receipt and never follows later account changes.
class CameraAlert
  include Mongoid::Document
  include Mongoid::Timestamps

  STATUSES = %w[pending confirming confirmed dismissed].freeze
  LEVELS = %w[info warning critical].freeze
  AWAITING_REVIEW = %w[pending confirming].freeze
  LEVEL_LABELS = { "info" => "ข้อมูล", "warning" => "เตือน", "critical" => "วิกฤต" }.freeze
  DISMISS_REASONS = { "false_detection" => "ตรวจผิด", "not_incident" => "ไม่ใช่เหตุ", "duplicate" => "ซ้ำ" }.freeze
  LATE_AFTER = 5.minutes
  # Someone else may finish a confirmation that has been running for this long.
  CLAIM_TIMEOUT = 2.minutes
  # Pictures that no confirmed alert uses are deleted after this time.
  IMAGE_RETENTION = 30.days
  IMAGE_EXPIRES = %w[pending dismissed].freeze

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
  field :image_purged_at, type: Time # Set before the picture is deleted. The keys go once it is gone.
  field :claimed_at, type: Time
  field :claimed_by, type: String
  field :incident_id, type: BSON::ObjectId # Fixed by the first attempt to confirm. Only the status says whether it succeeded.
  field :incident_notified_at, type: Time # When the notification about the new incident was queued.
  field :dismiss_reason, type: String
  field :decided_by, type: String
  field :decided_by_user_id, type: Integer
  field :decided_at, type: Time
  field :duty_notified_at, type: Time # When the after-hours message was queued. Nil again when no send was attempted.
  field :histories, type: Array, default: []

  index({ node_id: 1, event_id: 1 }, { unique: true })
  index({ organization_key: 1, status: 1, occurred_at: -1, _id: -1 })
  index({ node_id: 1, duty_notified_at: 1 })
  index({ received_at: 1 }, { partial_filter_expression: { image_key: { "$type" => "string" } } })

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

  # An alert being confirmed is still under review until its incident exists.
  scope :awaiting_review, -> { where(:status.in => AWAITING_REVIEW) }
  # A picture that is already marked stays deletable after a confirm, because that confirm did not use it.
  scope :image_deletable, -> { any_of({ :status.in => IMAGE_EXPIRES }, { :image_purged_at.ne => nil }) }
  # The id settles alerts of the same second, so that pages never repeat or skip one.
  scope :newest_first, -> { order_by(occurred_at: :desc, _id: :desc) }

  # Loads the nodes and cameras of a whole page at once. The alerts keep them, so use this only for display.
  def self.preload_sources(alerts)
    node_ids = alerts.map(&:node_id).uniq
    nodes = GunpaiNode.where(:_id.in => node_ids).to_a.index_by(&:id)
    cameras = CctvCamera.where(:gunpai_node_id.in => node_ids, :gunpai_camera_id.in => alerts.map(&:camera_ref).compact_blank.uniq)
                        .to_a.index_by { |camera| [camera.gunpai_node_id, camera.gunpai_camera_id] }
    alerts.each { |alert| alert.sources = { node: nodes[alert.node_id], camera: cameras[[alert.node_id, alert.camera_ref]] } }
  end

  # Deletes the pictures of alerts that nobody confirmed in time and returns how many alerts lost theirs. An alert whose
  # delete fails keeps its keys, so the next run tries again.
  def self.purge_expired_images!(now = Time.current)
    failures = []
    expired = image_deletable.where(:received_at.lte => now - IMAGE_RETENTION, image_key: { "$type" => "string" })
    purged = expired.count do |alert|
      alert.purge_image!
    rescue StandardError => error
      failures << error.class.name
      false
    end
    Rails.logger.error("Camera alert pictures not deleted: #{failures.tally}") if failures.any?
    purged
  end

  attr_writer :sources

  def node = @sources ? @sources[:node] : GunpaiNode.where(_id: node_id).first

  # Looked up on every read unless preloaded, so mapping a camera also applies to the alerts it sent before.
  def cctv_camera = @sources ? @sources[:camera] : CctvCamera.for_gunpai(node_id, camera_ref)

  def camera_label
    cctv_camera&.name || (node&.reported_camera(camera_ref)&.fetch("title", nil) if camera_ref) || camera_name
  end

  # False when the edge clock runs ahead, because the difference is then negative.
  def late? = received_at - occurred_at > LATE_AFTER
  def late_minutes = ((received_at - occurred_at) / 60).floor

  def image? = image_key.present? && image_purged_at.nil?
  def title = message.presence || rule_name.presence || "แจ้งเตือนจากกล้อง"
  def level_label = LEVEL_LABELS.fetch(level)
  def dismiss_reason_label = DISMISS_REASONS[dismiss_reason]

  # A confirmation that stopped halfway can be decided again: confirming finishes it.
  def decidable? = status == "pending" || (status == "confirming" && claimed_at.present? && claimed_at <= CLAIM_TIMEOUT.ago)
  def confirmable? = decidable? && cctv_camera.present?

  # First marks the picture as gone, in one write that requires that the alert is still unconfirmed. A confirm that claimed
  # the alert earlier makes that write fail and keeps the picture. A later one sees the mark and never uses the picture.
  # The mark stays when the delete fails, because a delete whose reply was lost may still be applied at any time. The next
  # run then finishes the delete, whatever became of the alert.
  def purge_image!
    marked = self.class.image_deletable.where(_id: id).find_one_and_update({ "$set" => { image_purged_at: Time.current } })
    return false unless marked

    CameraAlerts::ImageStore.delete(marked.image_key, marked.thumbnail_key)
    self.class.where(_id: id).find_one_and_update({ "$set" => { image_key: nil, thumbnail_key: nil } })
    true
  end

  # True for an undecided alert when an attempt to confirm it seemed to fail but its incident was created after all.
  def incident_open? = incident_id.present? && Incident.where(_id: incident_id, deleted_at: nil).exists?

  # One conditional write, so only the first decision on an alert counts. False when it was already decided, is being
  # confirmed or has an open incident. Matching the claim as it was loaded makes sure that nobody took it over and that no
  # attempt to confirm came after that check. A process that was only slow finds its claim gone and withdraws its incident.
  def dismiss!(user:, reason:)
    label = DISMISS_REASONS[reason] || raise(ArgumentError, "unknown dismiss reason")
    return false if !decidable? || incident_open?

    now = Time.current
    updated = self.class.where(_id: id, status:, claimed_at:, incident_id:, incident_notified_at:).find_one_and_update(
      { "$set" => { status: "dismissed", dismiss_reason: reason, decided_by: user.username, decided_by_user_id: user.id,
                    decided_at: now, updated_at: now },
        "$push" => { histories: { "title" => "ปัดตก: #{label}", "occurred_at" => now.utc.iso8601, "actor" => user.username } } }
    )
    updated.present?
  end
end
