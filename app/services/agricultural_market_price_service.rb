class AgriculturalMarketPriceService
  SOURCE = "สำนักงานเศรษฐกิจการเกษตร กระทรวงเกษตรและสหกรณ์ (ราคาที่เกษตรกรขายได้ที่ไร่-นา เฉลี่ยระดับประเทศ รายเดือน)".freeze

  def self.for(crop, unit: nil)
    return if crop.blank?

    unit ||= AgriculturalProductCatalog.price_unit_for(crop) || "บาท/กก."
    return { unavailable_reason: "หน่วยราคาไม่รองรับ" } unless AgriculturalProductCatalog::PRICE_UNITS.include?(unit)

    earliest = (Date.current << 3).beginning_of_month
    rows = AgriculturalMarketPrice.national
      .where(year_th: (earliest.year + 543)..(Date.current.year + 543), unit: unit)
      .order_by(year_th: :desc, month: :desc)
      .select do |price|
        Date.new(price.year_th - 543, price.month, 1) >= earliest &&
          AgriculturalProductCatalog.matches?(crop, price.product_name)
      end
    latest_period = rows.map { |row| [row.year_th, row.month] }.max
    row = rows.select { |item| [item.year_th, item.month] == latest_period }.max_by(&:value) if latest_period

    return { unavailable_reason: "ยังไม่มีราคาสินค้าชนิดและหน่วยที่ตรงกันในฐานข้อมูล 3 เดือนล่าสุด" } unless row

    result = { price_baht_per_unit: row.value.to_f, price_unit: row.unit,
      date: "#{row.month}/#{row.year_th}", source: SOURCE, product: row.product_name }
    result[:price_baht_per_kg] = row.value.to_f if row.unit == "บาท/กก."
    result
  end
end
