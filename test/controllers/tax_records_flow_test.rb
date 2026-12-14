require "test_helper"
require "minitest/mock"
require "tempfile"

class TaxRecordsFlowTest < ActionDispatch::IntegrationTest
  setup do
    @province = Province.create!(code: "T97", name_th: "จังหวัดทดสอบภาษี")
    @subdistrict = @province.subdistricts.create!(code: "T9701", name_th: "ตำบลทดสอบภาษี")
    @admin = User.create!(username: "tax_test_admin", password: "Password123!",
      role: :subdistrict_admin, subdistrict: @subdistrict)
    sign_in @admin
  end

  teardown do
    TaxRecord.where(organization_key: @admin.organization_key).each { |record| TaxPhotoUploadService.purge!(record) }
    TaxRecord.where(organization_key: @admin.organization_key).delete_all
    TaxYearSetting.where(organization_key: @admin.organization_key).delete_all
    OrganizationSetting.where(organization_key: @admin.organization_key).delete_all
    [@admin, @subdistrict, @province].each { |record| record&.destroy }
  end

  test "staff can open list and create a sign tax case" do
    get tax_records_path
    assert_response :success
    assert_select "h1", text: /ภาษีป้าย/

    get new_tax_record_path
    assert_response :success

    post tax_records_path, params: { tax_record: {
      tax_year: 2569, tax_type: "sign", taxpayer_name: "ผู้ทดสอบ", taxpayer_phone: "0812345678",
      address: "หมู่ 1", sign_kind: "thai", sign_width_cm: 100, sign_height_cm: 50,
      sign_count: 1
    } }
    record = TaxRecord.where(organization_key: @admin.organization_key).first
    assert record
    assert_redirected_to tax_record_path(record)

    get tax_record_path(record)
    assert_response :success
    assert_includes response.body, record.reference_code
  end

  test "admin can set and extend payment period" do
    get edit_tax_year_setting_path(year: 2569, tax_type: "land")
    assert_response :success
    patch tax_year_setting_path(year: 2569, tax_type: "land"), params: {
      tax_year_setting: { payment_ends_on: "2026-04-01", extended_payment_ends_on: "2026-05-01" }
    }
    assert_redirected_to tax_records_path(year: 2569)
    assert_equal Date.new(2026, 5, 1), TaxYearSetting.where(organization_key: @admin.organization_key,
      tax_year: 2569, tax_type: "land").first.effective_payment_due_on
  end

  test "tax tabs keep sign and land records separate" do
    TaxRecord.create!(organization_key: @admin.organization_key, owner_user_id: @admin.id,
      tax_year: 2569, tax_type: "sign", taxpayer_name: "เจ้าของป้าย", taxpayer_phone: "0812345678",
      property_name: "ป้ายหน้าร้าน", address: "หมู่ 1", sign_kind: "thai",
      sign_width_cm: 100, sign_height_cm: 50, sign_count: 1)
    TaxRecord.create!(organization_key: @admin.organization_key, owner_user_id: @admin.id,
      tax_year: 2569, tax_type: "land", taxpayer_name: "เจ้าของที่ดิน", taxpayer_phone: "0812345678",
      property_name: "แปลงสวน", address: "หมู่ 2", land_use: "agricultural", land_area_sqw: 80)

    get tax_records_path(year: 2569, tax_type: "sign")
    assert_response :success
    assert_select ".tax-tab.active", text: /ภาษีป้าย/
    assert_includes response.body, "ป้ายหน้าร้าน"
    assert_not_includes response.body, "แปลงสวน"

    get tax_records_path(year: 2569, tax_type: "land")
    assert_response :success
    assert_select ".tax-tab.active", text: /ภาษีที่ดิน/
    assert_includes response.body, "แปลงสวน"
    assert_not_includes response.body, "ป้ายหน้าร้าน"
  end

  test "citizen LIFF form submits a pending case without setting an assessed amount" do
    setting = OrganizationSetting.for(@admin)
    setting.update!(citizen_line_enabled: true, citizen_line_login_channel_id: "123456789",
      citizen_line_liff_id: "123456789-test")
    token = Rails.application.message_verifier(:public_tax_form).generate({ organization_key: @admin.organization_key })

    get liff_bootstrap_path, params: { "liff.state" => "/tax/#{token}" }
    assert_response :success
    assert_includes response.body, liff_public_tax_form_path(token: token)

    get liff_public_tax_form_path(token: token)
    assert_response :success
    assert_select "h1", text: "ยื่นข้อมูลภาษี"

    Tempfile.create(["tax-land", ".png"]) do |file|
      file.binmode
      file.write(Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL/nwAAAABJRU5ErkJggg=="))
      file.flush
      upload = Rack::Test::UploadedFile.new(file.path, "image/png", original_filename: "land.png")
      CitizenLine::IdTokenVerifier.stub(:call, { "sub" => "U123", "name" => "ประชาชนทดสอบ" }) do
        post liff_public_tax_form_path(token: token), params: { line_id_token: "verified-token", tax_record: {
          tax_year: 2569, tax_type: "land", taxpayer_name: "ประชาชนทดสอบ",
          taxpayer_phone: "0812345678", address: "หมู่ 1", land_use: "residential",
          land_area_sqw: 50, photos: [upload]
        } }
      end
    end
    assert_response :success
    record = TaxRecord.where(organization_key: @admin.organization_key).first
    assert_equal "pending", record.review_status
    assert_nil record.assessed_amount
    assert_equal "U123", record.reporter_line_user_id
    assert_equal 1, record.photos.size
  end

  test "staff can attach, view, and remove a tax photo" do
    Tempfile.create(["tax-sign", ".png"]) do |file|
      file.binmode
      file.write(Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL/nwAAAABJRU5ErkJggg=="))
      file.flush
      upload = Rack::Test::UploadedFile.new(file.path, "image/png", original_filename: "sign.png")
      post tax_records_path, params: { tax_record: {
        tax_year: 2569, tax_type: "sign", taxpayer_name: "เจ้าของป้าย", taxpayer_phone: "0812345678",
        address: "หมู่ 1", sign_kind: "thai", sign_width_cm: 100,
        sign_height_cm: 50, sign_count: 1, photos: [upload]
      } }
    end
    record = TaxRecord.where(organization_key: @admin.organization_key).first
    assert record, response.body
    assert_equal 1, record.photos.size
    photo_id = record.photos.first.fetch("id")

    get tax_record_path(record)
    assert_response :success
    assert_includes response.body, photo_tax_record_path(record, photo_id)

    get photo_tax_record_path(record, photo_id)
    assert_response :success
    assert_equal "image/png", response.media_type

    patch tax_record_path(record), params: { tax_record: { remove_photo_ids: [photo_id] } }
    assert_redirected_to tax_record_path(record)
    assert_empty record.reload.photos
  end
end
