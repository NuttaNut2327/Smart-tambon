require "test_helper"

class AgriculturalMarketPriceServiceTest < ActiveSupport::TestCase
  test "reads the latest monthly farmgate price from the database" do
    AgriculturalMarketPrice.delete_all
    period = Date.current.prev_month
    AgriculturalMarketPrice.create!(year_th: period.year + 543, month: period.month,
      product_name: "มันสำปะหลังสดเชื้อแป้ง 25%", province_code: "TH00",
      value: 3.64, unit: "บาท/กก.", price_baht_per_kg: 3.64)

    result = AgriculturalMarketPriceService.for("มันสำปะหลัง")
    assert_equal 3.64, result[:price_baht_per_kg]
    assert_equal "#{period.month}/#{period.year + 543}", result[:date]
    assert_includes result[:source], "สำนักงานเศรษฐกิจการเกษตร กระทรวงเกษตรและสหกรณ์"
  end

  test "reports missing local price without making an API request" do
    AgriculturalMarketPrice.delete_all
    assert_match(/ฐานข้อมูล/, AgriculturalMarketPriceService.for("สินค้าที่ไม่มีราคา")[:unavailable_reason])
  end

  test "chooses the highest matching price in the latest month with the same unit" do
    AgriculturalMarketPrice.delete_all
    period = Date.current.prev_month
    older = period.prev_month
    [
      [period, "ข้าวเปลือกเจ้า ความชื้น 15", 9_000, "บาท/ตัน"],
      [period, "ข้าวเปลือกเจ้าหอมมะลิ ความชื้น 15", 15_000, "บาท/ตัน"],
      [period, "ข้าวโพดเลี้ยงสัตว์เมล็ด", 40, "บาท/กก."],
      [older, "ข้าวเปลือกเจ้า ความชื้น 15", 20_000, "บาท/ตัน"]
    ].each do |month, name, value, unit|
      AgriculturalMarketPrice.create!(year_th: month.year + 543, month: month.month,
        product_name: name, province_code: "TH00", value: value, unit: unit)
    end

    result = AgriculturalMarketPriceService.for("ข้าวเปลือก", unit: "บาท/ตัน")
    assert_equal 15_000, result[:price_baht_per_unit]
    assert_equal "บาท/ตัน", result[:price_unit]
    assert_equal "ข้าวเปลือกเจ้าหอมมะลิ ความชื้น 15", result[:product]
  end
end
