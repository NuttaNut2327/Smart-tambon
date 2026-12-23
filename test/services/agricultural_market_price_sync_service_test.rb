require "test_helper"
require "minitest/mock"

class AgriculturalMarketPriceSyncServiceTest < ActiveSupport::TestCase
  test "stores monthly national prices and skips an already saved month" do
    AgriculturalMarketPrice.delete_all
    AgriculturalMarketPriceSync.delete_all
    period = Date.current.prev_month
    row = { "product_name" => "มันสำปะหลังสดเชื้อแป้ง 25%", "province_code" => "TH00",
      "value" => "3.64", "unit" => "บาท/กก." }
    calls = 0
    AgriculturalMarketPriceSyncService.stub(:fetch_month, ->(_period, _token) { calls += 1; [row] }) do
      previous = ENV["NABC_API_TOKEN"]
      ENV["NABC_API_TOKEN"] = "test-api-token"
      begin
        AgriculturalMarketPriceSyncService.call
        first_calls = calls
        AgriculturalMarketPriceSyncService.call
        assert_equal first_calls, calls
      ensure
        ENV["NABC_API_TOKEN"] = previous
      end
    end
    saved = AgriculturalMarketPrice.find_by(year_th: period.year + 543, month: period.month)
    assert saved
    assert_equal 3.64, saved.price_baht_per_kg.to_f
  end
end
