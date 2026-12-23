module CameraAlerts
  # Opens the one incident of a confirmed alert. The first claim also fixes the id its incident will get, and every later
  # attempt uses that id, so an insert that lands late can never become a second incident. Every write to the alert after
  # the claim requires that claim, so someone who was too slow and got overtaken changes nothing.
  class Confirm
    class Unmapped < StandardError; end
    class NoResponsibleUser < StandardError; end
    class InProgress < StandardError; end
    class NotPending < StandardError; end

    # already_confirmed: the incident was opened by someone else, so the submitted values were not used.
    Result = Struct.new(:incident, :already_confirmed, :photo_failed, keyword_init: true)

    SEVERITY_BY_LEVEL = { "info" => "general", "warning" => "urgent", "critical" => "critical" }.freeze
    SOURCE_NAME = "กล้อง AI (Gunpai)"
    ATTRIBUTES = %i[title occurred_at severity latitude longitude location_name].freeze
    COORDINATE_LIMITS = { latitude: 90, longitude: 180 }.freeze

    def self.call(...) = new(...).call

    # An unsaved incident with the values the form starts with.
    def self.suggestion(alert)
      camera = alert.cctv_camera
      Incident.new(title: alert.title, occurred_at: alert.occurred_at, severity: SEVERITY_BY_LEVEL[alert.level],
                   location_name: camera&.name, latitude: camera&.latitude, longitude: camera&.longitude)
    end

    def initialize(alert:, user:, attributes:)
      @alert = alert
      @user = user
      @attributes = attributes.to_h.symbolize_keys.slice(*ATTRIBUTES)
    end

    def call
      return already_confirmed(@alert) if @alert.status == "confirmed"
      raise NotPending if @alert.status == "dismissed"

      # An earlier attempt may have got as far as the incident, and then only the rest is left to do.
      earlier = find_incident(@alert.incident_id)
      draft = earlier ? nil : build_incident
      claimed = claim(draft)
      return unclaimable unless claimed

      earlier ||= find_incident(claimed.incident_id)
      incident = earlier || create(draft)
      notify(incident)
      photo_failed = !attach_photo(incident)
      finished = finish(incident)
      discard_unused_images(incident)
      withdraw_if_dismissed(incident) unless finished
      Result.new(incident:, already_confirmed: !finished || earlier.present?, photo_failed:)
    end

    private

    def find_incident(id) = id && Incident.where(_id: id).first

    # Checked before claiming, so a refusal never touches the alert.
    def build_incident
      camera = @alert.cctv_camera || raise(Unmapped)
      node = @alert.node
      owner = node&.responsible_user || raise(NoResponsibleUser)
      incident = Incident.new(@attributes)
      incident.assign_attributes(
        category: "general", status: "pending", backdated: true, report_source_name: SOURCE_NAME,
        user_id: @user.id, owner_user_id: owner.id, access_area_id: owner.access_area&.id, subdistrict_id: node.subdistrict_id,
        histories: [history("ยืนยันแจ้งเตือนจากกล้อง", "description" => "เปิดเหตุการณ์จากแจ้งเตือนของ#{camera.name}", "resources" => [])],
        skip_creation_notification: true
      )
      validate!(incident)
      incident
    end

    def validate!(incident)
      incident.valid?
      COORDINATE_LIMITS.each do |name, limit|
        next if incident[name]&.between?(-limit, limit)

        incident.errors.add(name, "ต้องอยู่ระหว่าง -#{limit} ถึง #{limit}")
      end
      raise Mongoid::Errors::Validations, incident if incident.errors.any?
    end

    # One conditional write. The alert gets the draft's id only when no earlier attempt has given it one.
    def claim(draft)
      @claimed_at = Time.current
      claimed = CameraAlert.where(_id: @alert.id).any_of(
        { status: "pending" }, { status: "confirming", :claimed_at.lte => @claimed_at - CameraAlert::CLAIM_TIMEOUT }
      ).find_one_and_update(
        [{ "$set" => { status: "confirming", claimed_at: @claimed_at.utc, claimed_by: @user.username, updated_at: @claimed_at.utc,
                       incident_id: { "$ifNull" => ["$incident_id", draft&.id] } } }],
        return_document: :after
      )
      draft._id = claimed.incident_id if claimed && draft
      claimed
    end

    def unclaimable
      current = CameraAlert.where(_id: @alert.id).first
      return already_confirmed(current) if current&.status == "confirmed"

      raise current.nil? || current.status == "dismissed" ? NotPending : InProgress
    end

    def already_confirmed(alert)
      Result.new(incident: find_incident(alert.incident_id), already_confirmed: true, photo_failed: false)
    end

    # A failed insert may still have been applied when only its reply was lost, and a duplicate id means that another
    # claimant was faster. So the database decides whether the incident exists.
    def create(draft)
      draft.save!
      draft
    rescue StandardError => error
      stored_after(error, draft.id) || release_and_raise(error)
    end

    # When it stays unknown whether the incident exists, the claim is left for a later confirm to finish.
    def stored_after(error, id)
      find_incident(id)
    rescue StandardError
      raise error
    end

    def release_and_raise(error)
      begin
        update_claimed({ "$set" => { status: "pending", updated_at: Time.current },
                         "$unset" => { claimed_at: "", claimed_by: "" } })
      rescue Mongo::Error => release_error
        Rails.logger.error("Camera alert #{@alert.id} stays claimed: #{release_error.class}")
      end
      raise error
    end

    # Marked before queueing, so that nobody who continues this claim announces the incident again.
    def notify(incident)
      incident.notify_channels if update_claimed({ "$set" => { incident_notified_at: Time.current } }, { incident_notified_at: nil })
    end

    # False when there is a picture that could not be attached.
    def attach_photo(incident)
      return true unless @alert.image? && incident.camera_photo_id.nil? && claimed?

      image = ImageLibrary.import_data!(data: ImageStore.read(@alert.image_key), filename: photo_filename,
                                        original_content_type: "image/jpeg", source: "incident", uploaded_by: @user.username,
                                        owner_user_id: incident.owner_user_id, subdistrict_id: incident.subdistrict_id)
      append_photo(incident, image) if claimed? # The import takes long enough to be overtaken.
      true
    rescue StandardError => error
      Rails.logger.error("Camera alert photo could not be attached: #{error.class}")
      false
    end

    # One conditional append, so photos that staff add meanwhile stay and the camera photo is never added twice.
    # IncidentPhotoUploadService.attach! writes the whole list instead.
    def append_photo(incident, image)
      Incident.where(_id: incident.id, camera_photo_id: nil, :"photos.library_image_id".ne => image.id.to_s)
              .find_one_and_update({ "$push" => { photos: image.attachment }, "$set" => { camera_photo_id: image.id.to_s } })
      incident.reload
    end

    def photo_filename = "camera-alert-#{@alert.id}.jpg"

    # Removes copies of the picture that were imported for this alert but not attached. Only once the alert is decided:
    # until then another claimant may be about to attach one. Whoever imports or decides last therefore cleans up.
    def discard_unused_images(incident)
      return unless @alert.image? && CameraAlert.where(_id: @alert.id, :status.in => %w[confirmed dismissed]).exists?

      LibraryImage.where(owner_user_id: incident.owner_user_id, original_filename: photo_filename).each do |image|
        next if image.in_use? || Incident.where("photos.library_image_id" => image.id.to_s).exists?

        ImageLibrary.destroy!(image)
      end
    rescue StandardError => error
      Rails.logger.error("Unused camera alert photos could not be removed: #{error.class}")
    end

    def finish(incident)
      now = Time.current
      update_claimed({ "$set" => { status: "confirmed", decided_by: @user.username, decided_by_user_id: @user.id,
                                   decided_at: now, updated_at: now },
                       "$push" => { histories: history("ยืนยันเป็นเหตุการณ์ #{incident.reference_code}") } })
    end

    # The insert took so long that the alert was released and dismissed. The incident is hidden like a deleted one.
    def withdraw_if_dismissed(incident)
      return unless CameraAlert.where(_id: @alert.id, status: "dismissed").exists?

      incident.set(deleted_at: Time.current, deleted_by: @user.username)
      raise NotPending
    end

    def own_claim = CameraAlert.where(_id: @alert.id, status: "confirming", claimed_at: @claimed_at)
    def claimed? = own_claim.exists?

    # Nil when someone else has taken over the claim.
    def update_claimed(update, conditions = {}) = own_claim.where(conditions).find_one_and_update(update)

    def history(title, **details)
      { "title" => title, "occurred_at" => Time.current.utc.iso8601, "actor" => @user.username }.merge(details.stringify_keys)
    end
  end
end
