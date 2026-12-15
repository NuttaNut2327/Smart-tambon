class TaxSignTaxCalculator
  RATES = { "thai" => 5, "mixed" => 26, "foreign" => 50 }.freeze
  MINIMUM_PER_SIGN = 200

  def self.for_sign(sign, tax_year:)
    rate = RATES[sign["kind"]]
    width = BigDecimal(sign["width_cm"].to_s, exception: false)
    height = BigDecimal(sign["height_cm"].to_s, exception: false)
    return nil unless rate && width&.positive? && height&.positive?

    installed_on = Date.iso8601(sign["installed_on"].to_s) if sign["installed_on"].present?
    return nil if installed_on && installed_on.year + 543 > tax_year.to_i

    quarter_factor = installed_on && installed_on.year + 543 == tax_year.to_i ?
      BigDecimal((5 - ((installed_on.month - 1) / 3 + 1)).to_s) / 4 : 1
    raw = width * height / 500 * rate * quarter_factor
    [raw, BigDecimal(MINIMUM_PER_SIGN.to_s)].max.round(2)
  rescue Date::Error
    nil
  end

  def self.total(signs, tax_year:)
    amounts = signs.map { |sign| for_sign(sign, tax_year:) }
    return nil if amounts.any?(&:nil?)

    amounts.sum(0.to_d)
  end
end
