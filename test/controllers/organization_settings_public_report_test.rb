require "test_helper"
require "minitest/mock"

class OrganizationSettingsPublicReportTest < ActionDispatch::IntegrationTest
  setup do
    @province = Province.create!(code: "O97", name_th: "จังหวัดทดสอบการตั้งค่า")
    @subdistrict = create_subdistrict
    @admin = User.create!(username: "organization_settings_admin", email: "organization_settings@example.test",
      password: "Password123!", role: :subdistrict_admin, subdistrict: @subdistrict)
    UserAccessAreaService.new(user: @admin, name: "องค์การบริหารส่วนตำบลทดสอบ",
      subdistrict_ids: [@subdistrict.id], boundary_file: nil).save!
    OrganizationSetting.where(organization_key: @admin.organization_key).delete_all
  end

  teardown do
    CitizenIncidentFollower.delete_all
    Broadcast.where(organization_key: @admin&.organization_key).delete_all
    NotificationChannel.where(:organization_key.in => [@admin&.organization_key, "pa-channel-other-test"].compact).delete_all
    PaChannelSequence.where(id: @subdistrict.code).delete_all if @subdistrict
    Incident.where(owner_user_id: @admin&.id).delete_all
    OrganizationSetting.where(organization_key: @admin&.organization_key).delete_all
    @admin&.destroy
    @subdistrict&.destroy
    @province&.destroy
  end

  test "public community shows in-progress incidents and selected news without sensitive reporter data" do
    setting = OrganizationSetting.for(@admin)
    setting.update!(public_community_enabled: true, public_community_slug: "test-community")
    visible = Incident.create!(owner_user_id: @admin.id, user_id: @admin.id, subdistrict_id: @subdistrict.id,
      category: "general", status: "in_progress", incident_type: "น้ำท่วม", title: "น้ำท่วมถนนหลัก",
      description: "ติดต่อ 0812345678 หรือ secret@example.test", severity: "urgent",
      reporter_name: "ผู้แจ้งที่ต้องไม่แสดง", reporter_contact: "0899999999", latitude: 14.05, longitude: 100.05)
    pending = Incident.create!(owner_user_id: @admin.id, user_id: @admin.id, subdistrict_id: @subdistrict.id,
      category: "general", status: "pending", incident_type: "ไฟป่า", title: "ยังไม่รับเรื่อง",
      description: "รอตรวจ", severity: "urgent", latitude: 14.051, longitude: 100.051)
    assessing = Incident.create!(owner_user_id: @admin.id, user_id: @admin.id, subdistrict_id: @subdistrict.id,
      category: "general", status: "assessing", incident_type: "ดินถล่ม", title: "รับเรื่องแต่ยังไม่เริ่มดำเนินการ",
      description: "ยังไม่ควรแสดง", severity: "urgent", latitude: 14.0515, longitude: 100.0515)
    completed = Incident.create!(owner_user_id: @admin.id, user_id: @admin.id, subdistrict_id: @subdistrict.id,
      category: "general", status: "completed", incident_type: "พายุ", title: "เสร็จแล้วไม่เป็นหมุด",
      description: "เสร็จ", severity: "general", latitude: 14.052, longitude: 100.052)
    public_news = Broadcast.create!(organization_key: @admin.organization_key, title: "ประกาศปิดถนนชั่วคราว",
      bullets: ["หลีกเลี่ยงเส้นทางหมู่ 1"], status: "published", published_at: Time.current, publish_to_public_web: true)
    old_public_news = Broadcast.create!(organization_key: @admin.organization_key, title: "ประกาศเก่าเกินสามสิบวัน",
      bullets: ["ข่าวเก่าสำหรับตรวจช่วงเวลา"], status: "published", published_at: 31.days.ago, publish_to_public_web: true)
    private_news = Broadcast.create!(organization_key: @admin.organization_key, title: "ข่าวภายใน",
      bullets: ["ไม่ควรแสดง"], status: "published", published_at: Time.current, publish_to_public_web: false)

    get public_community_path(slug: setting.public_community_slug)

    assert_response :success
    assert_includes response.body, visible.title
    assert_not_includes response.body, pending.title
    assert_not_includes response.body, assessing.title
    assert_includes response.body, completed.title
    assert_includes response.body, completed.reference_code
    assert_includes response.body, public_news.title
    assert_not_includes response.body, private_news.title
    assert_not_includes response.body, visible.reporter_name
    assert_not_includes response.body, visible.reporter_contact
    assert_not_includes response.body, "0812345678"
    assert_not_includes response.body, "secret@example.test"
    assert_select "[data-community-map]", count: 1
    assert_select ".community-news-alert h2", text: public_news.title
    assert_select ".community-feed h2", text: "เหตุการณ์ล่าสุด"
    assert_select ".community-feed", text: /#{Regexp.escape(visible.title)}/
    assert_select ".community-feed", text: /#{Regexp.escape(public_news.title)}/, count: 0
    assert_select ".community-news .community-news-card h3", text: public_news.title
    assert_select ".community-news", text: /#{Regexp.escape(old_public_news.title)}/, count: 0
    assert_select ".community-completed", text: /#{Regexp.escape(completed.title)}/
    assert_select ".community-completed", text: /#{Regexp.escape(public_news.title)}/, count: 0
    assert_select "[data-community-archive-filter-toggle][aria-expanded='false']", count: 1
    assert_select "[data-community-archive-date-filters][hidden]", count: 1
  end

  test "disabled public community is not accessible" do
    setting = OrganizationSetting.for(@admin)
    setting.update!(public_community_enabled: false, public_community_slug: "closed-community")

    get public_community_path(slug: setting.public_community_slug)

    assert_response :not_found
  end

  test "public form finds only nearby recent unresolved incidents without reporter data" do
    setting = OrganizationSetting.for(@admin)
    near = Incident.create!(owner_user_id: @admin.id, user_id: @admin.id, subdistrict_id: @subdistrict.id,
      category: "general", status: "pending", incident_type: "น้ำท่วม", title: "น้ำท่วมหน้าตลาด",
      description: "รายละเอียดภายใน", severity: "urgent", reporter_name: "ชื่อห้ามเผยแพร่",
      reporter_contact: "0800000000", latitude: 14.0500, longitude: 100.0500)
    Incident.create!(owner_user_id: @admin.id, user_id: @admin.id, subdistrict_id: @subdistrict.id,
      category: "general", status: "pending", incident_type: "น้ำท่วม", title: "ไกลเกินกำหนด",
      description: "ไกล", severity: "urgent", latitude: 14.0600, longitude: 100.0600)
    completed = Incident.create!(owner_user_id: @admin.id, user_id: @admin.id, subdistrict_id: @subdistrict.id,
      category: "general", status: "completed", incident_type: "น้ำท่วม", title: "เสร็จแล้ว",
      description: "เสร็จ", severity: "urgent", latitude: 14.0501, longitude: 100.0501)

    get similar_incidents_public_incident_report_path(token: public_report_token(setting)), params: {
      incident_type: "น้ำท่วม", latitude: 14.0502, longitude: 100.0502
    }

    assert_response :success
    payload = JSON.parse(response.body)
    assert_equal [near.id.to_s], payload.fetch("incidents").pluck("id")
    assert_equal "รอเจ้าหน้าที่ตรวจสอบ", payload.dig("incidents", 0, "status_label")
    assert_operator payload.dig("incidents", 0, "distance_meters"), :<=, 300
    assert_not_includes response.body, near.reporter_name
    assert_not_includes response.body, near.reporter_contact
    assert_not_includes payload.fetch("incidents").pluck("id"), completed.id.to_s
  end

  test "citizen can confirm a nearby incident without creating a duplicate" do
    setting = OrganizationSetting.for(@admin)
    incident = Incident.create!(owner_user_id: @admin.id, user_id: @admin.id, subdistrict_id: @subdistrict.id,
      category: "general", status: "assessing", incident_type: "ไฟป่า", title: "พบควันไฟ",
      description: "กำลังตรวจสอบ", severity: "urgent", latitude: 14.0500, longitude: 100.0500)
    count_before = Incident.count

    post confirm_similar_incident_public_incident_report_path(token: public_report_token(setting), incident_id: incident.id), params: {
      incident_type: "ไฟป่า", latitude: 14.0501, longitude: 100.0501
    }

    assert_response :success
    assert_equal count_before, Incident.count
    assert_equal 1, incident.reload.duplicate_confirmations.size
    assert_equal "public_web", incident.duplicate_confirmations.first["source"]

    post confirm_similar_incident_public_incident_report_path(token: public_report_token(setting), incident_id: incident.id), params: {
      incident_type: "ไฟป่า", latitude: 14.0501, longitude: 100.0501
    }
    assert_response :success
    assert_equal 1, incident.reload.duplicate_confirmations.size
  end

  test "LIFF confirmation subscribes the citizen to updates for the existing incident" do
    setting = OrganizationSetting.for(@admin)
    setting.update!(citizen_line_enabled: true, citizen_line_login_channel_id: "login-123", citizen_line_liff_id: "liff-123")
    incident = Incident.create!(owner_user_id: @admin.id, user_id: @admin.id, subdistrict_id: @subdistrict.id,
      category: "general", status: "pending", incident_type: "พายุ", title: "ต้นไม้ล้ม",
      description: "กำลังรอตรวจสอบ", severity: "urgent", latitude: 14.0500, longitude: 100.0500)
    identity = { "sub" => "U#{'c' * 32}", "name" => "ผู้ติดตามทดสอบ" }

    CitizenLine::IdTokenVerifier.stub(:call, identity) do
      post confirm_similar_incident_public_incident_report_path(token: public_report_token(setting), incident_id: incident.id), params: {
        incident_type: "พายุ", latitude: 14.0501, longitude: 100.0501, line_id_token: "valid-id-token"
      }
    end

    assert_response :success
    payload = JSON.parse(response.body)
    assert_equal true, payload["line_following"]
    follower = CitizenIncidentFollower.find_by(incident_id: incident.id, line_user_id: identity["sub"])
    assert_equal "ผู้ติดตามทดสอบ", follower.line_display_name
  end

  test "organization details are persisted and rendered on the public report form" do
    sign_in @admin

    patch organization_settings_path, params: { organization_setting: {
      organization_name: "องค์การบริหารส่วนตำบลทดสอบ",
      executive_name: "นายกทดสอบ ระบบดี",
      address: "99 หมู่ 1 ตำบลทดสอบ อำเภอทดสอบ จังหวัดทดสอบ 55000",
      phone: "054-123456",
      email: "contact@example.test",
      website: "https://example.test",
      notify_new_incidents: "1",
      notification_sound: "0",
      notify_pending_activities: "1",
      public_report_enabled: "1",
      public_report_welcome: "กรณีเร่งด่วน กรุณาติดต่อเจ้าหน้าที่",
      report_sources_text: "ประชาชน",
      map_layers_mode: "system"
    } }

    assert_redirected_to organization_settings_path
    setting = OrganizationSetting.where(organization_key: @admin.organization_key).first
    assert_equal "องค์การบริหารส่วนตำบลทดสอบ", setting.organization_name
    assert_equal "นายกทดสอบ ระบบดี", setting.executive_name
    assert_equal "99 หมู่ 1 ตำบลทดสอบ อำเภอทดสอบ จังหวัดทดสอบ 55000", setting.address
    assert_equal "054-123456", setting.phone
    assert_equal "contact@example.test", setting.email
    assert_equal "https://example.test", setting.website
    assert_equal "กรณีเร่งด่วน กรุณาติดต่อเจ้าหน้าที่", setting.public_report_welcome

    sign_out @admin
    get public_incident_report_path(token: public_report_token(setting))

    assert_response :success
    assert_select ".public-report-brand strong", text: "องค์การบริหารส่วนตำบลทดสอบ"
    assert_select ".public-report-brand small", text: "แบบฟอร์มแจ้งเหตุสำหรับประชาชน"
    assert_select ".public-report-secure", text: /แบบฟอร์มสำหรับประชาชน/
    assert_select ".public-report-secure a[href^='tel:']", count: 0
    assert_select ".public-report-organization" do
      assert_select "h2", text: "องค์การบริหารส่วนตำบลทดสอบ"
      assert_select "dd", text: "นายกทดสอบ ระบบดี"
      assert_select "dd", text: /99 หมู่ 1/
      assert_select "a[href='tel:054123456']", text: "054-123456"
      assert_select "a[href='mailto:contact@example.test']", text: "contact@example.test"
      assert_select "a[href='https://example.test']", text: "https://example.test"
    end
    assert_select ".public-report-welcome", text: /กรณีเร่งด่วน/
  end

  test "organization information can be reset to system defaults" do
    setting = OrganizationSetting.for(@admin)
    setting.update!(organization_name: "อบต. กำหนดเอง", executive_name: "ผู้บริหารทดสอบ", address: "ที่อยู่ทดสอบ",
                    phone: "054-000000", email: "custom@example.test", website: "https://custom.example.test")
    sign_in @admin

    patch organization_settings_path, params: { reset_organization_information: "1" }

    assert_redirected_to organization_settings_path(anchor: "settings-organization")
    setting.reload
    assert_nil setting.organization_name
    assert_nil setting.executive_name
    assert_nil setting.address
    assert_nil setting.phone
    assert_nil setting.email
    assert_nil setting.website
    assert_nil setting.logo
  end

  test "admin can preview and download a PNG QR for each public report link" do
    sign_in @admin
    OrganizationSetting.for(@admin).update!(report_sources_text: "ประชาชน")

    get public_report_qr_organization_settings_path(source_type: "citizen", source_name: "ประชาชน")
    assert_response :success
    assert_equal "image/png", response.media_type
    assert response.body.start_with?("\x89PNG".b)

    get public_report_qr_organization_settings_path(source_type: "citizen", source_name: "ประชาชน", download: "1")
    assert_match(/attachment/, response.headers["Content-Disposition"])

    get public_community_qr_organization_settings_path
    assert_response :success
    assert_equal "image/png", response.media_type

    get public_community_qr_organization_settings_path(download: "1")
    assert_match(/attachment/, response.headers["Content-Disposition"])
  end

  test "citizen LINE credentials are encrypted and scoped to the organization" do
    sign_in @admin
    patch organization_settings_path, params: { organization_setting: {
      citizen_line_enabled: "1", citizen_line_login_channel_id: "login-123", citizen_line_liff_id: "liff-123",
      citizen_line_channel_access_token: "organization-access-token",
      citizen_line_channel_secret: "organization-secret"
    } }

    assert_redirected_to organization_settings_path
    setting = OrganizationSetting.for(@admin).reload
    assert_equal "organization-access-token", setting.citizen_line_channel_access_token
    assert_equal "organization-secret", setting.citizen_line_channel_secret
    assert_not_includes setting.citizen_line_channel_access_token_ciphertext, "organization-access-token"

    get public_reporting_organization_settings_path
    assert_not_includes response.body, "organization-access-token"
    assert_includes response.body, citizen_line_webhook_path(organization_key: @admin.organization_key)
  end

  test "public reporting settings are separated into their own tab" do
    sign_in @admin

    get organization_settings_path
    assert_response :success
    assert_select "#settings-organization", count: 1
    assert_select "#settings-citizen-line", count: 0
    assert_select "#settings-pa-channels", count: 0
    assert_select "#settings-public-report", count: 0

    get public_reporting_organization_settings_path
    assert_response :success
    assert_select "#settings-organization", count: 0
    assert_select "#settings-citizen-line", count: 1
    assert_select "#settings-pa-channels", count: 0
    assert_select "#settings-public-report", count: 1
    assert_select "textarea[name='organization_setting[citizen_line_submitted_template]']", count: 0
    assert_select "textarea[name='organization_setting[citizen_line_acknowledged_template]']", count: 0
    assert_select "textarea[name='organization_setting[citizen_line_completed_template]']", count: 0
  end

  test "the PA settings tab has a name-only add dialog and a link from news setup" do
    sign_in @admin
    get pa_channels_organization_settings_path
    assert_response :success
    assert_select ".settings-tabs a[href='#{tts_providers_path}'] + a.active[href='#{pa_channels_organization_settings_path}']", text: /ตั้งค่าเสียงตามสาย/
    assert_select "#settings-citizen-line", count: 0
    assert_select "#settings-pa-channels .settings-pa-empty", text: "ยังไม่มีจุดกระจายเสียง"
    assert_select "#settings-pa-channels > header button[aria-controls=pa-create-dialog]", text: /เพิ่มช่องเสียงตามสาย/
    assert_select "dialog#pa-create-dialog:not([open])" do
      assert_select "form[action='#{create_pa_channel_organization_settings_path}']" do
        assert_select "input[name='notification_channel[name]'][required][autofocus]"
        assert_select "input[name='notification_channel[target]']", count: 0
        assert_select "code", text: "smarttambon/#{@subdistrict.code}/เลขช่อง"
        assert_select "input[name='notification_channel[pa_status_topic]']", count: 0
        assert_select "input[name='notification_channel[enabled]']", count: 0
        assert_select "button[type=submit]", text: "เพิ่ม"
      end
    end

    get new_broadcast_program_path
    assert_response :success
    assert_select "a[href='#{pa_channels_organization_settings_path}']", text: "ไปตั้งค่าช่องเสียงตามสาย"
  end

  test "the PA card creates and updates channels that can be selected for the organization's news" do
    sign_in @admin
    destination = pa_channels_organization_settings_path

    post create_pa_channel_organization_settings_path, params: { notification_channel: { name: "หอกระจายข่าวหมู่ 1",
      target: "tampered/commands", pa_status_topic: "smarttambon/#{@subdistrict.code}/1/status", enabled: "1",
      organization_key: "pa-channel-other-test", kind: "line", tags: ["incident.created"] } }
    assert_redirected_to destination
    channel = NotificationChannel.for_organization(@admin.organization_key).find_by(kind: "pa_mqtt")
    assert_equal "หอกระจายข่าวหมู่ 1", channel.name
    assert_equal "smarttambon/#{@subdistrict.code}/1", channel.target
    assert_nil channel.pa_status_topic
    assert channel.enabled?
    assert_equal ["broadcast"], channel.tags

    follow_redirect!
    assert_select "#settings-pa-channels article.settings-pa-channel" do
      assert_select ".settings-pa-row > b", text: channel.name
      assert_select ".settings-pa-row input[role=switch][checked][data-pa-toggle-url='#{pa_channel_organization_settings_path(channel)}']"
      panel_id = ActionView::RecordIdentifier.dom_id(channel, :edit_pa)
      assert_select "button[data-pa-edit][aria-expanded=false][aria-controls='#{panel_id}']", text: "expand_more" do |buttons|
        assert_equal "รายละเอียดจุดกระจายเสียง #{channel.name}", buttons.first["aria-label"]
      end
      assert_select "##{panel_id}.settings-pa-edit-panel[hidden] form[action='#{pa_channel_organization_settings_path(channel)}']" do
        assert_select "input[readonly][value='#{channel.target}']"
        assert_select "input[name='notification_channel[target]']", count: 0
        assert_select "input[name='notification_channel[enabled]']", count: 0
        assert_select "input[name='_method'][value=patch]"
      end
    end

    get new_broadcast_program_path
    assert_response :success
    assert_select "input#broadcast_program_channel_#{channel.id}:not([disabled])"

    patch pa_channel_organization_settings_path(channel), params: { notification_channel: { pa_status_topic: "#{channel.target}/status", target: "tampered/commands" } }
    assert_redirected_to destination
    assert_equal "smarttambon/#{@subdistrict.code}/1/status", channel.reload.pa_status_topic
    assert_equal "smarttambon/#{@subdistrict.code}/1", channel.target

    patch pa_channel_organization_settings_path(channel), as: :json, params: { notification_channel: { enabled: false } }
    assert_response :success
    assert_equal({ "enabled" => false }, response.parsed_body)
    assert_not channel.reload.enabled?
    assert_equal "smarttambon/#{@subdistrict.code}/1/status", channel.pa_status_topic

    post create_pa_channel_organization_settings_path, params: { notification_channel: { name: "ตลาด" } }
    assert_redirected_to destination
    assert_equal "smarttambon/#{@subdistrict.code}/2", NotificationChannel.for_organization(@admin.organization_key).find_by(name: "ตลาด").target
  end

  test "PA creation continues existing topic numbers and protects other organizations' channels" do
    sign_in @admin
    foreign = NotificationChannel.create!(organization_key: "pa-channel-other-test", name: "จุดกระจายเสียงของตำบลอื่น",
      kind: "pa_mqtt", target: "smarttambon/#{@subdistrict.code}/5")

    get pa_channels_organization_settings_path
    assert_not_includes response.body, foreign.name
    patch pa_channel_organization_settings_path(foreign), as: :json, params: { notification_channel: { enabled: false } }
    assert_response :not_found
    assert foreign.reload.enabled?

    post create_pa_channel_organization_settings_path, params: { notification_channel: { name: " " } }
    assert_response :unprocessable_entity
    assert_select "dialog#pa-create-dialog[data-reopen-pa-create] .form-errors[role=alert]"
    assert_empty NotificationChannel.for_organization(@admin.organization_key).where(kind: "pa_mqtt").to_a
    refute PaChannelSequence.where(id: @subdistrict.code).exists?

    post create_pa_channel_organization_settings_path, params: { notification_channel: { name: "ช่องทดสอบ" } }
    assert_redirected_to pa_channels_organization_settings_path
    assert_equal "smarttambon/#{@subdistrict.code}/6", NotificationChannel.for_organization(@admin.organization_key).find_by(name: "ช่องทดสอบ").target
    assert_equal "smarttambon/#{@subdistrict.code}/5", foreign.reload.target
  end

  test "invalid status topic reopens the row editor" do
    sign_in @admin
    channel = NotificationChannel.create!(organization_key: @admin.organization_key, name: "หอกระจายข่าว",
      kind: "pa_mqtt", target: "smarttambon/#{@subdistrict.code}/1")

    patch pa_channel_organization_settings_path(channel), params: { notification_channel: { pa_status_topic: "tambon/pa-test/#" } }
    assert_response :unprocessable_entity
    assert_select "[data-pa-edit][aria-expanded=true]"
    assert_select ".settings-pa-edit-panel:not([hidden]) .form-errors[role=alert]", text: /Topic สถานะใช้ได้เฉพาะ/
    assert_nil channel.reload.pa_status_topic
  end

  test "a PA channel can be deleted after confirmation without reusing its topic number" do
    sign_in @admin
    channel = NotificationChannel.create!(organization_key: @admin.organization_key, name: "หอแจ้งเตือนภัย",
      kind: "pa_mqtt", target: "smarttambon/#{@subdistrict.code}/5")
    destination = pa_channels_organization_settings_path
    delete_path = destroy_pa_channel_organization_settings_path(channel)
    form_id = ActionView::RecordIdentifier.dom_id(channel, :delete_pa)

    get destination
    assert_select ".settings-pa-controls > button[type=button][form='#{form_id}'][data-pa-delete][aria-controls=pa-channel-delete-dialog] + .settings-pa-switch"
    assert_select ".settings-pa-controls > .settings-pa-switch + button[data-pa-edit]"
    assert_select "form##{form_id}[action='#{delete_path}'][hidden] > input[name=_method][value=delete]"
    assert_select "dialog#pa-channel-delete-dialog:not([open])[data-pa-delete-dialog]" do
      assert_select "[data-pa-delete-name]"
      assert_select "button[data-cancel-pa-delete][autofocus]", text: "ยกเลิก"
      assert_select "button[data-confirm-pa-delete]", text: "ยืนยันการลบ"
    end

    delete delete_path
    assert_response :see_other
    assert_redirected_to destination
    refute NotificationChannel.where(id: channel.id).exists?
    follow_redirect!
    assert_select "#settings-pa-channels .settings-pa-empty", text: "ยังไม่มีจุดกระจายเสียง"

    post create_pa_channel_organization_settings_path, params: { notification_channel: { name: "ช่องใหม่" } }
    assert_redirected_to destination
    assert_equal "smarttambon/#{@subdistrict.code}/6", NotificationChannel.for_organization(@admin.organization_key).find_by(name: "ช่องใหม่").target
  end

  test "PA deletion only finds PA channels in the signed-in organization" do
    sign_in @admin
    foreign = NotificationChannel.create!(organization_key: "pa-channel-other-test", name: "ช่องของตำบลอื่น",
      kind: "pa_mqtt", target: "smarttambon/#{@subdistrict.code}/5")
    line = NotificationChannel.create!(organization_key: @admin.organization_key, name: "กลุ่ม LINE",
      kind: "line", target: "C#{'1' * 32}")

    [foreign, line].each do |channel|
      delete destroy_pa_channel_organization_settings_path(channel)
      assert_response :not_found
      assert NotificationChannel.where(id: channel.id).exists?
    end
  end

  test "LIFF bootstrap initializes the organization app and permanent URL uses a secondary path" do
    setting = OrganizationSetting.for(@admin)
    setting.update!(citizen_line_enabled: true, citizen_line_login_channel_id: "login-123", citizen_line_liff_id: "liff-123")
    token = public_report_token(setting)

    assert_equal "https://liff.line.me/liff-123/report/#{token}", setting.citizen_liff_url(liff_public_incident_report_path(token:))
    payload = Rails.application.message_verifier(:public_incident_form).verify(token)
    assert_equal @admin.access_area.id.to_s, (payload["id"] || payload[:id]).to_s
    assert OrganizationSetting.for(@admin).citizen_liff_ready?
    get "#{liff_bootstrap_path}?liff.state=#{CGI.escape("/report/#{token}")}"

    assert_response :success
    assert_includes response.body, 'liff.init({ liffId: "liff-123" })'
  end


  private

  def public_report_token(setting)
    Rails.application.message_verifier(:public_incident_form).generate({
      scope: "access_area", id: @admin.access_area.id.to_s, version: setting.public_report_version,
      source_type: "citizen", source_name: "ประชาชน"
    })
  end

  def create_subdistrict
    factory = RGeo::Cartesian.preferred_factory(srid: 4326)
    points = [[100.0, 14.0], [100.1, 14.0], [100.1, 14.1], [100.0, 14.1], [100.0, 14.0]]
      .map { |longitude, latitude| factory.point(longitude, latitude) }
    boundary = factory.multi_polygon([factory.polygon(factory.linear_ring(points))])
    @province.subdistricts.create!(code: "990101", name_th: "ตำบลทดสอบ", boundary:)
  end
end
