require "test_helper"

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
    [Broadcast, BroadcastProgram, NotificationChannel].each { |model| model.where(organization_key: @admin&.organization_key).delete_all }
    [@staff, @admin, @subdistrict, @province].each { |record| record&.destroy }
  end

  test "programme form offers the three modes and saves more than one" do
    sign_in @admin
    get new_broadcast_program_path
    assert_response :success
    assert_select ".broadcast-delivery-mode", 4
    assert_select "input#broadcast_program_delivery_pa[checked]"
    assert_select "input#broadcast_program_delivery_internal:not([checked])"
    assert_select "input#broadcast_program_channel_#{@line.id}"
    assert_select "input#broadcast_program_publish_to_public_web"
    assert_select "b", text: "เผยแพร่บนเว็บไซต์ภาพรวมเหตุการณ์ชุมชน"

    post broadcast_programs_path, params: { broadcast_program: { name: "ข่าวเตือนภัย", prompt: "เตือนภัย", delivery_modes: ["notification", "internal", ""],
                                                                  channel_ids: [@line.id.to_s, ""], publish_to_public_web: "1",
                                                                  internal_alert_level: "urgent", internal_alert_hours: "12" } }
    program = BroadcastProgram.find_by(organization_key: @admin.organization_key)
    assert_equal %w[notification internal], program.delivery_modes
    assert_equal ["urgent", 12], [program.internal_alert_level, program.internal_alert_hours]
    assert program.publish_to_public_web?

    broadcast = Broadcasts::Runner.queue(program, trigger: "manual", user: @admin)
    assert broadcast.publish_to_public_web?

    get broadcasts_path
    assert_select ".broadcast-program-channels", /กลุ่ม LINE อบต\..*แจ้งเตือนภายในระบบ/m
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
