require "test_helper"
require_relative "../support/gunpai_fixtures"
require_relative "../support/object_store_stub"

class CameraAlertsTest < ActionDispatch::IntegrationTest
  include GunpaiFixtures
  include ObjectStoreStub

  HOSTILE = "<script>alert(1)</script>"

  setup do
    create_gunpai_world
    stub_object_store
  end

  teardown do
    restore_object_store
    destroy_gunpai_world
  end

  test "newest first with tabs" do
    create_alert(message: "เก่า", occurred_at: 3.hours.ago)
    create_alert(message: "ใหม่", occurred_at: 1.hour.ago)
    create_alert(message: "กำลังเปิด", occurred_at: 2.hours.ago, status: "confirming")
    create_alert(message: "ยืนยันไปแล้ว", status: "confirmed", decided_by: "gunpai_admin", decided_at: Time.current)
    create_alert(message: "ปัดไปแล้ว", status: "dismissed", dismiss_reason: "duplicate", decided_by: "gunpai_admin", decided_at: Time.current)
    sign_in @staff

    [{}, { status: "pending" }, { status: "bogus" }, { status: { a: 1 }, page: [1] }].each do |query|
      get camera_alerts_path(query)
      assert_response :success
      assert_equal %w[ใหม่ กำลังเปิด เก่า], messages, query.inspect
      assert_select ".camera-alert-tabs [aria-current=page]", text: /รอตรวจ\s+3/
    end
    # Only a pending alert can be dismissed.
    assert_select "[data-camera-alert-list] form", count: 2

    get camera_alerts_path(status: "confirmed")
    assert_equal ["ยืนยันไปแล้ว"], messages
    get camera_alerts_path(status: "dismissed")
    assert_equal ["ปัดไปแล้ว"], messages
    assert_select ".camera-alert", text: /ซ้ำ.*gunpai_admin/m
    assert_select "[data-camera-alert-list] form", count: 0
  end

  test "thirty alerts per page" do
    same_time = 1.hour.ago
    31.times { |number| create_alert(message: "เหตุ #{number}", occurred_at: same_time) }
    sign_in @staff
    seen = [1, 2].map { |page| get(camera_alerts_path(page:)); messages }
    assert_equal [30, 1], seen.map(&:size)
    assert_equal 31, seen.flatten.uniq.size
    # The last alert of a page may just have been decided, so a page past the end shows the last one.
    get camera_alerts_path(page: 9)
    assert_equal seen.last, messages
  end

  test "only the node's organization sees an alert" do
    alert = create_alert(**stored_picture)
    sign_in @outsider
    get camera_alerts_path
    assert_response :success
    assert_empty messages
    get summary_camera_alerts_path
    assert_equal({ "pending_count" => 0 }, response.parsed_body)
    get image_camera_alert_path(alert)
    assert_response :not_found
    get image_camera_alert_path(alert, variant: "thumb")
    assert_response :not_found
    post dismiss_camera_alert_path(alert), params: { reason: "duplicate" }
    assert_response :not_found
    assert_equal "pending", alert.reload.status
    sign_out @outsider

    [@staff, @admin, @system_admin].each do |user|
      sign_in user
      get camera_alerts_path
      assert_equal ["พบคน"], messages
      get summary_camera_alerts_path
      assert_equal({ "pending_count" => 1 }, response.parsed_body)
      get image_camera_alert_path(alert)
      assert_response :success
      sign_out user
    end
  end

  test "the count covers everything under the review tab" do
    %w[pending confirming confirmed dismissed].each { |status| create_alert(status:) }
    sign_in @staff
    get summary_camera_alerts_path
    assert_equal({ "pending_count" => 2 }, response.parsed_body)
    get cctv_cameras_path
    assert_select "[data-camera-alert-nav] .nav-alert-count", text: "2"
    assert_select "[data-camera-alert-nav][data-summary-url='#{summary_camera_alerts_path}']"
    assert_select "script[src*=camera_alerts]"
  end

  test "images are private" do
    alert = create_alert(**stored_picture)
    get image_camera_alert_path(alert)
    assert_redirected_to new_user_session_path

    sign_in @staff
    { nil => ["image/jpeg", "original"], "thumb" => ["image/webp", "small"] }.each do |variant, (type, body)|
      get image_camera_alert_path(alert, variant:)
      assert_response :success
      assert_equal [type, body], [response.media_type, response.body]
      assert_includes response.headers["Cache-Control"], "private"
      assert_not_includes response.headers["Content-Disposition"], @node.id.to_s
    end

    # Browsers may keep the picture but must ask again, so access is checked every time.
    assert_match(/max-age=0|no-cache/, response.headers["Cache-Control"])
    etag = response.headers["ETag"]
    get image_camera_alert_path(alert, variant: "thumb"), headers: { "If-None-Match" => etag }
    assert_response :not_modified
    sign_out @staff
    sign_in @outsider
    get image_camera_alert_path(alert, variant: "thumb"), headers: { "If-None-Match" => etag }
    assert_response :not_found
  end

  test "the list never exposes where pictures are stored" do
    alert = create_alert(**stored_picture)
    sign_in @staff
    get camera_alerts_path
    assert_select "img[src='#{image_camera_alert_path(alert, variant: "thumb")}']"
    assert_not_includes response.body, alert.image_key
    assert_not_includes response.body, alert.thumbnail_key
    assert_not_includes response.body, "minio"
  end

  test "a purged or missing image is not found" do
    without = create_alert
    purged = create_alert(**stored_picture, image_purged_at: Time.current)
    sign_in @staff
    get camera_alerts_path
    assert_select ".camera-alert-picture", text: "ไม่มีภาพ", count: 2
    assert_select ".camera-alert img", count: 0
    lost = create_alert(image_key: "camera_alerts/lost.jpg", thumbnail_key: "camera_alerts/lost_thumb.webp")
    [without, purged, lost].each do |alert|
      get image_camera_alert_path(alert)
      assert_response :not_found
      assert_nil response.headers["ETag"]
    end
    get image_camera_alert_path("unknown")
    assert_response :not_found
  end

  test "dismiss needs a known reason" do
    alert = create_alert
    sign_in @staff
    [{}, { reason: "" }, { reason: "bogus" }, { reason: { a: 1 } }].each do |params|
      post dismiss_camera_alert_path(alert), params: params
      assert_response :unprocessable_entity
      assert_select ".cctv-flash.alert"
      assert_equal "pending", alert.reload.status
    end

    post dismiss_camera_alert_path(alert), params: { reason: "false_detection" }
    assert_redirected_to camera_alerts_path
    alert.reload
    assert_equal ["dismissed", "false_detection", @staff.username, @staff.id],
                 [alert.status, alert.dismiss_reason, alert.decided_by, alert.decided_by_user_id]
    assert_in_delta Time.current, alert.decided_at, 10.seconds
    assert_equal ["ปัดตก: ตรวจผิด", @staff.username], alert.histories.last.values_at("title", "actor")
  end

  test "dismissing a decided alert changes nothing" do
    sign_in @staff
    %w[confirming confirmed dismissed].each do |status|
      alert = create_alert(status:, dismiss_reason: ("duplicate" if status == "dismissed"), decided_by: "someone")
      before = alert.reload.attributes
      post dismiss_camera_alert_path(alert), params: { reason: "not_incident" }
      assert_redirected_to camera_alerts_path
      assert_equal "รายการนี้ถูกตรวจแล้ว", flash[:alert]
      assert_equal before, alert.reload.attributes
    end
  end

  # Both people loaded the alert while it was pending.
  test "only the first of two dismissals counts" do
    alert = create_alert
    first, second = 2.times.map { CameraAlert.find(alert.id) }
    assert first.dismiss!(user: @staff, reason: "duplicate")
    assert_not second.dismiss!(user: @admin, reason: "not_incident")
    assert_equal ["duplicate", @staff.username, 1], alert.reload.then { |a| [a.dismiss_reason, a.decided_by, a.histories.size] }
    assert_raises(ArgumentError) { create_alert.dismiss!(user: @staff, reason: "bogus") }
  end

  test "late label" do
    now = Time.current
    create_alert(message: "ตรงเวลา", occurred_at: now - 5.minutes, received_at: now)
    sign_in @staff
    get camera_alerts_path
    assert_not_includes response.body, "ส่งช้า"
    create_alert(message: "นาฬิกาเร็ว", occurred_at: now + 1.hour, received_at: now)
    create_alert(message: "ช้า", occurred_at: now - 12.minutes, received_at: now)
    get camera_alerts_path
    assert_select ".camera-alert-late", count: 1, text: "ส่งช้า 12 นาที"
  end

  test "text is escaped" do
    @node.set(name: HOSTILE, reported_cameras: [reported_camera(title: HOSTILE)])
    create_alert(message: HOSTILE, rule_name: HOSTILE, camera_name: HOSTILE, camera_ref: nil)
    create_alert(message: nil, rule_name: HOSTILE, camera_ref: REF, **stored_picture)
    sign_in @admin
    [camera_alerts_path, camera_alerts_path(fragment: "list")].each do |path|
      get path
      assert_includes response.body, "&lt;script&gt;alert(1)&lt;/script&gt;"
      assert_not_includes response.body, HOSTILE
    end
  end

  test "the refresh returns only the list" do
    create_alert
    sign_in @staff
    get camera_alerts_path(status: "pending")
    url = css_select("[data-camera-alert-list]").first["data-url"]
    get url
    assert_response :success
    assert_equal ["พบคน"], messages
    assert_select "aside", count: 0
    assert_not_includes response.body, "<html"
  end

  test "alerts of a revoked node remain reviewable" do
    alert = create_alert
    @node.revoke!
    sign_in @staff
    get camera_alerts_path
    assert_equal ["พบคน"], messages
    post dismiss_camera_alert_path(alert), params: { reason: "not_incident" }
    assert_equal "dismissed", alert.reload.status
  end

  test "an unmapped camera is marked and managers can go and map it" do
    create_alert(camera_ref: REF)
    [[@staff, 0], [@admin, 1], [@system_admin, 1]].each do |user, links|
      sign_in user
      get camera_alerts_path
      assert_select ".camera-alert", text: /ยังไม่จับคู่กล้อง/
      assert_select ".camera-alert a[href='#{gunpai_node_path(@node)}']", count: links
      sign_out user
    end

    create_cctv_camera(name: "กล้องหน้าโรงสูบ", gunpai_node_id: @node.id, gunpai_camera_id: REF)
    sign_in @admin
    get camera_alerts_path
    assert_select ".camera-alert", text: /กล้องหน้าโรงสูบ/
    assert_not_includes response.body, "ยังไม่จับคู่กล้อง"
  end

  test "an alert whose node is gone is still listed" do
    create_alert(camera_ref: REF)
    GunpaiNode.delete_all
    sign_in @admin
    get camera_alerts_path
    assert_equal ["พบคน"], messages
  end

  test "the number of queries does not grow with the number of alerts" do
    create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    create_alert(camera_ref: REF)
    sign_in @admin
    get camera_alerts_path # Loads what the application reads only once.
    one = count_queries { get camera_alerts_path }
    other = GunpaiNode.create!(name: "โหนดสอง", subdistrict_id: @subdistrict.id, responsible_user_id: @staff.id)
    10.times { |number| create_alert(node: other, camera_ref: "unmapped#{number}") }
    10.times { create_alert(camera_ref: REF) }
    many = count_queries { get camera_alerts_path }
    assert_equal 21, messages.size
    assert_operator one, :>, 0
    assert_equal one, many
  end

  private

  REF = "676800000000000000000001"

  def messages = css_select(".camera-alert h2").map { |heading| heading.text.strip }

  def create_alert(node: @node, **attributes)
    CameraAlert.create!({ node_id: node.id, organization_key: node.organization_key, event_id: SecureRandom.hex(8), camera_name: "cam1",
                          message: "พบคน", level: "warning", occurred_at: 1.minute.ago, received_at: Time.current }.merge(attributes))
  end

  def stored_picture
    base = "camera_alerts/#{@node.id}/#{SecureRandom.hex(4)}"
    @stored_objects.merge!("#{base}.jpg" => "original", "#{base}_thumb.webp" => "small")
    { image_key: "#{base}.jpg", thumbnail_key: "#{base}_thumb.webp" }
  end

  # Counts both databases: MongoDB commands and SQL statements.
  def count_queries
    counter = QueryCounter.new
    client = Mongoid.default_client
    client.subscribe(Mongo::Monitoring::COMMAND, counter)
    ActiveSupport::Notifications.subscribed(->(*, payload) { counter.add unless payload[:name] == "SCHEMA" }, "sql.active_record") { yield }
    counter.total
  ensure
    client.unsubscribe(Mongo::Monitoring::COMMAND, counter)
  end

  class QueryCounter
    attr_reader :total

    def initialize = @total = 0
    def add = @total += 1
    def started(_event) = add
    def succeeded(_event) = nil
    def failed(_event) = nil
  end
end
