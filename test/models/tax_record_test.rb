require "test_helper"

class TaxRecordTest < ActiveSupport::TestCase
  def test_sign_requires_dimensions_and_category
    record = base_record(tax_type: "sign")
    assert_not record.valid?
    record.assign_attributes(sign_kind: "thai", sign_width_cm: 100, sign_height_cm: 50, sign_count: 1)
    assert record.valid?, record.errors.full_messages.join(", ")
  end

  def test_land_requires_area_and_use
    record = base_record(tax_type: "land", land_use: "residential", land_area_sqw: 80)
    assert record.valid?, record.errors.full_messages.join(", ")
  end

  def test_extension_controls_overdue_status
    record = base_record(tax_type: "land", land_use: "residential", land_area_sqw: 80,
      review_status: "assessed", assessed_amount: 1_000)
    setting = TaxYearSetting.new(payment_ends_on: Date.new(2026, 1, 1),
      extended_payment_ends_on: Date.new(2026, 3, 1))
    assert_equal "รอชำระ", record.payment_status(setting, today: Date.new(2026, 2, 1))
    assert_equal "เกินกำหนด", record.payment_status(setting, today: Date.new(2026, 3, 2))
    record.paid_amount = 1_000
    assert_equal "ชำระครบ", record.payment_status(setting, today: Date.new(2026, 3, 2))
  end

  def test_year_schedule_takes_priority_over_an_old_per_record_due_date
    record = base_record(tax_type: "land", land_use: "residential", land_area_sqw: 80,
      due_on: Date.new(2026, 4, 1))
    setting = TaxYearSetting.new(payment_ends_on: Date.new(2026, 1, 1))
    assert_equal Date.new(2026, 1, 1), record.effective_due_on(setting)
    assert_nil record.effective_due_on(TaxYearSetting.new)
  end

  def test_legacy_global_extension_applies_to_an_old_per_record_due_date
    record = base_record(tax_type: "land", land_use: "residential", land_area_sqw: 80,
      due_on: Date.new(2026, 2, 1))
    setting = TaxYearSetting.new(payment_ends_on: Date.new(2026, 1, 1),
      extended_payment_ends_on: Date.new(2026, 3, 1))
    assert_equal Date.new(2026, 3, 1), record.effective_due_on(setting)
  end

  private

  def base_record(attributes = {})
    TaxRecord.new({ organization_key: "subdistrict:1", tax_year: 2569,
      taxpayer_name: "ทดสอบ", taxpayer_phone: "0812345678", address: "หมู่ 1" }.merge(attributes))
  end
end
