require "test_helper"
require "minitest/mock"
require_relative "../support/gunpai_fixtures"
require_relative "../support/object_store_stub"

class CameraAlertsDutyTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper
  include GunpaiFixtures
  include ObjectStoreStub

  TAG = "camera_alert.created"
  REF = "676800000000000000000001"
  NIGHT = Time.iso8601("2026-12-23T22:14:05+07:00")

  setup do
    create_gunpai_world
    stub_object_store
    clear_notifications
    NotificationSetting.current.update!(public_base_url: "https://tambon.test")
    @duty = create_channel("กลุ่มเวร", tags: [TAG])
    @sent = []
    @failing = []
    travel_to NIGHT
  end

  teardown do
    travel_back
    clear_notifications
    restore_object_store
    destroy_gunpai_world
  end

  test "sends to subscribed channels only" do
    general = create_channel("กลุ่มทั่วไป")
    create_channel("กลุ่มที่ปิดไว้", tags: [TAG], enabled: false)
    assert_not general.subscribed?(TAG)
    assert notify
    deliver_queued
    assert_equal ["กลุ่มเวร"], @sent.map(&:first)
    delivery = NotificationDelivery.where(tag: TAG).first
    assert_equal [1, @duty.id, true], [NotificationDelivery.where(tag: TAG).count, delivery.channel_id, delivery.sent?]
  end

  test "never uses channels outside the node's organization" do
    @duty.destroy
    create_channel("องค์กรอื่น", tags: [TAG], organization_key: @outsider.organization_key)
    create_channel("ส่วนกลาง", tags: [TAG], organization_key: "global")
    alert = duty_alert
    assert_no_enqueued_jobs { assert_not notify(alert) }
    assert_nil alert.reload.duty_notified_at

    create_channel("กลุ่มเวรใหม่", tags: [TAG])
    assert notify
    deliver_queued
    assert_equal ["กลุ่มเวรใหม่"], @sent.map(&:first)
  end

  test "text says unconfirmed and links to the inbox even when the organization has a custom template" do
    # Written past the validation, which refuses the tag.
    NotificationTemplate.new(organization_key: @node.organization_key, name: "เอง", tag: TAG, body: "{{title}}", active: true)
                        .save!(validate: false)
    create_cctv_camera(name: "กล้องหน้าโรงสูบ", gunpai_node_id: @node.id, gunpai_camera_id: REF)
    assert notify(duty_alert(image_key: "camera_alerts/secret.jpg", thumbnail_key: "camera_alerts/secret_thumb.webp"))
    deliver_queued
    assert_equal <<~TEXT.strip, @sent.first.second
      ยังไม่ยืนยัน: พบคน
      กล้อง: กล้องหน้าโรงสูบ
      เวลา: 23 ธ.ค. 2569 22:14 น.
      ตรวจสอบที่: https://tambon.test/camera_alerts
    TEXT
    assert_no_match(/secret|image/, @sent.first.third.to_s)
  end

  test "outside text stays on its own short line" do
    assert notify(duty_alert(message: "พบคน\r\nกล้อง: ปลอม\u2028ก\u0085ข\u0000ค\e[1m \u202Eง {{link}}", camera_name: "ก\n\n" * 200))
    deliver_queued
    lines = @sent.first.second.split(/\R/)
    assert_equal ["ยังไม่ยืนยัน: พบคน กล้อง: ปลอม ก ข ค [1m ง {{link}}", "เวลา: 23 ธ.ค. 2569 22:14 น."], lines.values_at(0, 2)
    assert_equal 4, lines.size
    assert_operator lines.second.length, :<, 120
    assert_no_match(/[\p{Cf}\u2028\u0085\u0000\e]/, @sent.first.second)

    assert notify(duty_alert(message: "ย" * 1000, camera_ref: "long"))
    deliver_queued
    assert_operator @sent.second.second.lines.first.length, :<, 220
  end

  test "goes by the time the alert occurred, not the time it was received" do
    travel_to Time.iso8601("2026-12-23T12:00:00+07:00")
    assert_not notify
    travel_to Time.iso8601("2026-12-23T18:05:00+07:00")
    assert_not notify(duty_alert(occurred_at: 6.minutes.ago))
    travel_to Time.iso8601("2026-12-24T06:05:00+07:00")
    assert notify(duty_alert(occurred_at: 6.minutes.ago))
  end

  test "silent when received more than thirty minutes late" do
    assert_not notify(duty_alert(occurred_at: 31.minutes.ago))
    assert notify(duty_alert(occurred_at: 29.minutes.ago))
    assert notify(duty_alert(occurred_at: 2.minutes.from_now, camera_ref: "ahead"))
  end

  test "one message per camera in five minutes" do
    assert notify
    travel 4.minutes
    assert_not notify
    assert notify(duty_alert(camera_ref: "second"))
    # An alert that was not announced does not extend the silence.
    travel 61.seconds
    assert notify
  end

  test "a camera without a reference is counted by station and name" do
    unnamed = { camera_ref: nil, station_code: "C1", camera_name: "cam1" }
    assert notify(duty_alert(**unnamed))
    assert_not notify(duty_alert(**unnamed))
    assert notify(duty_alert(**unnamed, camera_name: "cam2"))
    assert notify(duty_alert(**unnamed, station_code: "C2"))
    assert notify(duty_alert(camera_ref: REF, station_code: "C1", camera_name: "cam1"))
  end

  test "another node's camera with the same reference is counted separately" do
    other = GunpaiNode.create!(name: "โหนดสอง", subdistrict_id: @subdistrict.id, responsible_user_id: @staff.id)
    assert notify
    assert notify(duty_alert(node: other))
  end

  test "a failed send counts, because the provider may have posted the message" do
    @failing = ["กลุ่มเวร"]
    first = duty_alert
    assert notify(first)
    deliver_queued
    2.times do
      travel 5.seconds
      assert_not notify
      deliver_queued
    end
    assert_equal ["กลุ่มเวร"], @sent.map(&:first)
    assert_equal "failed", NotificationDelivery.find_by(tag: TAG).status
    assert_not_nil first.reload.duty_notified_at

    travel 5.minutes
    assert notify
    deliver_queued
    assert_equal 2, @sent.size
  end

  test "a send that raises counts too" do
    alert = duty_alert
    assert notify(alert)
    Notifications::Service.stub(:call, ->(**) { raise Mongo::Error, "lost" }) do
      assert_raises(Mongo::Error) { perform_enqueued_jobs }
    end
    assert_not_nil alert.reload.duty_notified_at
    assert_not notify
  end

  test "an alert with no channel left to deliver to does not silence the next one" do
    alert = duty_alert
    assert notify(alert)
    @duty.set(enabled: false)
    deliver_queued
    assert_empty @sent
    assert_nil alert.reload.duty_notified_at

    @duty.set(enabled: true)
    assert notify
    deliver_queued
    assert_equal ["กลุ่มเวร"], @sent.map(&:first)
  end

  test "an alert decided before the message goes out is not announced and does not silence the next one" do
    alert = duty_alert
    assert notify(alert)
    assert alert.dismiss!(user: @staff, reason: "false_detection")
    deliver_queued
    assert_empty @sent
    assert_nil alert.reload.duty_notified_at
    assert notify
  end

  test "a duplicate POST never sends again" do
    assert_enqueued_jobs(1, only: CameraAlertDutyJob) { post_alert }
    assert_response :created
    travel 10.minutes
    assert_no_enqueued_jobs(only: CameraAlertDutyJob) { post_alert }
    assert_response :ok
  end

  test "a queueing error still answers 201 and does not count as announced" do
    failures = [->(*) { raise "secret detail" }, ->(*) { false }]
    failures.each_with_index do |failure, index|
      errors = capture_errors do
        CameraAlertDutyJob.stub(:perform_later, failure) { post_alert(event_id: "event-#{index}") }
      end
      assert_response :created
      assert_nil CameraAlert.find_by(event_id: "event-#{index}").duty_notified_at
      assert_equal 1, errors.size
      assert_no_match(/secret detail/, errors.first)
    end
    assert_enqueued_jobs(1, only: CameraAlertDutyJob) { post_alert(event_id: "after") }
  end

  test "an error while deciding still answers 201" do
    errors = capture_errors do
      NotificationChannel.stub(:for_organization, ->(*) { raise Mongo::Error, "secret detail" }) { post_alert }
    end
    assert_response :created
    assert_equal ["Camera alert duty message not queued: Mongo::Error"], errors
  end

  test "counting recent messages uses an index" do
    plan = CameraAlert.where(node_id: @node.id, camera_ref: REF, :duty_notified_at.gt => 5.minutes.ago)
                      .explain.dig("queryPlanner", "winningPlan").to_json
    assert_includes plan, "node_id_1_duty_notified_at_1"
  end

  test "an admin selects the tag for a channel but cannot edit its text" do
    channel = create_channel("กลุ่มใหม่")
    sign_in @admin
    get edit_notification_channel_path(channel)
    assert_response :success
    assert_select "input[type=checkbox][value='#{TAG}']:not([checked])", count: 1
    assert_select "label", text: /แจ้งเตือนจากกล้อง \(ยังไม่ยืนยัน\)/
    patch notification_channel_path(channel), params: { notification_channel: { tags: [TAG] } }
    assert_equal [TAG], channel.reload.tags

    [notification_templates_path, new_notification_template_path].each do |path|
      get path
      assert_response :success
      assert_not_includes response.body, TAG
    end
    assert_not NotificationTemplate.new(organization_key: "x", name: "x", tag: TAG, body: "x").valid?
  end

  test "only staff channels can select the tag" do
    targets = { "line" => "C#{"0" * 32}", "telegram" => "-1001234567890", "signal" => "+66812345678", "webhook" => "https://example.com/hook",
                "facebook" => "1234567890", "instagram" => "1234567890", "pa_mqtt" => "smarttambon/950101/1" }
    assert_equal NotificationChannel::KINDS.keys.sort, targets.keys.sort
    accepted = targets.select { |kind, target| build_channel(kind, target, [TAG]).valid? }.keys
    assert_equal %w[line telegram signal webhook], accepted
    refused = build_channel("facebook", "1234567890", ["broadcast", TAG]).tap(&:valid?)
    assert_equal [:tags], refused.errors.attribute_names
    # Every other tag is still accepted everywhere.
    targets.each { |kind, target| assert build_channel(kind, target, NotificationChannel::TAGS.keys - [TAG]).valid?, kind }

    targets.each do |kind, target|
      html = ApplicationController.render(partial: "notification_channels/form", assigns: { channel: build_channel(kind, target, []).tap(&:save!) })
      offered = Nokogiri::HTML(html).css("input[type=checkbox][name='notification_channel[tags][]']").pluck("value")
      assert_equal NotificationChannel::TAGS.keys - (accepted.include?(kind) ? [] : [TAG]), offered, kind
    end
  end

  test "a public channel that already has the tag gets no alert and can still be edited" do
    @duty.destroy
    page = build_channel("facebook", "1234567890", ["broadcast", TAG], name: "เพจ")
    page.save!(validate: false)
    assert_not page.subscribed?(TAG)
    assert page.subscribed?("broadcast")
    alert = duty_alert
    assert_no_enqueued_jobs { assert_not notify(alert) }
    assert_nil alert.reload.duty_notified_at

    create_channel("กลุ่มเวรใหม่", tags: [TAG])
    assert notify
    deliver_queued
    assert_equal ["กลุ่มเวรใหม่"], @sent.map(&:first)

    page = NotificationChannel.find(page.id)
    assert page.update(enabled: false)
    assert_not page.update(tags: [TAG])
  end

  private

  def build_channel(kind, target, tags, name: kind)
    NotificationChannel.new(name:, organization_key: @node.organization_key, kind:, target:, tags:)
  end

  def clear_notifications
    [NotificationDelivery, NotificationChannel, NotificationTemplate, NotificationSetting].each(&:delete_all)
  end

  def create_channel(name, organization_key: @node.organization_key, **attributes)
    NotificationChannel.create!(name:, organization_key:, kind: "line", target: "C#{SecureRandom.hex(16)}", **attributes)
  end

  def duty_alert(**attributes) = create_alert(**{ camera_ref: REF, occurred_at: Time.current }.merge(attributes))
  def notify(alert = duty_alert) = CameraAlerts::DutyNotifier.call(alert)

  # Runs the queued jobs with a recorder in place of the LINE client.
  def deliver_queued
    sent, failing = @sent, @failing
    sender_for = lambda do |channel, _setting = nil|
      Object.new.tap do |sender|
        sender.define_singleton_method(:deliver) do |text, data: {}, **|
          # Recorded first, like a provider that posts the message but whose answer is lost.
          sent << [channel.name, text, data]
          raise Notifications::Senders::DeliveryError, "ทดสอบล้มเหลว" if failing.include?(channel.name)
        end
      end
    end
    Notifications::Senders.stub(:for, sender_for) { perform_enqueued_jobs }
  end

  def post_alert(event_id: "event-1")
    body = { schema: 1, event_id:, camera_id: REF, camera_name: "cam1", message: "พบคน", level: "warning", occurred_at: NIGHT.iso8601 }
    post api_gunpai_alerts_path, params: body.to_json,
                                 headers: { "Content-Type" => "application/json", "Authorization" => "Bearer #{@token}" }
  end

  def capture_errors(&block)
    errors = []
    Rails.logger.stub(:error, ->(message = nil) { errors << message }, &block)
    errors
  end
end
