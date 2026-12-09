require "test_helper"
require "aws-sdk-s3"
require "minitest/mock"
require "tempfile"

class BroadcastIntrosTest < ActionDispatch::IntegrationTest
  MP3_HEADER = "ID3\x04\x00\x00\x00\x00\x00\x00".b.freeze

  setup do
    @province = Province.create!(code: "A98", name_th: "จังหวัดทดสอบเสียงเปิด")
    @subdistrict = @province.subdistricts.create!(code: "A9801", name_th: "ตำบลทดสอบเสียงเปิด")
    @admin = User.create!(username: "intro_admin", password: "Password123!", role: :subdistrict_admin, subdistrict: @subdistrict)
    @staff = User.create!(username: "intro_staff", password: "Password123!", role: :subdistrict_user, subdistrict: @subdistrict)
  end

  teardown do
    Broadcast.for_organization(@admin.organization_key).delete_all
    BroadcastProgram.for_organization(@admin.organization_key).delete_all
    BroadcastIntro.where(:organization_key.in => [@admin.organization_key, "intro-test-other"]).delete_all
    [@staff, @admin, @subdistrict, @province].each(&:destroy)
  end

  test "intro and outro use the same library and can be selected and cleared independently" do
    sign_in @admin
    client = Aws::S3::Client.new(stub_responses: true)
    Aws::S3::Client.stub(:new, client) do
      upload_audio(MP3_HEADER)
      assert_response :created
      upload_audio(MP3_HEADER, name: "เสียงปิดข่าวเช้า")
    end
    assert_response :created
    library = BroadcastIntro.for_organization(@admin.organization_key)
    intro = library.find_by(name: "เสียงเปิดข่าวเช้า")
    outro = library.find_by(name: "เสียงปิดข่าวเช้า")
    assert_equal broadcast_intro_path(outro), response.parsed_body["audio_url"]
    assert_equal %w[audio/mpeg audio/mpeg], client.api_requests.map { |request| request[:params][:content_type] }
    assert_equal MP3_HEADER.bytesize, intro.media["byte_size"]

    get new_broadcast_program_path
    assert_select ".broadcast-destination-group button[data-pa-audio-open]", text: "จัดการเสียงตามสาย"
    assert_select "dialog[data-pa-audio-dialog] select[data-pa-audio-choice] option[value='#{intro.id}']", text: intro.name, count: 2
    assert_select "dialog[data-pa-audio-dialog] select[data-pa-audio-choice] option[value='#{outro.id}']", text: outro.name, count: 2
    assert_select "form.settings-form > .settings-actions"
    assert_select "dialog[data-pa-audio-dialog] input[type=file]", 0
    assert_select "dialog[data-pa-audio-dialog] audio[controls]", 2
    assert_select "dialog[data-pa-audio-dialog] a[href='#{pa_channels_organization_settings_path(anchor: "settings-pa-audio-library")}']", 0

    post broadcast_programs_path, params: { broadcast_program: { name: "ข่าวเช้า", pa_intro_id: intro.id.to_s, pa_outro_id: outro.id.to_s } }
    assert_redirected_to broadcasts_path
    program = BroadcastProgram.for_organization(@admin.organization_key).first
    assert_equal intro.id.to_s, program.pa_intro_id
    assert_equal outro.id.to_s, program.pa_outro_id
    get edit_broadcast_program_path(program)
    assert_select "[data-pa-audio-current=pa_intro_id]", text: intro.name
    assert_select "[data-pa-audio-current=pa_outro_id]", text: outro.name
    assert_select "input#broadcast_program_pa_intro_id[value='#{intro.id}']"
    assert_select "input#broadcast_program_pa_outro_id[value='#{outro.id}']"

    broadcast = Broadcasts::Runner.queue(program, trigger: "manual", user: @admin)
    assert_equal intro.id.to_s, broadcast.pa_intro_id
    assert_equal outro.id.to_s, broadcast.pa_outro_id
    broadcast.set(status: "draft", pending_tasks: [])
    get broadcast_path(broadcast)
    assert_select "#broadcast-form input#broadcast_pa_intro_id[value='#{intro.id}']"
    assert_select "#broadcast-form input#broadcast_pa_outro_id[value='#{outro.id}']"
    assert_select "dialog[data-pa-audio-dialog]"
    assert_select "dialog[data-pa-audio-dialog] form", 0
    assert_select "dialog[data-pa-audio-dialog] a[href='#{pa_channels_organization_settings_path(anchor: "settings-pa-audio-library")}']", 0
    assert_select "dialog[data-pa-audio-dialog] input[type=file]", 0

    patch broadcast_path(broadcast), params: { broadcast: { pa_outro_id: "" } }
    assert_redirected_to broadcast_path(broadcast)
    assert_nil broadcast.reload.pa_outro_id
    assert_equal intro.id.to_s, broadcast.pa_intro_id
    assert_equal outro.id.to_s, program.reload.pa_outro_id

    sign_in @staff
    get broadcast_path(broadcast)
    assert_select "[data-pa-audio-current=pa_intro_id]", text: intro.name
    assert_select "[data-pa-audio-open]", 0
    patch broadcast_path(broadcast), params: { broadcast: { pa_outro_id: outro.id.to_s } }
    assert_nil broadcast.reload.pa_outro_id
    sign_in @admin

    [intro, outro].each do |clip|
      audio = Struct.new(:body).new(StringIO.new(MP3_HEADER))
      IncidentPhotoUploadService.stub(:download, audio) { get broadcast_intro_path(clip) }
      assert_response :success
      assert_equal "audio/mpeg", response.media_type
      assert_equal MP3_HEADER, response.body.b
    end

    patch broadcast_program_path(program), params: { broadcast_program: { pa_outro_id: "" } }
    assert_redirected_to broadcasts_path
    assert_nil program.reload.pa_outro_id
    assert_equal intro.id.to_s, program.pa_intro_id

    patch broadcast_program_path(program), params: { broadcast_program: { pa_intro_id: "" } }
    assert_nil program.reload.pa_intro_id
  end

  test "settings page uploads and lists reusable clips without setting a news selection" do
    sign_in @admin
    get pa_channels_organization_settings_path
    assert_response :success
    assert_select "#settings-pa-audio-library > header button[aria-controls=pa-audio-upload-dialog]", text: /เพิ่มไฟล์เสียง/
    assert_select "#settings-pa-audio-library > form", 0
    assert_select "dialog#pa-audio-upload-dialog:not([open]) form[action='#{broadcast_intros_path}'] input[type=file][required]"

    client = Aws::S3::Client.new(stub_responses: true)
    Aws::S3::Client.stub(:new, client) do
      upload_audio(MP3_HEADER, accept: "text/html")
    end
    assert_response :see_other
    assert_redirected_to pa_channels_organization_settings_path(anchor: "settings-pa-audio-library")
    follow_redirect!
    clip = BroadcastIntro.for_organization(@admin.organization_key).first
    assert_select "#settings-pa-audio-library [role=status]", text: "เพิ่มไฟล์เสียง #{clip.name} แล้ว"
    assert_select "dialog#pa-audio-upload-dialog[data-reopen-pa-audio]", 0
    assert_select "#settings-pa-audio-library .settings-pa-clip-list li" do
      assert_select "strong", text: clip.name
      assert_select "audio[controls][src='#{broadcast_intro_path(clip)}']"
    end
    assert_empty BroadcastProgram.for_organization(@admin.organization_key)

    get broadcast_intros_path(format: :json)
    assert_equal [clip.id.to_s], response.parsed_body.pluck("id")

    upload_audio("not an audio file", name: "คลิปที่ต้องเลือกใหม่", accept: "text/html")
    assert_redirected_to pa_channels_organization_settings_path(anchor: "settings-pa-audio-library")
    follow_redirect!
    assert_select "dialog#pa-audio-upload-dialog[data-reopen-pa-audio]" do
      assert_select "[role=alert]", text: /MP3/
      assert_select "input[name='broadcast_intro[name]'][value='คลิปที่ต้องเลือกใหม่']"
    end
  end

  test "invalid MP3 content is rejected before it reaches storage" do
    sign_in @admin
    upload_audio("not an audio file")
    assert_response :unprocessable_entity
    assert_match(/MP3/, response.parsed_body["error"])
    assert_empty BroadcastIntro.for_organization(@admin.organization_key)
  end

  test "deleting a clip removes it from the library and picker but keeps issued links playable" do
    clip = BroadcastIntro.create!(organization_key: @admin.organization_key, name: "เสียงที่ไม่ได้เลือกใช้",
                                  media: { "key" => "broadcast-intros/retired.mp3", "content_type" => "audio/mpeg" })
    public_url = Broadcasts::Media.stub(:base_url, "https://tambon.test") { Broadcasts::Media.public_pa_clip_urls(intro: clip)[:intro] }
    sign_in @admin

    get pa_channels_organization_settings_path
    assert_select "#settings-pa-audio-library form[action='#{broadcast_intro_path(clip)}']" do
      assert_select "input[name=_method][value=delete]"
      assert_select "button[type=button][data-pa-delete][aria-controls=pa-audio-delete-dialog]" do
        assert_select ".material-symbols-outlined[aria-hidden=true]", text: "delete"
        assert_select "span + span", text: "ลบ"
      end
    end
    assert_select "dialog#pa-audio-delete-dialog:not([open])" do
      assert_select "[data-pa-delete-name]"
      assert_select "button[data-cancel-pa-delete][autofocus]", text: "ยกเลิก"
      assert_select "button[data-confirm-pa-delete]", text: "ยืนยันการลบ"
    end
    delete broadcast_intro_path(clip)
    assert_redirected_to pa_channels_organization_settings_path(anchor: "settings-pa-audio-library")
    assert clip.reload.removed_at.present?
    follow_redirect!
    assert_select "#settings-pa-audio-library [role=status]", text: /ลบไฟล์เสียง/
    assert_select "#settings-pa-audio-library .settings-pa-clip-list li", 0

    get broadcast_intros_path(format: :json)
    assert_equal [], response.parsed_body
    get new_broadcast_program_path
    assert_select "[data-pa-audio-choice] option[value='#{clip.id}']", 0
    post broadcast_programs_path, params: { broadcast_program: { name: "ข่าวเช้า", pa_intro_id: clip.id.to_s } }
    assert_response :unprocessable_entity

    sign_out @admin
    audio = Struct.new(:body).new(StringIO.new(MP3_HEADER))
    IncidentPhotoUploadService.stub(:download, audio) { get URI.parse(public_url).path }
    assert_response :success
    assert_equal "audio/mpeg", response.media_type
  end

  test "deleting a clip is blocked by either a programme or news that still selects it" do
    org = @admin.organization_key
    clip = BroadcastIntro.create!(organization_key: org, name: "เสียงที่กำลังใช้", media: { "key" => "in-use.mp3" })
    program = BroadcastProgram.create!(organization_key: org, name: "ข่าวเช้า", pa_intro_id: clip.id.to_s)
    news = Broadcast.create!(organization_key: org, title: "ข่าววันนี้", status: "draft", pa_outro_id: clip.id.to_s)
    sign_in @admin

    delete broadcast_intro_path(clip)
    assert_redirected_to pa_channels_organization_settings_path(anchor: "settings-pa-audio-library")
    follow_redirect!
    assert_select "#settings-pa-audio-library [role=alert]", text: /เปลี่ยนเสียงที่เลือกก่อนลบ/
    assert_nil clip.reload.removed_at

    program.update!(pa_intro_id: nil)
    delete broadcast_intro_path(clip)
    assert_nil clip.reload.removed_at

    news.update!(pa_outro_id: nil)
    delete broadcast_intro_path(clip)
    assert clip.reload.removed_at.present?
  end

  test "PA media links play without login and expire" do
    clip = BroadcastIntro.create!(organization_key: @admin.organization_key, name: "เสียงเปิด",
                                  media: { "key" => "broadcast-intros/test.mp3", "content_type" => "audio/mpeg" })
    url = Broadcasts::Media.stub(:base_url, "https://tambon.test") { Broadcasts::Media.public_pa_clip_urls(intro: clip)[:intro] }
    uri = URI.parse(url)
    assert_equal "tambon.test", uri.host
    audio = Struct.new(:body).new(StringIO.new(MP3_HEADER))
    IncidentPhotoUploadService.stub(:download, audio) { get uri.path }
    assert_response :success
    assert_equal "audio/mpeg", response.media_type
    assert_equal MP3_HEADER, response.body.b
    assert_includes response.headers["Cache-Control"], "no-store"

    travel Broadcasts::Media::LINK_TTL + 1.second do
      get uri.path
      assert_response :not_found
    end
  end

  test "other organisations and regular staff cannot manage or fetch intros" do
    intro = BroadcastIntro.create!(organization_key: "intro-test-other", name: "เสียงของอีก อบต.",
                                  media: { "key" => "unused", "content_type" => "audio/mpeg" })
    sign_in @admin
    get broadcast_intro_path(intro)
    assert_response :not_found
    delete broadcast_intro_path(intro)
    assert_response :not_found
    assert_nil intro.reload.removed_at
    get broadcast_intros_path(format: :json)
    assert_equal [], response.parsed_body
    %i[pa_intro_id pa_outro_id].each do |field|
      post broadcast_programs_path, params: { broadcast_program: { name: "ข่าวเช้า", field => intro.id.to_s } }
      assert_response :unprocessable_entity
      assert_empty BroadcastProgram.for_organization(@admin.organization_key)
      assert_select "dialog option[value='#{intro.id}']", 0
    end

    sign_in @staff
    get broadcast_intros_path(format: :json)
    assert_response :forbidden
    delete broadcast_intro_path(intro)
    assert_response :forbidden
    upload_audio(MP3_HEADER)
    assert_response :forbidden
  end

  private

  def upload_audio(data, name: "เสียงเปิดข่าวเช้า", accept: "application/json")
    Tempfile.create(["test-intro", ".mp3"]) do |file|
      file.binmode
      file.write(data)
      file.flush
      post broadcast_intros_path, params: { broadcast_intro: { name:,
                                  audio: Rack::Test::UploadedFile.new(file.path, "audio/mpeg", true) } },
                                  headers: { Accept: accept }
    end
  end
end
