require "test_helper"
require "minitest/mock"
require_relative "../support/gunpai_fixtures"
require_relative "../support/object_store_stub"

class CameraAlertsConfirmTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include GunpaiFixtures
  include ObjectStoreStub

  REF = "676800000000000000000001"

  # Not a StandardError, so nothing on the way handles it: the process is simply gone.
  class ProcessDied < Exception; end

  setup do
    create_gunpai_world
    Incident.create_indexes
    stub_object_store
    @camera = create_cctv_camera(name: "กล้องหน้าโรงสูบ", gunpai_node_id: @node.id, gunpai_camera_id: REF)
    @alert = create_alert(camera_ref: REF, **stored_picture(data: real_jpeg))
  end

  teardown do
    stop_intercepting
    restore_object_store
    destroy_gunpai_world
  end

  test "opens one incident owned by the node's responsible user" do
    result = confirm(user: @system_admin)
    incident = result.incident
    assert_not result.already_confirmed
    assert_not result.photo_failed
    assert_equal @staff.id, incident.owner_user_id
    assert_equal [@system_admin.id, @subdistrict.id], [incident.user_id, incident.subdistrict_id]
    assert_equal %w[general pending urgent], [incident.category, incident.status, incident.severity]
    assert_equal "กล้อง AI (Gunpai)", incident.report_source_name
    assert incident.backdated
    assert_equal @alert.occurred_at.to_i, incident.occurred_at.to_i
    assert_equal @system_admin.username, incident.histories.last["actor"]
    assert Incident.visible_to(@staff).where(id: incident.id).exists?
    assert_equal 1, incident.photos.size
    assert_equal [@staff.organization_key], Notifications::Dispatcher.organization_keys_for(incident)

    assert_equal 1, Incident.find(incident.id).photos.size
    image = LibraryImage.first
    assert_equal ["incident", @staff.id, nil, @system_admin.username],
                 [image.source, image.owner_user_id, image.subdistrict_id, image.uploaded_by]
    @alert.reload
    assert_equal ["confirmed", incident.id, @system_admin.username, @system_admin.id],
                 [@alert.status, @alert.incident_id, @alert.decided_by, @alert.decided_by_user_id]
    assert_in_delta Time.current, @alert.decided_at, 10.seconds
    assert_equal [@system_admin.username], @alert.histories.map { |entry| entry["actor"] }
  end

  test "the access area comes from the responsible user" do
    @staff.create_access_area!(name: "พื้นที่", source: "subdistricts", boundary: @subdistrict.boundary,
                               organization_type: "subdistrict_administrative_organization", subdistrict_ids: [@subdistrict.id])
    assert_equal @staff.access_area.id, confirm(user: @system_admin).incident.access_area_id
  end

  test "only the values of the form can be set" do
    incident = confirm(user: @staff, owner_user_id: @outsider.id, status: "completed", category: "disaster").incident
    assert_equal [@staff.id, "pending", "general"], [incident.owner_user_id, incident.status, incident.category]
  end

  test "suggests the values of the form" do
    { "info" => "general", "warning" => "urgent", "critical" => "critical" }.each do |level, severity|
      @alert.level = level
      assert_equal severity, CameraAlerts::Confirm.suggestion(@alert).severity
    end
    suggestion = CameraAlerts::Confirm.suggestion(@alert)
    assert_equal ["พบคน", @alert.occurred_at, "กล้องหน้าโรงสูบ", 14.05, 100.05],
                 [suggestion.title, suggestion.occurred_at, suggestion.location_name, suggestion.latitude, suggestion.longitude]
    assert_equal 0, Incident.count
  end

  test "two people confirming at once get the same incident" do
    outcomes = [@staff, @admin].map { |user| Thread.new { confirm(user:) rescue $! } }.map(&:value)
    assert_equal 1, Incident.where(owner_user_id: @staff.id).count
    assert(outcomes.all? { |o| o.is_a?(CameraAlerts::Confirm::InProgress) || o.incident.id == Incident.last.id })
    assert(outcomes.any?(CameraAlerts::Confirm::Result))
    assert_enqueued_jobs 1, only: NotificationDispatchJob
  end

  test "confirming again returns the same incident, whatever became of the camera and the responsible user" do
    incident = confirm(user: @staff).incident
    @camera.destroy
    @node.set(responsible_user_id: 0)
    result = confirm(user: @admin, alert: CameraAlert.find(@alert.id))
    assert_equal [incident.id, true, @staff.username], [result.incident.id, result.already_confirmed, @alert.reload.decided_by]
  end

  test "someone who loaded the alert before it was confirmed gets the same incident" do
    stale = CameraAlert.find(@alert.id)
    incident = confirm(user: @staff).incident
    result = confirm(user: @admin, alert: stale)
    assert_equal [incident.id, true, 1], [result.incident.id, result.already_confirmed, Incident.count]
  end

  test "a claim abandoned after the incident was created is finished, not repeated" do
    incident = confirm(user: @staff).incident
    abandon_claim
    LibraryImage.delete_all # The photo stays on the incident when someone cleans up the library.
    assert_equal incident.id, confirm(user: @admin).incident.id
    assert_equal 1, Incident.where(owner_user_id: @staff.id).count
    assert_equal "confirmed", @alert.reload.status
    assert_equal 1, Incident.first.photos.size
    assert_enqueued_jobs 1, only: NotificationDispatchJob
  end

  test "a process that died right after creating the incident leaves the rest to the next confirm" do
    on_insert { |insert| insert.call; raise ProcessDied }
    assert_raises(ProcessDied) { confirm(user: @staff) }
    assert_equal ["confirming", 1], [@alert.reload.status, Incident.count]
    assert_no_enqueued_jobs only: NotificationDispatchJob
    assert_raises(CameraAlerts::Confirm::InProgress) { confirm(user: @admin) }

    abandon_claim
    # The incident exists, so nothing it was created from is needed any more, and neither is a valid form.
    @node.set(responsible_user_id: 0)
    @camera.destroy
    result = confirm(user: @admin, title: "")
    assert_equal [Incident.first.id, true], [result.incident.id, result.already_confirmed]
    assert_equal ["confirmed", @admin.username], [@alert.reload.status, @alert.decided_by]
    assert_equal [1, 1], [Incident.count, Incident.first.photos.size]
    assert_enqueued_jobs 1, only: NotificationDispatchJob
  end

  test "a process that died before creating the incident leaves a claim that creates it once" do
    on_insert { raise ProcessDied }
    assert_raises(ProcessDied) { confirm(user: @staff) }
    claimed_id = @alert.reload.incident_id
    abandon_claim
    stop_intercepting
    assert_equal claimed_id, confirm(user: @admin).incident.id
    assert_equal ["confirmed", 1], [@alert.reload.status, Incident.count]
    assert_enqueued_jobs 1, only: NotificationDispatchJob
  end

  test "a failed save returns the alert to pending" do
    error = assert_raises(Mongoid::Errors::Validations) { confirm(user: @staff, title: "") }
    assert error.document.errors[:title].any?
    assert_pending
  end

  test "an insert that failed returns the alert to pending, and the next confirm uses the same id" do
    attempted_id = fail_insert
    assert_pending incident_id: attempted_id
    result = confirm(user: @admin)
    assert_equal [attempted_id, false, 1], [result.incident.id, result.already_confirmed, Incident.count]
    assert_equal "confirmed", @alert.reload.status
  end

  test "an insert that lands after the alert went back to pending is finished by the next confirm" do
    late_insert = nil
    fail_insert { |insert| late_insert = insert }
    assert_pending incident_id: @alert.reload.incident_id
    late_insert.call
    result = confirm(user: @admin)
    assert_equal [@alert.incident_id, true, 1], [result.incident.id, result.already_confirmed, Incident.count]
    assert_equal ["confirmed", 1], [@alert.reload.status, Incident.first.photos.size]
    assert_enqueued_jobs 1, only: NotificationDispatchJob
  end

  test "an insert that lands during the next confirm still leaves one incident" do
    late_insert = nil
    fail_insert { |insert| late_insert = insert }
    on_insert { |insert| late_insert.call; insert.call }
    confirm(user: @admin)
    assert_equal ["confirmed", 1], [@alert.reload.status, Incident.count]
    assert_enqueued_jobs 1, only: NotificationDispatchJob
  end

  test "a pending alert whose incident exists cannot be dismissed" do
    late_insert = nil
    fail_insert { |insert| late_insert = insert }
    loaded_before = CameraAlert.find(@alert.id)
    late_insert.call
    assert_not loaded_before.dismiss!(user: @admin, reason: "duplicate")
    assert_equal "pending", @alert.reload.status
    Incident.first.set(deleted_at: Time.current)
    assert @alert.dismiss!(user: @admin, reason: "duplicate")
  end

  test "an alert whose insert failed can be dismissed" do
    before_the_attempt = CameraAlert.find(@alert.id)
    fail_insert
    # Loaded without the incident id, so it could not check whether that incident exists.
    assert_not before_the_attempt.dismiss!(user: @admin, reason: "duplicate")
    assert @alert.reload.dismiss!(user: @admin, reason: "duplicate")
  end

  test "a claimant whose alert was dismissed meanwhile withdraws its incident" do
    on_insert do |insert|
      CameraAlert.find(@alert.id).set(status: "pending") # Someone took over the claim and failed.
      assert CameraAlert.find(@alert.id).dismiss!(user: @admin, reason: "duplicate")
      insert.call
    end
    assert_raises(CameraAlerts::Confirm::NotPending) { confirm(user: @staff) }
    assert_equal ["dismissed", 0], [@alert.reload.status, Incident.visible_to(@staff).count]
    assert_no_enqueued_jobs only: NotificationDispatchJob
  end

  test "an insert whose reply was lost counts as created" do
    on_insert { |insert| insert.call; raise Mongo::Error::SocketError, "lost" }
    result = confirm(user: @staff)
    assert_equal [Incident.first.id, false, 1], [result.incident.id, result.already_confirmed, Incident.count]
    assert_equal ["confirmed", 1], [@alert.reload.status, result.incident.photos.size]
    assert_enqueued_jobs 1, only: NotificationDispatchJob
  end

  test "a claim is kept while it is unknown whether the incident exists" do
    database_down = false
    on_insert { |insert| insert.call; database_down = true; raise Mongo::Error::SocketError, "lost" }
    where = Incident.method(:where)
    Incident.stub(:where, ->(*args) { database_down ? raise(Mongo::Error::NoServerAvailable.allocate) : where.call(*args) }) do
      assert_raises(Mongo::Error::SocketError) { confirm(user: @staff) }
    end
    assert_equal ["confirming", Incident.first.id], [@alert.reload.status, @alert.incident_id]
    stop_intercepting
    abandon_claim
    assert_equal @alert.incident_id, confirm(user: @admin).incident.id
    assert_equal ["confirmed", 1], [@alert.reload.status, Incident.count]
    assert_enqueued_jobs 1, only: NotificationDispatchJob
  end

  # Dismissing a claim that a dead or very slow process left behind

  test "an abandoned claim without an incident can be dismissed, also when its camera is unmapped" do
    on_insert { raise ProcessDied }
    assert_raises(ProcessDied) { confirm(user: @staff) }
    abandon_claim
    @camera.destroy
    assert @alert.reload.dismiss!(user: @admin, reason: "duplicate")
    assert_equal ["dismissed", "duplicate", @admin.username, 0],
                 [@alert.reload.status, @alert.dismiss_reason, @alert.decided_by, Incident.count]
    stop_intercepting
    assert_raises(CameraAlerts::Confirm::NotPending) { confirm(user: @staff) }
  end

  test "a claim that is still fresh cannot be dismissed" do
    @alert.set(status: "confirming", claimed_at: CameraAlert::CLAIM_TIMEOUT.ago + 5.seconds)
    before = @alert.reload.attributes
    assert_not @alert.dismiss!(user: @admin, reason: "duplicate")
    assert_equal before, @alert.reload.attributes
  end

  test "a dismissal loses against a confirm that took over the abandoned claim" do
    @alert.set(incident_id: BSON::ObjectId.new) # Kept by the new claim, so only the time of the claim differs.
    abandon_claim
    stale = CameraAlert.find(@alert.id)
    on_insert do |insert|
      assert_not stale.dismiss!(user: @admin, reason: "duplicate")
      insert.call
    end
    assert_not confirm(user: @staff).already_confirmed
    assert_not stale.dismiss!(user: @admin, reason: "duplicate")
    assert_equal ["confirmed", @staff.username, nil, 1],
                 [@alert.reload.status, @alert.decided_by, @alert.dismiss_reason, Incident.count]
  end

  test "an abandoned claim whose incident exists cannot be dismissed" do
    on_insert { |insert| insert.call; raise ProcessDied }
    assert_raises(ProcessDied) { confirm(user: @staff) }
    abandon_claim
    assert_not @alert.reload.dismiss!(user: @admin, reason: "duplicate")
    assert_equal "confirming", @alert.reload.status
  end

  # The process was only slow. Its incident disappears again and nobody hears of it.
  { "inserts its incident afterwards" => ->(dismiss, insert) { dismiss.call; insert.call },
    "fails afterwards" => ->(dismiss, _insert) { dismiss.call; raise Mongo::Error::SocketError, "gone" },
    "loses the reply of its insert" => ->(dismiss, insert) { dismiss.call; insert.call; raise Mongo::Error::SocketError, "lost" } }
    .each do |ending, sequence|
    test "an alert stays dismissed when the slow confirm #{ending}" do
      dismiss = lambda do
        abandon_claim
        assert CameraAlert.find(@alert.id).dismiss!(user: @admin, reason: "duplicate")
      end
      on_insert { |insert| sequence.call(dismiss, insert) }
      assert_raises(CameraAlerts::Confirm::NotPending, Mongo::Error::SocketError) { confirm(user: @staff) }
      @alert.reload
      assert_equal ["dismissed", @admin.username, 1], [@alert.status, @alert.decided_by, @alert.histories.size]
      assert_equal 0, Incident.visible_to(@staff).count
      assert_no_enqueued_jobs only: NotificationDispatchJob
    end
  end

  test "a dismissal fails when the slow confirm announces its incident at the same moment" do
    @alert.set(status: "confirming", claimed_at: 3.minutes.ago, incident_id: BSON::ObjectId.new)
    stale = CameraAlert.find(@alert.id)
    @alert.set(incident_notified_at: Time.current)
    assert_not stale.dismiss!(user: @admin, reason: "duplicate")
    assert_equal "confirming", @alert.reload.status
  end

  # The first claimant is so slow that a second one takes over, at different points of the insert.
  { "before inserting" => ->(overtake, insert) { overtake.call; insert.call },
    "after inserting" => ->(overtake, insert) { insert.call; overtake.call },
    "and then fails" => ->(overtake, _insert) { overtake.call; raise Mongo::Error::SocketError, "gone" } }.each do |moment, sequence|
    test "a claimant overtaken #{moment} changes nothing" do
      overtaken = false
      on_insert do |insert|
        next insert.call if overtaken

        overtaken = true
        overtake = -> { abandon_claim; confirm(user: @admin) }
        sequence.call(overtake, insert)
      end
      result = confirm(user: @staff)
      assert_equal [Incident.first.id, true, 1], [result.incident.id, result.already_confirmed, Incident.count]
      @alert.reload
      assert_equal ["confirmed", @admin.username, 1], [@alert.status, @alert.decided_by, @alert.histories.size]
      assert_equal 1, Incident.first.photos.size
      assert_enqueued_jobs 1, only: NotificationDispatchJob
    end
  end

  test "a failing claimant cannot release someone else's claim" do
    on_insert do
      @alert.set(claimed_at: 1.second.from_now, claimed_by: "someone")
      raise Mongo::Error::SocketError, "gone"
    end
    assert_raises(Mongo::Error::SocketError) { confirm(user: @staff) }
    @alert.reload
    assert_equal ["confirming", "someone"], [@alert.status, @alert.claimed_by]
    assert @alert.incident_id
  end

  test "photo failure keeps the incident" do
    result = ImageLibrary.stub(:import_data!, ->(**) { raise "storage down" }) { confirm(user: @staff) }
    assert result.photo_failed
    assert_equal ["confirmed", 1], [@alert.reload.status, Incident.count]
    assert_empty Incident.first.photos
  end

  test "a photo staff added while the camera photo was imported stays" do
    result = during_import(-> { add_staff_photo }) { confirm(user: @staff) }
    assert_not result.photo_failed
    image = LibraryImage.first
    assert_equal ["staff", image.id.to_s], photo_ids
    assert_equal photo_ids, result.incident.photos.map { |photo| photo["id"] }
    assert_equal LibraryImage.find(image.id).attachment, Incident.first.photos.last
  end

  test "a claimant overtaken while importing the photo adds nothing" do
    takeover = -> { abandon_claim; confirm(user: @admin); add_staff_photo }
    result = during_import(takeover) { confirm(user: @staff) }
    assert_equal [true, false], [result.already_confirmed, result.photo_failed]
    assert_camera_photo_added_once_by @admin
  end

  test "the photo is added once when a claimant is overtaken right before adding it" do
    takeover = lambda do |image|
      image.set(checksum: "both imported at the same time") # So the second claimant gets a copy of its own.
      abandon_claim
      confirm(user: @admin)
      add_staff_photo
    end
    before_append(takeover) { confirm(user: @staff) }
    assert_camera_photo_added_once_by @admin
  end

  test "a photo that could not be added keeps the incident" do
    result = before_append(->(_image) { raise "database down" }) { confirm(user: @staff) }
    assert result.photo_failed
    assert_equal ["confirmed", 1, []], [@alert.reload.status, Incident.count, photo_ids]
  end

  # The inbox gives a saved still this name, so people upload such files too.
  test "confirming never deletes a library picture" do
    uploads = { "another subdistrict" => [real_jpeg, @other_subdistrict], "an edited copy" => [real_jpeg(width: 32), @subdistrict],
                "the same file" => [real_jpeg, @subdistrict] }
    [false, true].each do |attach_fails|
      uploads.each do |name, (data, subdistrict)|
        LibraryImage.delete_all
        alert = create_alert(camera_ref: REF, **stored_picture(data: real_jpeg))
        uploaded = ImageLibrary.import_data!(data:, filename: "camera-alert-#{alert.id}.jpg", source: "library", uploaded_by: @staff.username,
                                             owner_user_id: @staff.id, subdistrict_id: subdistrict.id)
        result = before_append((->(_image) { raise "database down" } if attach_fails)) { confirm(user: @staff, alert:) }
        assert_equal attach_fails, result.photo_failed
        assert LibraryImage.where(_id: uploaded.id).exists?, "#{name}, attach fails: #{attach_fails}"
        assert_empty [uploaded.image["key"], uploaded.thumbnail["key"]] - @stored_objects.keys
      end
    end
  end

  test "an alert without a picture is confirmed without a photo" do
    [create_alert(camera_ref: REF), create_alert(camera_ref: REF, **stored_picture, image_purged_at: Time.current)].each do |alert|
      result = confirm(user: @staff, alert:)
      assert_equal [false, []], [result.photo_failed, result.incident.photos]
    end
  end

  test "unmapped alert is refused and stays pending" do
    @camera.destroy
    assert_raises(CameraAlerts::Confirm::Unmapped) { confirm(user: @staff) }
    assert_pending
  end

  { "deleted" => ->(user) { user.destroy! }, "moved to another organization" => ->(user) { user.update!(organization_key: "elsewhere") },
    "made a system admin" => ->(user) { user.update!(role: :system_admin) } }.each do |change, apply|
    test "missing responsible user is refused and stays pending when #{change}" do
      apply.call(@staff)
      assert_raises(CameraAlerts::Confirm::NoResponsibleUser) { confirm(user: @admin) }
      assert_pending
    end
  end

  test "an alert whose node is gone is refused" do
    @node.delete
    assert_raises(CameraAlerts::Confirm::NoResponsibleUser) { confirm(user: @admin) }
    assert_pending
  end

  test "a dismissed alert cannot be confirmed" do
    stale = CameraAlert.find(@alert.id)
    @alert.dismiss!(user: @staff, reason: "duplicate")
    [stale, CameraAlert.find(@alert.id)].each { |alert| assert_raises(CameraAlerts::Confirm::NotPending) { confirm(user: @admin, alert:) } }
    assert_equal ["dismissed", 0], [@alert.reload.status, Incident.count]
  end

  test "no incident notification is queued before confirming, exactly one after" do
    assert_no_enqueued_jobs only: NotificationDispatchJob
    incident = confirm(user: @staff).incident
    confirm(user: @admin, alert: CameraAlert.find(@alert.id))
    assert_enqueued_jobs 1, only: NotificationDispatchJob
    assert_enqueued_with job: NotificationDispatchJob, args: [incident.id.to_s, "incident.created"]
  end

  private

  def confirm(user:, alert: @alert, **values)
    CameraAlerts::Confirm.call(alert:, user:, attributes: { title: "พบคน", occurred_at: @alert.occurred_at, severity: "urgent", latitude: "14.05",
                                              longitude: "100.05", location_name: "ประตูโรงสูบน้ำ" }.merge(values))
  end

  def abandon_claim = CameraAlert.find(@alert.id).set(status: "confirming", claimed_at: 3.minutes.ago)

  # A confirm whose insert fails. Returns the id the incident would have had.
  def fail_insert
    on_insert do |insert|
      yield insert if block_given?
      raise Mongo::Error::SocketError, "gone"
    end
    assert_raises(Mongo::Error::SocketError) { confirm(user: @staff) }
    stop_intercepting
    CameraAlert.find(@alert.id).incident_id
  end

  def assert_pending(incident_id: nil)
    @alert.reload
    assert_equal ["pending", incident_id, nil, nil, 0], [@alert.status, @alert.incident_id, @alert.claimed_at, @alert.claimed_by, Incident.count]
    assert_no_enqueued_jobs only: NotificationDispatchJob
  end

  def add_staff_photo = Incident.first.push(photos: { "id" => "staff", "library_image_id" => "staff" })
  def photo_ids = Incident.first.photos.map { |photo| photo["id"] }

  def assert_camera_photo_added_once_by(user)
    camera_photo_id, *others = photo_ids
    assert_equal ["staff"], others
    assert_equal user.username, LibraryImage.find(camera_photo_id).uploaded_by
  end

  # Calls the hook once, after the import has found no copy in the library and before it stores one.
  def during_import(hook, &)
    convert = ImageLibrary.method(:convert)
    ImageLibrary.stub(:convert, ->(data) { current, hook = hook, nil; current&.call; convert.call(data) }, &)
  end

  # Calls the hook once with the imported picture, after the last check of the claim.
  def before_append(hook, &)
    import = ImageLibrary.method(:import_data!)
    intercepted = lambda do |**arguments|
      import.call(**arguments).tap do |image|
        current, hook = hook, nil
        image.define_singleton_method(:attachment) { current.call(self); super() } if current
      end
    end
    ImageLibrary.stub(:import_data!, intercepted, &)
  end

  # Runs the block in place of the database insert of an incident and hands it the real insert.
  def on_insert(&block)
    Incident.define_method(:insert_as_root) { block.call(-> { super() }) }
    Incident.send(:private, :insert_as_root)
  end

  def stop_intercepting
    Incident.remove_method(:insert_as_root) if Incident.private_method_defined?(:insert_as_root, false)
  end
end
