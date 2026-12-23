require "test_helper"
require "minitest/mock"
require "rake"
require_relative "../support/gunpai_fixtures"
require_relative "../support/object_store_stub"

class CameraAlertRetentionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  include GunpaiFixtures
  include ObjectStoreStub

  REF = "676800000000000000000001"
  PAGE_SIZE = 1000

  setup do
    create_gunpai_world
    stub_object_store
    @client = CameraAlerts::ImageStore.instance_variable_get(:@client)
    @modified_at = Hash.new(31.days.ago)
    stub_listing
  end

  teardown do
    restore_object_store
    destroy_gunpai_world
  end

  # Expired alerts

  test "deletes the pictures of unconfirmed alerts after 30 days and keeps the alerts" do
    alerts = %w[pending dismissed].map { |status| alert_with_picture(status:) }
    assert_equal 2, purge_alerts
    assert_empty @stored_objects
    alerts.each do |alert|
      status = alert.status
      alert.reload
      assert_equal [status, nil, nil, false], [alert.status, alert.image_key, alert.thumbnail_key, alert.image?]
      assert_in_delta Time.current, alert.image_purged_at, 10.seconds
    end
    assert_equal 0, purge_alerts
  end

  test "keeps pictures that are not 30 days old" do
    alert = alert_with_picture(received_at: 29.days.ago)
    assert_untouched(alert) { purge_alerts }
    assert_equal 1, purge_alerts(2.days.from_now)
  end

  test "keeps the pictures of alerts that are or are being confirmed" do
    alerts = %w[confirmed confirming].map { |status| alert_with_picture(status:, claimed_at: 31.days.ago) }
    assert_untouched(*alerts) { purge_alerts }
  end

  test "an incident id does not protect the picture of an unconfirmed alert" do
    %w[pending dismissed].each { |status| alert_with_picture(status:, incident_id: BSON::ObjectId.new) }
    assert_equal 2, purge_alerts
    assert_empty @stored_objects
  end

  test "ignores alerts without a picture" do
    alert = create_alert(received_at: 31.days.ago)
    assert_equal 0, purge_alerts
    assert_nil alert.reload.image_purged_at
  end

  test "an alert whose delete fails keeps its keys for the next run and does not stop the others" do
    failing, other = Array.new(2) { alert_with_picture }
    keys = [failing.image_key, failing.thumbnail_key]
    log = capture_log do
      refuse_delete(failing.thumbnail_key) { assert_equal [1, 1], CameraAlert.purge_expired_images!.to_a }
    end
    assert_nil other.reload.image_key
    assert_equal keys, [failing.reload.image_key, failing.thumbnail_key]
    assert_match "CameraAlerts::ImageStore::Unavailable", log
    assert_no_match(/camera_alerts\//, log)

    assert_equal 1, purge_alerts
    assert_equal [nil, nil, {}], [failing.reload.image_key, failing.thumbnail_key, @stored_objects]
  end

  # Expired alerts that someone confirms meanwhile

  test "an alert confirmed after the purge found it keeps its picture" do
    create_mapped_camera
    first, second = Array.new(2) { alert_with_picture(camera_ref: REF) }
    confirmed = nil
    # While the picture of one alert is deleted, the other one, which the purge has already loaded, is confirmed.
    during_delete(lambda { |key|
      confirmed = [first, second].find { |alert| !key.include?(alert.id.to_s) }
      assert_not confirm(confirmed).photo_failed
    }) { assert_equal 1, purge_alerts }
    confirmed.reload
    assert_equal ["confirmed", true], [confirmed.status, confirmed.image?]
    assert_empty [confirmed.image_key, confirmed.thumbnail_key] - @stored_objects.keys
    assert_equal 1, Incident.find(confirmed.incident_id).photos.size
  end

  test "a confirm that is already running keeps the picture" do
    create_mapped_camera
    alert = alert_with_picture(camera_ref: REF)
    read = CameraAlerts::ImageStore.method(:read)
    purge_then_read = ->(key) { assert_equal 0, purge_alerts; read.call(key) }
    result = CameraAlerts::ImageStore.stub(:read, purge_then_read) { confirm(alert) }
    assert_equal [false, 1], [result.photo_failed, result.incident.photos.size]
    assert_untouched(alert.reload) { purge_alerts }
  end

  test "a confirm that starts while the picture is deleted never uses it" do
    create_mapped_camera
    alert = alert_with_picture(camera_ref: REF) # Loaded before the purge, like the page of the person who confirms.
    result = nil
    during_delete(->(_key) { result = confirm(alert) }) { assert_equal 1, purge_alerts }
    assert_equal [false, []], [result.photo_failed, result.incident.photos]
    alert.reload
    assert_equal ["confirmed", nil, false], [alert.status, alert.image_key, alert.image?]
  end

  test "a picture whose delete failed is no longer used, and is deleted later even if its alert is confirmed meanwhile" do
    create_mapped_camera
    alert = alert_with_picture(camera_ref: REF)
    refuse_delete(alert.image_key) { assert_equal 0, purge_alerts }
    assert_not alert.reload.image?
    result = confirm(alert)
    assert_equal [false, []], [result.photo_failed, result.incident.photos]
    # Confirmed like the other one, but before any purge, so its incident uses the picture.
    never_marked = alert_with_picture(camera_ref: REF)
    assert_equal 1, confirm(never_marked).incident.photos.size

    assert_equal 1, purge_alerts
    alert.reload
    assert_equal ["confirmed", nil, nil], [alert.status, alert.image_key, alert.thumbnail_key]
    assert_empty @stored_objects.keys.grep(/#{alert.id}/)
    assert_untouched(never_marked) { purge_alerts }
  end

  test "a marked picture is deleted while its alert is being confirmed" do
    alert = alert_with_picture(status: "confirming", claimed_at: Time.current, image_purged_at: 1.hour.ago)
    assert_equal 1, purge_alerts
    assert_equal [{}, "confirming", nil], [@stored_objects, alert.reload.status, alert.image_key]
  end

  # Orphaned pictures

  test "deletes old pictures that belong to no alert" do
    store_pair(BSON::ObjectId.new)
    assert_equal 2, purge_orphans
    assert_empty @stored_objects
  end

  test "writes keys that the orphan search recognizes" do
    CameraAlerts::ImageStore.store!(alert_id: BSON::ObjectId.new, node_id: @node.id, data: real_jpeg)
    assert_equal [2, {}], [purge_orphans, @stored_objects]
  end

  test "keeps the pictures of every alert that exists, whatever its status" do
    CameraAlert::STATUSES.each { |status| alert_with_picture(status:) }
    assert_nothing_deleted { assert_equal 0, purge_orphans }
  end

  test "deletes the orphans of a revoked node" do
    @node.revoke!
    store_pair(BSON::ObjectId.new)
    assert_equal 2, purge_orphans
    assert_empty @stored_objects
  end

  test "keeps the orphans of a node this database does not know" do
    foreign = store_pair(BSON::ObjectId.new, node_id: BSON::ObjectId.new)
    store_pair(BSON::ObjectId.new)
    assert_equal 2, purge_orphans
    assert_equal foreign.sort, @stored_objects.keys.sort
  end

  test "deletes nothing when the database has no nodes" do
    store_pair(BSON::ObjectId.new)
    alert_with_picture
    [CameraAlert, GunpaiNode].each(&:delete_all)
    assert_nothing_deleted { assert_equal 0, purge_orphans }
  end

  test "deletes nothing when the nodes cannot be loaded" do
    store_pair(BSON::ObjectId.new)
    assert_nothing_deleted do
      GunpaiNode.stub(:pluck, ->(*) { raise Mongo::Error::SocketError, "gone" }) do
        assert_raises(Mongo::Error::SocketError) { purge_orphans }
      end
    end
  end

  test "keeps orphans that are not 30 days old" do
    store_pair(BSON::ObjectId.new).each { |key| @modified_at[key] = 29.days.ago }
    assert_nothing_deleted { assert_equal 0, purge_orphans }
  end

  test "keeps objects under the prefix whose key it does not write itself" do
    node, id = @node.id, BSON::ObjectId.new
    ["camera_alerts/", "camera_alerts/readme.txt", "camera_alerts/#{id}.jpg", "camera_alerts/#{node}/#{id}", "camera_alerts/#{node}/#{id}.png",
     "camera_alerts/#{node}/#{id}_thumb.jpg", "camera_alerts/#{node}/#{id}.jpg.bak", "camera_alerts/#{node}/#{id}.jpg\n",
     "camera_alerts/#{node}/#{id}0.jpg", "camera_alerts/#{node}/x/#{id}.jpg", "camera_alerts/#{node}/not-an-id.jpg",
     "camera_alerts/other/#{id}.jpg"].each { |key| @stored_objects[key] = "x" }
    assert_nothing_deleted { assert_equal 0, purge_orphans }
  end

  test "never touches another prefix, even if the listing returned it" do
    pair = "#{@node.id}/#{BSON::ObjectId.new}.jpg"
    ["library/#{pair}", "incidents/#{pair}", "camera_alerts_old/#{pair}", "old/camera_alerts/#{pair}", "x\ncamera_alerts/#{pair}", pair]
      .each { |key| @stored_objects[key] = "x" }
    [true, false].each do |honor_prefix|
      stub_listing(honor_prefix:)
      assert_nothing_deleted { assert_equal 0, purge_orphans }
    end
    assert_equal ["camera_alerts/"], requests(:list_objects_v2).map { |params| params[:prefix] }.uniq
  end

  test "handles several pages with one lookup per page" do
    kept = alert_with_picture
    1250.times { store_pair(BSON::ObjectId.new) }
    lookups = count_alert_lookups { assert_equal 2500, purge_orphans }
    assert_equal 3, requests(:list_objects_v2).size
    assert_operator lookups, :<=, 3
    assert_equal [kept.image_key, kept.thumbnail_key].sort, @stored_objects.keys.sort
  end

  test "deletes nothing when a lookup fails, also not what earlier pages found" do
    600.times { store_pair(BSON::ObjectId.new) }
    [1, 2].each do |failing_lookup|
      where = CameraAlert.method(:where)
      calls = 0
      failing = ->(*args) { (calls += 1) == failing_lookup ? raise(Mongo::Error::SocketError, "gone") : where.call(*args) }
      assert_nothing_deleted do
        CameraAlert.stub(:where, failing) { assert_raises(Mongo::Error::SocketError) { purge_orphans } }
      end
    end
  end

  test "deletes nothing when a page of the listing fails" do
    600.times { store_pair(BSON::ObjectId.new) }
    [1, 2].each do |failing_page|
      stub_listing(failing_page:)
      assert_nothing_deleted { assert_raises(CameraAlerts::ImageStore::Unavailable) { purge_orphans } }
    end
  end

  test "an orphan whose delete fails does not stop the others" do
    keys = store_pair(BSON::ObjectId.new) + store_pair(BSON::ObjectId.new)
    log = capture_log { refuse_delete(keys.first) { assert_equal [3, 1], CameraAlerts::ImageStore.purge_orphans!.to_a } }
    assert_equal [keys.first], @stored_objects.keys
    assert_no_match(/camera_alerts\//, log)
    assert_equal 1, purge_orphans
  end

  # A picture store that is down

  test "both steps stop after three failures in a row" do
    5.times { alert_with_picture }
    3.times { store_pair(BSON::ObjectId.new) }
    log = capture_log do
      stub_delete(->(_key) { "InternalError" }) do
        assert_equal [0, 3], CameraAlert.purge_expired_images!.to_a
        assert_equal [0, 3], CameraAlerts::ImageStore.purge_orphans!.to_a
      end
    end
    assert_equal 6, requests(:delete_object).size
    assert_no_match(/camera_alerts\//, log)
    assert_equal [5, 6], [purge_alerts, purge_orphans]
  end

  # The failing pictures come first in the order in which the database and the listing return them.
  test "pictures that always fail do not keep the later ones forever" do
    failing = Array.new(3) { alert_with_picture }.map(&:image_key)
    good = Array.new(4) { alert_with_picture }
    repeat_purge(failing) { CameraAlert.purge_expired_images! }
    assert_equal [nil], good.map { |alert| alert.reload.image_key }.uniq
    assert_equal failing.sort, @stored_objects.keys.grep(/\.jpg\z/).sort

    @stored_objects.clear
    orphans = Array.new(4) { store_pair(BSON::ObjectId.new) }.flatten.sort
    repeat_purge(orphans.first(3)) { CameraAlerts::ImageStore.purge_orphans! }
    assert_equal orphans.first(3), @stored_objects.keys.sort
  end

  test "failures that are not in a row do not stop either step" do
    6.times { alert_with_picture }
    3.times { store_pair(BSON::ObjectId.new) }
    # Two objects fail, the third is deleted, and so on.
    attempts = 0
    stub_delete(->(key) { "InternalError" if key.end_with?(".jpg") && ((attempts += 1) % 3).positive? }) do
      assert_equal [2, 4], CameraAlert.purge_expired_images!.to_a
      attempts = 0
      assert_equal [4, 2], CameraAlerts::ImageStore.purge_orphans!.to_a
    end
  end

  # The task

  test "the task runs both steps" do
    alert = alert_with_picture
    store_pair(BSON::ObjectId.new)
    output, = capture_io { purge_task.execute }
    assert_equal [{}, nil], [@stored_objects, alert.reload.image_key]
    assert_match(/1 expired.*2 orphaned/m, output)
  end

  test "the task prints how many pictures it could not delete" do
    alert = alert_with_picture
    alert_with_picture
    orphan, = store_pair(BSON::ObjectId.new)
    output = stub_delete(->(key) { "InternalError" if [alert.image_key, orphan].include?(key) }) { capture_io { purge_task.execute } }.join
    assert_match(/1 expired alert pictures, 1 failed.*1 orphaned picture files, 1 failed/m, output)
    assert_no_match(/camera_alerts\//, output)
  end

  test "a failing step does not stop the other one, and the task reports the failure" do
    alert = alert_with_picture
    orphans = store_pair(BSON::ObjectId.new)
    CameraAlerts::ImageStore.stub(:purge_orphans!, ->(*) { raise "secret-key" }) { assert_task_fails }
    assert_equal [nil, orphans.sort], [alert.reload.image_key, @stored_objects.keys.sort]

    kept = alert_with_picture
    CameraAlert.stub(:purge_expired_images!, ->(*) { raise "secret-key" }) { assert_task_fails }
    assert_equal [kept.image_key, kept.thumbnail_key].sort, @stored_objects.keys.sort
  end

  private

  def purge_alerts(...) = CameraAlert.purge_expired_images!(...).deleted
  def purge_orphans = CameraAlerts::ImageStore.purge_orphans!.deleted

  def alert_with_picture(status: "pending", received_at: 31.days.ago, **attributes)
    id = BSON::ObjectId.new
    image_key, thumbnail_key = store_pair(id)
    create_alert(_id: id, status:, received_at:, occurred_at: received_at, image_key:, thumbnail_key:, **attributes)
  end

  def store_pair(id, node_id: @node.id)
    @jpeg ||= real_jpeg
    base = "camera_alerts/#{node_id}/#{id}"
    ["#{base}.jpg", "#{base}_thumb.webp"].each { |key| @stored_objects[key] = @jpeg }
  end

  def create_mapped_camera = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)

  def confirm(alert)
    CameraAlerts::Confirm.call(alert:, user: @staff, attributes: { title: "พบคน", occurred_at: alert.occurred_at, severity: "urgent",
                                                                   latitude: "14.05", longitude: "100.05", location_name: "ประตู" })
  end

  # Lists like S3: sorted, at most 1000 objects at a time.
  def stub_listing(honor_prefix: true, failing_page: nil)
    @client.stub_responses(:list_objects_v2, lambda { |context|
      start = context.params[:continuation_token].to_i
      next "InternalError" if failing_page && start == (failing_page - 1) * PAGE_SIZE

      keys = @stored_objects.keys.sort
      keys = keys.select { |key| key.start_with?(context.params[:prefix].to_s) } if honor_prefix
      rest = start + PAGE_SIZE < keys.size
      { contents: keys[start, PAGE_SIZE].map { |key| { key:, last_modified: @modified_at[key] } }, is_truncated: rest,
        next_continuation_token: (rest ? (start + PAGE_SIZE).to_s : nil) }
    })
  end

  def requests(operation)
    @client.api_requests.select { |request| request[:operation_name] == operation }.map { |request| request[:params] }
  end

  def stub_delete(handler)
    @client.stub_responses(:delete_object, lambda { |context|
      key = context.params[:key]
      handler.call(key) || (@stored_objects.delete(key); {})
    })
    yield
  ensure
    stub_plain_delete
  end

  def stub_plain_delete
    @client.stub_responses(:delete_object, ->(context) { @stored_objects.delete(context.params[:key]); {} })
  end

  def refuse_delete(refused, &) = stub_delete(->(key) { "InternalError" if key == refused }, &)

  # A fixed seed gives the same random orders every time.
  def repeat_purge(failing)
    seed = srand(1)
    stub_delete(->(key) { "InternalError" if failing.include?(key) }) { 30.times { yield } }
  ensure
    srand(seed)
  end

  # Calls the hook once, right before the first object is deleted.
  def during_delete(hook, &)
    stub_delete(->(key) { current, hook = hook, nil; current&.call(key); nil }, &)
  end

  def assert_nothing_deleted
    before = @stored_objects.keys.sort
    deletes = requests(:delete_object).size
    yield
    assert_equal before, @stored_objects.keys.sort
    assert_equal deletes, requests(:delete_object).size
  end

  def assert_untouched(*alerts)
    stored = -> { alerts.map { |alert| CameraAlert.find(alert.id).attributes } }
    before = stored.call
    assert_nothing_deleted { assert_equal 0, yield }
    assert_equal before, stored.call
  end

  def count_alert_lookups(&)
    where = CameraAlert.method(:where)
    calls = 0
    CameraAlert.stub(:where, ->(*args) { calls += 1; where.call(*args) }, &)
    calls
  end

  def capture_log
    output = StringIO.new
    Rails.stub(:logger, Logger.new(output)) { yield }
    output.string
  end

  def purge_task
    Rails.application.load_tasks unless Rake::Task.task_defined?("camera_alerts:purge_images")
    Rake::Task["camera_alerts:purge_images"]
  end

  def assert_task_fails
    output = capture_io { assert_raises(SystemExit) { purge_task.execute } }.join
    assert_match "RuntimeError", output
    assert_no_match(/secret-key/, output)
  end
end
