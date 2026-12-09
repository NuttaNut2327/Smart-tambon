require "test_helper"
require "minitest/mock"

# News "agents" can deliver through several modes at once; the internal alert pops up for the อบต.'s signed-in staff.
class BroadcastDeliveryModesTest < ActionDispatch::IntegrationTest
  setup do
    @province = Province.create!(code: "A97", name_th: "จังหวัดทดสอบการแจ้งเตือน")
    @subdistrict = @province.subdistricts.create!(code: "A9701", name_th: "ทดสอบการแจ้งเตือน")
    @admin = User.create!(username: "delivery_admin", password: "Password123!", role: :subdistrict_admin, subdistrict: @subdistrict)
    @staff = User.create!(username: "delivery_staff", password: "Password123!", role: :subdistrict_user, subdistrict: @subdistrict)
    @line = NotificationChannel.create!(organization_key: @admin.organization_key, name: "กลุ่ม LINE อบต.", kind: "line", target: "C#{'b' * 32}", tags: ["broadcast"])
  end

  teardown do
    Announcement.where(target_organization_key: @admin&.organization_key).each(&:destroy)
    [Broadcast, BroadcastProgram, BroadcastIntro, NotificationChannel].each { |model| model.where(organization_key: @admin&.organization_key).delete_all }
    [@staff, @admin, @subdistrict, @province].each { |record| record&.destroy }
  end

  test "programme form derives delivery modes from the chosen destinations" do
    pa = NotificationChannel.create!(organization_key: @admin.organization_key, name: "หอกระจายข่าว", kind: "pa_mqtt", target: "smarttambon/A9701/1")
    telegram = NotificationChannel.create!(organization_key: @admin.organization_key, name: "กลุ่ม Telegram", kind: "telegram", target: "-1001234567890")
    sign_in @admin
    get new_broadcast_program_path
    assert_response :success
    assert_select ".broadcast-destination-rows > .broadcast-destination-group", 4
    assert_select ".broadcast-destination-rows > fieldset:nth-child(2)" do
      assert_select "legend", text: /LINE OA และช่องทางอื่น/
      assert_select "input#broadcast_program_channel_#{telegram.id} + span"
    end
    assert_select ".broadcast-destination-choice > input[type=checkbox] + span", 5
    assert_select "input[name='broadcast_program[delivery_modes][]']", 0
    assert_select "input#broadcast_program_notify_staff:not([checked])"
    assert_select "input#broadcast_program_channel_#{@line.id}[name='broadcast_program[destination_ids][]']"
    assert_select "input#broadcast_program_publish_to_public_web"
    assert_select "[data-pa-speech-input]", 0
    assert_select ".broadcast-destination-group legend", text: /เว็บไซต์ชุมชน/
    assert_select "input#broadcast_program_publish_to_public_web + span", text: "แสดงข่าวบนเว็บไซต์สาธารณะของตำบล"
    assert_select "[data-destination-count][data-has-selection=false]", text: "ยังไม่ได้เลือกปลายทาง"
    assert_select ".settings-actions input.primary[type=submit][value='บันทึกรายการข่าว'] + a[href='#{broadcasts_path}']", text: "ยกเลิก"

    post broadcast_programs_path, params: { broadcast_program: { name: "ข่าวเตือนภัย", prompt: "เตือนภัย", notify_staff: "1",
                                                                  destination_ids: [pa.id.to_s, @line.id.to_s, ""], publish_to_public_web: "1",
                                                                  internal_alert_level: "urgent", internal_alert_hours: "12" } }
    program = BroadcastProgram.find_by(organization_key: @admin.organization_key)
    assert_equal %w[pa notification internal], program.delivery_modes
    assert_equal [pa.id, @line.id].sort, program.channel_ids.sort
    assert_equal ["urgent", 12], [program.internal_alert_level, program.internal_alert_hours]
    assert program.publish_to_public_web?

    broadcast = Broadcasts::Runner.queue(program, trigger: "manual", user: @admin)
    assert broadcast.publish_to_public_web?

    get broadcasts_path
    assert_select ".broadcast-program-channels", /กลุ่ม LINE อบต\..*แจ้งเตือนภายในระบบ/m

    get edit_broadcast_program_path(program)
    assert_select "input#broadcast_program_channel_#{pa.id}[checked]"
    assert_select "input#broadcast_program_channel_#{@line.id}[checked]"
    assert_select "input#broadcast_program_notify_staff[checked]"
    assert_select "[data-destination-count][data-has-selection=true]", text: "เลือกแล้ว 4 ปลายทาง"

    patch broadcast_program_path(program), params: { broadcast_program: { destination_ids: [""], publish_to_public_web: "0" } }
    assert_redirected_to broadcasts_path
    assert_empty program.reload.delivery_modes
    assert_empty program.channel_ids
    refute program.publish_to_public_web?
  end

  test "destination search is available for groups with more than six channels" do
    org = @admin.organization_key
    6.times do |index|
      NotificationChannel.create!(organization_key: org, name: "หอกระจายข่าว #{index}", kind: "pa_mqtt", target: "smarttambon/A9701/#{index + 1}")
    end
    5.times do |index|
      NotificationChannel.create!(organization_key: org, name: "กลุ่ม LINE #{index}", kind: "line", target: "C#{format('%032x', index)}")
    end
    sign_in @admin

    get new_broadcast_program_path
    assert_select "[data-destination-search]", 0

    pa = NotificationChannel.create!(organization_key: org, name: "หอกระจายข่าว 7", kind: "pa_mqtt", target: "smarttambon/A9701/7")
    get new_broadcast_program_path
    assert_select "[data-destination-filter]", count: 1
    assert_select "input[type=search][data-destination-search][aria-label='ค้นหา เสียงตามสาย']"

    NotificationChannel.create!(organization_key: org, name: "กลุ่ม LINE 7", kind: "line", target: "C#{'7' * 32}")
    broadcast = Broadcast.create!(organization_key: org, title: "ข่าวชุมชน", status: "draft",
                                  delivery_modes: %w[pa notification], channel_ids: [pa.id, @line.id])
    get broadcast_path(broadcast)
    assert_select "[data-destination-filter]", count: 2
    assert_select "input[type=search][data-destination-search][aria-label='ค้นหา LINE OA']"
    assert_select "[data-destination-filter] > .broadcast-choice-list", count: 2
    assert_select "[data-destination-list] input[checked][name='broadcast[destination_ids][]']", count: 2
  end

  test "editing a legacy programme leaves dormant destinations unselected" do
    program = BroadcastProgram.create!(organization_key: @admin.organization_key, name: "ข่าวเก่า", channel_ids: [@line.id], delivery_modes: [])
    sign_in @admin
    get edit_broadcast_program_path(program)
    assert_select "input#broadcast_program_channel_#{@line.id}:not([checked])"
  end

  test "signed-in staff receive the internal alert through the live feed" do
    broadcast = Broadcast.create!(organization_key: @admin.organization_key, title: "เตือนน้ำป่า", bullets: ["ฝนหนักบนดอย"], status: "draft", delivery_modes: %w[internal])
    sign_in @staff
    get feed_announcements_path
    assert_response :no_content

    Broadcasts::Publisher.call(broadcast)
    get feed_announcements_path
    assert_response :success
    assert_select "[data-announcement-modal]", 1
    assert_select "small", /แจ้งเตือนจาก อบต\./
    assert_select "h2", "เตือนน้ำป่า"

    announcement = Announcement.find_by(broadcast_id: broadcast.id)
    get feed_announcements_path, params: { shown: [announcement.id.to_s] }
    assert_response :no_content
  end

  test "publishing from the editor saves the public website target first" do
    broadcast = Broadcast.create!(organization_key: @admin.organization_key, title: "ข่าวชุมชน", script: "รายละเอียดข่าวชุมชน", status: "draft")
    sign_in @admin

    patch broadcast_path(broadcast), params: {
      publish_after_save: "1",
      broadcast: {
        title: broadcast.title,
        script: broadcast.script,
        bullets_text: "รายละเอียดข่าวชุมชน",
        publish_to_public_web: "1",
        delivery_modes: [""],
        channel_ids: [""]
      }
    }

    assert_redirected_to broadcast_path(broadcast)
    broadcast.reload
    assert broadcast.publish_to_public_web?
    assert_includes broadcast.pending_tasks, "publish"
  end

  test "news detail picks destinations directly and publishes only its current selection" do
    pa = NotificationChannel.create!(organization_key: @admin.organization_key, name: "หอกระจายข่าว", kind: "pa_mqtt", target: "smarttambon/A9701/1")
    broadcast = Broadcast.create!(organization_key: @admin.organization_key, title: "ข่าวชุมชน", script: "รายละเอียดข่าว",
                                  status: "draft", channel_ids: [pa.id, @line.id], delivery_modes: %w[pa])
    sign_in @admin

    get broadcast_path(broadcast)
    assert_select "#broadcast-form .broadcast-destination-rows > .broadcast-destination-group", 4
    assert_select "input[name='broadcast[delivery_modes][]']", 0
    assert_select "input#broadcast_channel_#{pa.id}[checked] + span", text: pa.name
    assert_select "input#broadcast_channel_#{@line.id}:not([checked]) + span", text: @line.name
    assert_select "#broadcast-form [data-destination-count]", text: "เลือกแล้ว 1 ปลายทาง"

    patch broadcast_path(broadcast), params: { publish_after_save: "1", broadcast: {
      destination_ids: ["", @line.id.to_s], notify_staff: "1", internal_alert_level: "urgent", internal_alert_hours: "6"
    } }
    assert_redirected_to broadcast_path(broadcast)
    assert_equal [@line.id], broadcast.reload.channel_ids
    assert_equal %w[notification internal], broadcast.delivery_modes
    assert_equal ["urgent", 6], [broadcast.internal_alert_level, broadcast.internal_alert_hours]
    assert_equal ["publish"], broadcast.pending_tasks
  end

  test "saving and publishing or republishing to PA queues publish without synthesis" do
    pa = NotificationChannel.create!(organization_key: @admin.organization_key, name: "หอกระจายข่าว", kind: "pa_mqtt", target: "smarttambon/990401/1")
    sign_in @admin

    { "draft" => "บันทึกและเผยแพร่", "published" => "บันทึกและเผยแพร่อีกครั้ง" }.each do |status, label|
      broadcast = Broadcast.create!(organization_key: @admin.organization_key, title: "ข่าวชุมชน", script: "บทอ่านเดิม", status:)
      get broadcast_path(broadcast)
      assert_select "button[name=publish_after_save]", text: /#{label}\z/

      patch broadcast_path(broadcast), params: {
        publish_after_save: "1",
        broadcast: { title: "ข่าวชุมชน", script: "บทอ่านล่าสุด", delivery_modes: ["pa"], channel_ids: [pa.id.to_s] }
      }

      assert_redirected_to broadcast_path(broadcast)
      assert_equal ["publish"], broadcast.reload.pending_tasks
      assert_equal "บทอ่านล่าสุด", broadcast.spoken_text
      assert_equal [pa], broadcast.channels
      assert_nil broadcast.audio
    end
  end

  test "saving and publishing sends selected clip URLs to the link topic around the news text" do
    org = @admin.organization_key
    pa = NotificationChannel.create!(organization_key: org, name: "หอกระจายข่าว", kind: "pa_mqtt", target: "smarttambon/A9701/1")
    intro = BroadcastIntro.create!(organization_key: org, name: "เสียงเปิด", media: { "key" => "intro.mp3", "content_type" => "audio/mpeg" })
    outro = BroadcastIntro.create!(organization_key: org, name: "เสียงปิด", media: { "key" => "outro.mp3", "content_type" => "audio/mpeg" })
    broadcast = Broadcast.create!(organization_key: org, title: "ข่าวชุมชน", script: "บทอ่านเดิม", status: "draft")
    sign_in @admin

    patch broadcast_path(broadcast), params: { publish_after_save: "1", broadcast: {
      script: "บทอ่านล่าสุด", destination_ids: [pa.id.to_s], pa_intro_id: intro.id.to_s, pa_outro_id: outro.id.to_s,
      pa_repeat: "3", pa_speed: "115"
    } }
    assert_redirected_to broadcast_path(broadcast)
    assert_equal ["publish"], broadcast.reload.pending_tasks

    sent = []
    mqtt = Object.new
    mqtt.define_singleton_method(:connect) { |&block| block.call(self) }
    mqtt.define_singleton_method(:publish) { |*arguments| sent << arguments }
    Broadcasts::Media.stub(:base_url, "https://tambon.test") do
      Notifications::PaMqttConnection.stub(:build, mqtt) do
        Broadcasts::Runner.new(broadcast, Rails.logger).process
      end
    end

    link_topic = "#{pa.target}/link"
    assert_equal [link_topic, pa.target, link_topic], sent.map(&:first)
    assert_equal [[false, 1], [true, 1], [false, 1]], sent.map { |message| message.values_at(2, 3) }
    first, body, last = sent.map { |message| JSON.parse(message[1]) }
    assert_equal({ "text" => "บทอ่านล่าสุด", "lang" => "th", "repeat" => 3, "speed" => 115 }, body)
    [[first, intro], [last, outro]].each do |segment, clip|
      assert_equal %w[title url], segment.keys.sort
      assert_equal clip.name, segment.fetch("title")
      url = URI.parse(segment.fetch("url"))
      assert_equal "https", url.scheme
      assert_equal "tambon.test", url.host
      token = URI::DEFAULT_PARSER.unescape(url.path.split("/").last)
      assert_equal clip.media["key"], Broadcasts::Media.resolve(token)["key"]
    end
    assert_equal "sent", broadcast.reload.deliveries.last["status"]
  end

  test "news detail saves optional speech settings and accepts clearing each value" do
    broadcast = Broadcast.create!(organization_key: @admin.organization_key, title: "ข่าวชุมชน", script: "ประกาศด่วน", status: "draft")
    sign_in @admin

    get broadcast_path(broadcast)
    assert_select "dialog[data-pa-audio-dialog] select[data-pa-speech-input=pa_repeat] option" do |options|
      assert_equal [["1", "1 รอบ"], ["2", "2 รอบ"], ["3", "3 รอบ"]], options.map { |option| [option["value"], option.text] }
    end
    assert_select "dialog[data-pa-audio-dialog] select[data-pa-speech-input=pa_speed] option" do |options|
      assert_equal [["85", "ช้า"], ["100", "ปกติ"], ["115", "เร็ว"]], options.map { |option| [option["value"], option.text] }
    end
    assert_select "select[data-pa-speech-input=pa_repeat] option[selected][value='1']"
    assert_select "select[data-pa-speech-input=pa_speed] option[selected][value='100']"

    patch broadcast_path(broadcast), params: { broadcast: { pa_repeat: "3", pa_speed: "100" } }
    assert_redirected_to broadcast_path(broadcast)
    assert_equal [3, 100], broadcast.reload.values_at(:pa_repeat, :pa_speed)

    get broadcast_path(broadcast)
    assert_select "#broadcast-form input[data-pa-speech-value=pa_repeat][value='3']"
    assert_select "#broadcast-form input[data-pa-speech-value=pa_speed][value='100']"
    assert_select "[data-pa-speech-current=pa_repeat]", text: "3 รอบ"
    assert_select "[data-pa-speech-current=pa_speed]", text: "ปกติ"

    patch broadcast_path(broadcast), params: { broadcast: { pa_repeat: "" } }
    assert_redirected_to broadcast_path(broadcast)
    assert_nil broadcast.reload.pa_repeat
    assert_equal 100, broadcast.pa_speed

    patch broadcast_path(broadcast), params: { broadcast: { pa_speed: "" } }
    assert_nil broadcast.reload.pa_speed
  end

  test "existing speech settings outside the presets survive edits to the news" do
    broadcast = Broadcast.create!(organization_key: @admin.organization_key, title: "ข่าวชุมชน", script: "ประกาศด่วน", status: "draft")
    broadcast.set(pa_repeat: 5, pa_speed: 125)
    sign_in @admin

    patch broadcast_path(broadcast), params: { broadcast: { title: "ประกาศชุมชน", pa_repeat: "5", pa_speed: "125" } }

    assert_redirected_to broadcast_path(broadcast)
    assert_equal "ประกาศชุมชน", broadcast.reload.title
    assert_equal [5, 125], broadcast.values_at(:pa_repeat, :pa_speed)
  end

  test "invalid speech settings cannot be saved or queued for publishing" do
    broadcast = Broadcast.create!(organization_key: @admin.organization_key, title: "ข่าวชุมชน", script: "ประกาศด่วน", status: "draft")
    sign_in @admin

    %w[0 -1 2.5 นอกเหนือ].each do |invalid|
      patch broadcast_path(broadcast), params: { publish_after_save: "1", broadcast: { pa_repeat: invalid } }
      assert_response :unprocessable_entity
      assert_select ".form-errors", text: /จำนวนเต็มมากกว่า 0/
      assert_nil broadcast.reload.pa_repeat
      assert_empty broadcast.pending_tasks
    end

    patch broadcast_path(broadcast), params: { publish_after_save: "1", broadcast: { pa_repeat: "4", pa_speed: "140" } }
    assert_response :unprocessable_entity
    assert_select ".form-errors", text: /เลือกได้ 1–3 รอบ/
    assert_select ".form-errors", text: /เลือกได้เฉพาะ ช้า ปกติ หรือเร็ว/
    assert_equal [nil, nil], broadcast.reload.values_at(:pa_repeat, :pa_speed)
    assert_empty broadcast.pending_tasks

    sign_in @staff
    patch broadcast_path(broadcast), params: { broadcast: { pa_repeat: "3", pa_speed: "100" } }
    assert_redirected_to broadcast_path(broadcast)
    assert_nil broadcast.reload.pa_repeat
    assert_nil broadcast.pa_speed
  end

  test "direct publishing to PA queues publish without synthesis" do
    pa = NotificationChannel.create!(organization_key: @admin.organization_key, name: "หอกระจายข่าว", kind: "pa_mqtt", target: "smarttambon/990401/1")
    broadcast = Broadcast.create!(organization_key: @admin.organization_key, title: "ข่าวชุมชน", script: "บทอ่านข่าว",
      status: "draft", delivery_modes: ["pa"], channel_ids: [pa.id])
    sign_in @admin

    post publish_broadcast_path(broadcast)

    assert_redirected_to broadcast_path(broadcast)
    assert_equal ["publish"], broadcast.reload.pending_tasks
    assert_nil broadcast.audio
  end
end
