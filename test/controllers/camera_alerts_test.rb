require "test_helper"
require_relative "../support/gunpai_fixtures"
require_relative "../support/object_store_stub"

class CameraAlertsTest < ActionDispatch::IntegrationTest
  include GunpaiFixtures
  include ObjectStoreStub
  include ActiveJob::TestHelper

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

  test "the confirm form is filled in from the alert and its camera" do
    alert = mapped_alert(message: "พบคนในเขตโรงสูบน้ำ", level: "critical", occurred_at: Time.iso8601("2026-12-23T22:14:05+07:00"))
    create_alert(message: nil, rule_name: "พื้นที่หวงห้าม", camera_ref: REF, occurred_at: 1.year.ago)
    create_alert(camera_ref: "unmapped", occurred_at: 2.years.ago)
    sign_in @staff
    get camera_alerts_path
    assert_select "form[action*='/confirm']", count: 2
    assert_select "form[action='#{confirm_camera_alert_path(alert)}']" do
      assert_select "input[name='incident[title]'][value='พบคนในเขตโรงสูบน้ำ']"
      assert_select "input[name='incident[occurred_at]'][value='2026-12-23T22:14:05']"
      assert_select "select[name='incident[severity]'] option[selected][value=critical]"
      assert_select "input[name='incident[location_name]'][value='กล้องหน้าโรงสูบ']"
      assert_select "input[name='incident[latitude]'][value='14.05']"
      assert_select "input[name='incident[longitude]'][value='100.05']"
    end
    assert_select "input[name='incident[title]'][value='พื้นที่หวงห้าม']"
  end

  test "an abandoned confirmation can be opened again, a running one cannot" do
    mapped_alert(status: "confirming", claimed_at: 1.minute.ago)
    sign_in @staff
    get camera_alerts_path
    assert_select "form[action*='/confirm']", count: 0
    CameraAlert.first.set(claimed_at: 3.minutes.ago)
    get camera_alerts_path
    assert_select "form[action*='/confirm']", count: 1
  end

  test "an abandoned confirmation can be dismissed, also without a mapped camera, a running one cannot" do
    alert = create_alert(camera_ref: "unmapped", status: "confirming", claimed_at: 1.minute.ago)
    sign_in @staff
    get camera_alerts_path
    assert_select ".camera-alert form", count: 0
    assert_select ".camera-alert-actions", text: "กำลังเปิดเหตุการณ์"
    post dismiss_camera_alert_path(alert), params: { reason: "duplicate" }
    assert_equal "confirming", alert.reload.status

    alert.set(claimed_at: 3.minutes.ago)
    get camera_alerts_path
    assert_select "form[action='#{dismiss_camera_alert_path(alert)}']", count: 1
    assert_select "form[action*='/confirm']", count: 0
    assert_not_includes response.body, "กำลังเปิดเหตุการณ์"
    post dismiss_camera_alert_path(alert), params: { reason: "duplicate" }
    assert_equal ["ปัดตกแจ้งเตือนแล้ว", "dismissed"], [flash[:notice], alert.reload.status]
  end

  test "only the node's organization gets the picture of a confirmed alert" do
    alert = mapped_alert(**stored_picture(data: real_jpeg))
    sign_in @staff
    confirm alert
    sign_out @staff
    incident, image = Incident.first, LibraryImage.first
    paths = [library_image_file_path(image), library_image_file_path(image, variant: "thumb"), incident_photo_path(incident, image.id)]
    listed = -> { get(library_images_path(format: :json)); response.parsed_body["images"].map { |item| item["id"] } }

    [@staff, @admin].each do |user|
      sign_in user
      assert_equal [image.id.to_s], listed.call
      paths.each { |path| get(path); assert_response :success, path }
      sign_out user
    end

    sign_in @outsider
    assert_empty listed.call
    paths.each { |path| get(path); assert_response :not_found, path }
    patch library_image_path(image), params: { library_image: { title: "เปลี่ยน" } }
    assert_equal image.title, image.reload.title
  end

  test "confirming opens an incident with the values of the form" do
    alert = mapped_alert(**stored_picture(data: real_jpeg))
    sign_in @staff
    assert_no_enqueued_jobs(only: NotificationDispatchJob) { get camera_alerts_path }
    assert_enqueued_jobs(1, only: NotificationDispatchJob) do
      confirm alert, title: "คนบุกรุก", occurred_at: "2026-12-23T22:10:00", severity: "general", latitude: "14.06", longitude: "100.06",
                     location_name: "หลังโรงสูบ", owner_user_id: @outsider.id, status: "completed"
    end
    incident = Incident.first
    assert_redirected_to general_incidents_path(incident_id: incident.id)
    assert_equal "เปิดเหตุการณ์แล้ว", flash[:notice]
    assert_equal ["คนบุกรุก", "general", 14.06, 100.06, "หลังโรงสูบ", "pending", @staff.id],
                 [incident.title, incident.severity, incident.latitude, incident.longitude, incident.location_name, incident.status, incident.owner_user_id]
    assert_equal Time.iso8601("2026-12-23T22:10:00+07:00"), incident.occurred_at
    assert_equal 1, incident.photos.size
    follow_redirect!
    assert_response :success
    assert_includes response.body, "คนบุกรุก"
  end

  test "a refused form shows the errors, keeps what was typed and leaves the alert pending" do
    alert = mapped_alert
    before = alert.reload.attributes
    sign_in @staff
    { { title: " " } => "ชื่อ", { severity: "bogus" } => "ระดับความเร่งด่วน", { occurred_at: "bogus" } => "เวลาที่เกิดเหตุ",
      { latitude: "91" } => "ละติจูด", { latitude: "x" } => "ละติจูด", { longitude: "" } => "ลองจิจูด",
      { longitude: "1e999" } => "ลองจิจูด" }.each do |values, field|
      confirm(alert, location_name: "พิมพ์ไว้", **values)
      assert_response :unprocessable_entity, values.inspect
      assert_select "dialog[data-camera-alert-reopen]", count: 1 do
        assert_select ".form-errors", text: /#{field}/
        assert_select "input[name='incident[location_name]'][value='พิมพ์ไว้']"
      end
      assert_equal [before, 0], [alert.reload.attributes, Incident.count]
    end
  end

  test "the second person is taken to the incident that was opened" do
    alert = mapped_alert
    [[@staff, "เปิดเหตุการณ์แล้ว"], [@admin, "รายการนี้เปิดเป็นเหตุการณ์แล้ว"]].each do |user, notice|
      sign_in user
      confirm alert
      assert_redirected_to general_incidents_path(incident_id: Incident.first.id)
      assert_equal notice, flash[:notice]
      sign_out user
    end
    assert_equal 1, Incident.count

    # A deleted incident cannot be shown any more.
    Incident.first.set(deleted_at: Time.current)
    sign_in @admin
    confirm alert
    assert_redirected_to camera_alerts_path
  end

  test "a confirmation that cannot go ahead says why" do
    sign_in @staff
    running = mapped_alert(status: "confirming", claimed_at: 1.minute.ago)
    confirm running
    assert_refused "มีผู้กำลังเปิดเหตุการณ์นี้ กรุณาลองใหม่"
    confirm create_alert(status: "dismissed", dismiss_reason: "duplicate")
    assert_refused "รายการนี้ถูกตรวจแล้ว"
    confirm create_alert(camera_ref: "unmapped")
    assert_refused "ยังไม่จับคู่กล้อง กรุณาจับคู่ก่อนเปิดเหตุการณ์"
    @node.set(responsible_user_id: @outsider.id)
    confirm create_alert(camera_ref: REF)
    assert_refused "โหนดนี้ยังไม่มีผู้รับผิดชอบที่ใช้งานได้ กรุณาติดต่อผู้ดูแล"
    assert_equal 0, Incident.count
  end

  test "a photo that cannot be attached is reported" do
    alert = mapped_alert(image_key: "camera_alerts/lost.jpg", thumbnail_key: "camera_alerts/lost_thumb.webp")
    sign_in @staff
    confirm alert
    assert_redirected_to general_incidents_path(incident_id: Incident.first.id)
    assert_equal "เปิดเหตุการณ์แล้ว แต่แนบภาพไม่สำเร็จ", flash[:alert]
    assert_equal "confirmed", alert.reload.status
  end

  test "a pending alert is reviewed as usual after a failed attempt" do
    alert = mapped_alert(incident_id: BSON::ObjectId.new)
    sign_in @staff
    get camera_alerts_path
    assert_equal ["พบคน"], messages
    assert_select "form[action*='/confirm']", count: 1
    get camera_alerts_path(status: "confirmed")
    assert_empty messages
    post dismiss_camera_alert_path(alert), params: { reason: "duplicate" }
    assert_equal ["ปัดตกแจ้งเตือนแล้ว", "dismissed"], [flash[:notice], alert.reload.status]
  end

  test "dismissing an alert whose incident was opened after all finishes it instead" do
    incident = Incident.create!(title: "เปิดไว้", owner_user_id: @staff.id, subdistrict_id: @subdistrict.id)
    alert = create_alert(incident_id: incident.id)
    sign_in @admin
    post dismiss_camera_alert_path(alert), params: { reason: "duplicate" }
    assert_redirected_to general_incidents_path(incident_id: incident.id)
    assert_equal "รายการนี้เปิดเป็นเหตุการณ์แล้ว", flash[:notice]
    assert_equal ["confirmed", 1], [alert.reload.status, Incident.count]
  end

  test "dismissing an abandoned confirmation whose incident exists finishes it instead" do
    incident = Incident.create!(title: "เปิดไว้", owner_user_id: @staff.id, subdistrict_id: @subdistrict.id)
    alert = create_alert(status: "confirming", claimed_at: 3.minutes.ago, incident_id: incident.id)
    sign_in @admin
    post dismiss_camera_alert_path(alert), params: { reason: "duplicate" }
    assert_redirected_to general_incidents_path(incident_id: incident.id)
    assert_equal ["confirmed", 1], [alert.reload.status, Incident.count]
  end

  test "background refreshes of an expired session are not returned to after signing in" do
    poll = lambda do
      get camera_alerts_path(status: "pending", page: 1, fragment: "list"), headers: { "Accept" => "text/html" }
      assert_response :unauthorized
      ["application/json", "text/html"].each do |accept|
        get summary_camera_alerts_path, headers: { "Accept" => accept }
        assert_response :unauthorized
      end
    end
    log_in = -> { post user_session_path, params: { user: { username: @staff.username, password: "Password123!" } } }

    poll.call
    log_in.call
    assert_redirected_to root_path
    sign_out @staff

    get camera_alerts_path(status: "confirmed")
    assert_redirected_to new_user_session_path
    poll.call
    log_in.call
    assert_redirected_to camera_alerts_path(status: "confirmed")
  end

  test "an outsider cannot confirm" do
    alert = mapped_alert
    confirm alert
    assert_redirected_to new_user_session_path
    sign_in @outsider
    confirm alert
    assert_response :not_found
    assert_equal ["pending", 0], [alert.reload.status, Incident.count]
  end

  test "the confirm form escapes text" do
    alert = mapped_alert(message: HOSTILE)
    CctvCamera.first.set(name: HOSTILE)
    sign_in @staff
    get camera_alerts_path
    assert_select "form[action*='/confirm']", count: 1
    assert_not_includes response.body, HOSTILE
    confirm alert, title: HOSTILE, severity: "bogus"
    assert_response :unprocessable_entity
    assert_not_includes response.body, HOSTILE
  end

  private

  REF = "676800000000000000000001"

  def mapped_alert(**attributes)
    CctvCamera.for_gunpai(@node.id, REF) || create_cctv_camera(name: "กล้องหน้าโรงสูบ", gunpai_node_id: @node.id, gunpai_camera_id: REF)
    create_alert(camera_ref: REF, **attributes)
  end

  def confirm(alert, **values)
    post confirm_camera_alert_path(alert), params: { incident: {
      title: "พบคน", occurred_at: "2026-12-23T22:14:05", severity: "urgent", latitude: "14.05", longitude: "100.05", location_name: "กล้อง"
    }.merge(values) }
  end

  def assert_refused(message)
    assert_redirected_to camera_alerts_path
    assert_equal message, flash[:alert]
  end

  def messages = css_select(".camera-alert-body h2").map { |heading| heading.text.strip }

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
