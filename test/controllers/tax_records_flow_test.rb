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
    assert_redirected_to tax_records_path(new: 1)
    get tax_records_path(new: 1)
    assert_response :success
    assert_select "[data-tax-entry-dialog][data-auto-open='true']", 1
    assert_select "[data-tax-entry-dialog] [data-tax-sign-item]", 1

    post tax_records_path, params: { tax_record: {
      tax_year: 2569, tax_type: "sign", taxpayer_name: "ผู้ทดสอบ", taxpayer_phone: "0812345678",
      address: "หมู่ 1", sign_kind: "thai", sign_width_cm: 100, sign_height_cm: 50,
      sign_count: 1
    } }
    assert_response :redirect
    record = TaxRecord.where(organization_key: @admin.organization_key).first
    assert record
    assert_redirected_to tax_record_path(record)

    get tax_record_path(record)
    assert_response :success
    assert_includes response.body, record.reference_code
  end

  test "staff can save separate details for multiple signs" do
    post tax_records_path, params: { tax_record: {
      tax_year: 2569, tax_type: "sign", taxpayer_name: "เจ้าของป้าย",
      taxpayer_phone: "0812345678", address: "หมู่ 1", assessed_amount: 9999,
      sign_items: {
        "one" => { id: "one", kind: "thai", width_cm: 100, height_cm: 50, installed_on: "2026-04-01" },
        "two" => { id: "two", kind: "mixed", width_cm: 80, height_cm: 40 }
      }
    } }
    assert_response :redirect
    record = TaxRecord.where(organization_key: @admin.organization_key).first
    assert_redirected_to tax_record_path(record)
    assert_equal 2, record.sign_items.size
    assert_equal %w[thai mixed], record.sign_items.map { |item| item["kind"] }
    assert_equal 2, record.sign_count
    assert_equal 400, record.assessed_amount
    get tax_record_path(record)
    assert_response :success
    assert_select ".tax-sign-detail-list .tax-sign-item", 2
    get edit_tax_record_path(record)
    assert_response :success
    assert_select "[data-tax-sign-item]", 2
  end

  test "invalid tax submission keeps the form open in the modal" do
    post tax_records_path, params: { tax_record: {
      tax_year: 2569, tax_type: "land", taxpayer_name: "ผู้เสียภาษี",
      taxpayer_phone: "0812345678", address: "หมู่ 1"
    } }
    assert_response :unprocessable_entity
    assert_select "[data-tax-entry-dialog][data-auto-open='true']", 1
    assert_select "[data-tax-entry-dialog] .tax-message.error", 1
    assert_select "[data-tax-entry-dialog] select#tax_record_tax_type option[selected][value='land']", 1
  end

  test "tax list shows ten records per page while keeping all map points" do
    11.times do |number|
      TaxRecord.create!(organization_key: @admin.organization_key, owner_user_id: @admin.id,
        tax_year: 2569, tax_type: "sign", taxpayer_name: "ผู้ทดสอบ #{number}",
        taxpayer_phone: "0812345678", address: "หมู่ 1", property_name: "ป้าย #{number}",
        sign_kind: "thai", sign_width_cm: 100, sign_height_cm: 50, sign_count: 1,
        latitude: 18.0, longitude: 100.0)
    end

    get tax_records_path(year: 2569, tax_type: "sign")
    assert_response :success
    assert_select ".tax-record-table tbody tr", 10
    assert_select ".tax-pagination", text: /1–10 จาก 11 รายการ/
    assert_select ".tax-map-count", text: /11 จุด/

    get tax_records_path(year: 2569, tax_type: "sign", page: 2)
    assert_response :success
    assert_select ".tax-record-table tbody tr", 1
    assert_select ".tax-pagination", text: /11–11 จาก 11 รายการ/
    assert_select ".tax-map-count", text: /11 จุด/
  end

  test "admin can change the payment deadline for paid and unpaid records with a reason" do
    paid = TaxRecord.create!(organization_key: @admin.organization_key, owner_user_id: @admin.id,
      tax_year: 2569, tax_type: "land", taxpayer_name: "ชำระแล้ว", taxpayer_phone: "0812345678",
      address: "หมู่ 1", land_use: "residential", land_area_sqw: 80,
      review_status: "assessed", assessed_amount: 1000, paid_amount: 1000,
      paid_on: Date.new(2026, 3, 1), due_on: Date.new(2026, 3, 31))
    unpaid = TaxRecord.create!(organization_key: @admin.organization_key, owner_user_id: @admin.id,
      tax_year: 2569, tax_type: "land", taxpayer_name: "ยังไม่ชำระ", taxpayer_phone: "0812345678",
      address: "หมู่ 2", land_use: "residential", land_area_sqw: 80,
      review_status: "assessed", assessed_amount: 1000, due_on: Date.new(2026, 3, 31))

    get edit_tax_year_setting_path(year: 2569, tax_type: "land")
    assert_redirected_to tax_records_path(year: 2569, tax_type: "land", schedule: "edit")
    patch tax_year_setting_path(year: 2569, tax_type: "land"), params: {
      tax_year_setting: { payment_ends_on: "2026-05-01", change_reason: "ขยายเวลาตามประกาศ" }
    }
    assert_redirected_to tax_records_path(year: 2569, tax_type: "land")
    saved = TaxYearSetting.where(organization_key: @admin.organization_key,
      tax_year: 2569, tax_type: "land").first
    assert_equal Date.new(2026, 5, 1), saved.effective_payment_due_on
    assert_equal saved.effective_payment_due_on, paid.reload.effective_due_on(saved)
    assert_equal saved.effective_payment_due_on, unpaid.reload.effective_due_on(saved)
    assert_equal Date.new(2026, 3, 1), paid.paid_on
    assert_equal 1000, paid.paid_amount
    assert_equal 1, saved.revision_history.size
    assert_equal @admin.id, saved.revision_history.first["changed_by_user_id"]
    assert_equal "ขยายเวลาตามประกาศ", saved.revision_history.first["reason"]

    get tax_records_path(year: 2569, tax_type: "land")
    assert_response :success
    assert_select "[data-tax-schedule-dialog] [data-tax-schedule-panel='history']", 1
    assert_includes response.body, "ขยายเวลาตามประกาศ"
    assert_select "input[name='tax_year_setting[extended_payment_ends_on]']", 0
  end

  test "first schedule creation needs no reason and later changes do" do
    get tax_records_path(year: 2569, tax_type: "sign")
    assert_response :success
    assert_select "[data-tax-schedule-open='edit']", text: /สร้างกำหนดการ/
    assert_select "[data-tax-schedule-reason]", 0

    patch tax_year_setting_path(year: 2569, tax_type: "sign"), params: {
      tax_year_setting: { filing_starts_on: "2026-01-01", filing_ends_on: "2026-01-31" }
    }
    assert_redirected_to tax_records_path(year: 2569, tax_type: "sign")
    setting = TaxYearSetting.where(organization_key: @admin.organization_key,
      tax_year: 2569, tax_type: "sign").first
    assert_equal Date.new(2026, 1, 31), setting.filing_ends_on
    assert_equal "created", setting.revision_history.first["action"]
    assert setting.revision_history.first["reason"].blank?

    get tax_records_path(year: 2569, tax_type: "sign")
    assert_response :success
    assert_select "[data-tax-schedule-open='edit']", text: /แก้ไขกำหนดการ/
    assert_select "[data-tax-schedule-reason][hidden]", 1

    patch tax_year_setting_path(year: 2569, tax_type: "sign"), params: {
      tax_year_setting: { filing_starts_on: "2026-01-01", filing_ends_on: "2026-02-28" }
    }
    assert_redirected_to tax_records_path(year: 2569, tax_type: "sign", schedule: "edit")
    assert_equal Date.new(2026, 1, 31), setting.reload.filing_ends_on
    assert_equal 1, setting.revision_history.size
  end

  test "invalid schedule dates return to the edit modal without saving" do
    patch tax_year_setting_path(year: 2569, tax_type: "sign"), params: {
      tax_year_setting: { filing_starts_on: "2026-06-01", filing_ends_on: "2026-05-01", change_reason: "ปรับช่วงรับแบบ" }
    }
    assert_redirected_to tax_records_path(year: 2569, tax_type: "sign", schedule: "edit")
    follow_redirect!
    assert_select "[data-tax-schedule-dialog][data-auto-open='true']"
    assert_select ".tax-message.error", text: /วันเริ่ม/
    assert_nil TaxYearSetting.where(organization_key: @admin.organization_key,
      tax_year: 2569, tax_type: "sign").first
  end

  test "schedule changes require a reason and preserve a legacy extension until saved" do
    setting = TaxYearSetting.create!(organization_key: @admin.organization_key,
      tax_year: 2569, tax_type: "sign", payment_ends_on: Date.new(2026, 3, 31),
      extended_payment_ends_on: Date.new(2026, 4, 30))

    get tax_records_path(year: 2569, tax_type: "sign")
    assert_select "input[name='tax_year_setting[payment_ends_on]'][value='2026-04-30']"

    patch tax_year_setting_path(year: 2569, tax_type: "sign"), params: {
      tax_year_setting: { payment_ends_on: "2026-05-31" }
    }
    assert_redirected_to tax_records_path(year: 2569, tax_type: "sign", schedule: "edit")
    assert_equal Date.new(2026, 4, 30), setting.reload.effective_payment_due_on
    assert_empty setting.revision_history

    patch tax_year_setting_path(year: 2569, tax_type: "sign"), params: {
      tax_year_setting: { payment_ends_on: "2026-05-31", change_reason: "ขยายเวลารับชำระ" }
    }
    assert_redirected_to tax_records_path(year: 2569, tax_type: "sign")
    assert_equal Date.new(2026, 5, 31), setting.reload.effective_payment_due_on
    assert_nil setting.extended_payment_ends_on
    assert_equal [Date.new(2026, 4, 30), Date.new(2026, 5, 31)],
      setting.revision_history.last.dig("changes", "payment_ends_on")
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
