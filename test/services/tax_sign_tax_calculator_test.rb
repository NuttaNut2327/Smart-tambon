require "test_helper"

class TaxSignTaxCalculatorTest < ActiveSupport::TestCase
  test "calculates each sign with the document rates and minimum" do
    signs = [
      { "kind" => "thai", "width_cm" => 150, "height_cm" => 200 },
      { "kind" => "mixed", "width_cm" => 300, "height_cm" => 450 },
      { "kind" => "foreign", "width_cm" => 10, "height_cm" => 10 }
    ]
    assert_equal 300, TaxSignTaxCalculator.for_sign(signs[0], tax_year: 2569)
    assert_equal 7020, TaxSignTaxCalculator.for_sign(signs[1], tax_year: 2569)
    assert_equal 200, TaxSignTaxCalculator.for_sign(signs[2], tax_year: 2569)
    assert_equal 7520, TaxSignTaxCalculator.total(signs, tax_year: 2569)
  end

  test "prorates a first year sign by quarter" do
    sign = { "kind" => "foreign", "width_cm" => 300, "height_cm" => 450,
      "installed_on" => "2026-07-01" }
    assert_equal 6750, TaxSignTaxCalculator.for_sign(sign, tax_year: 2569)
    assert_equal 13500, TaxSignTaxCalculator.for_sign(sign, tax_year: 2570)
  end
end
