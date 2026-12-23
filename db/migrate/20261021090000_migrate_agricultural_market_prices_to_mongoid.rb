class MigrateAgriculturalMarketPricesToMongoid < ActiveRecord::Migration[7.2]
  def up
    return unless table_exists?(:agricultural_market_prices)

    rows = connection.select_all("SELECT year_th, month, product_name, province_code, value, unit, price_baht_per_kg FROM agricultural_market_prices")
    rows.each do |row|
      price = AgriculturalMarketPrice.find_or_initialize_by(
        year_th: row["year_th"], month: row["month"],
        product_name: row["product_name"], province_code: row["province_code"]
      )
      price.assign_attributes(value: row["value"], unit: row["unit"], price_baht_per_kg: row["price_baht_per_kg"])
      price.save!
    end

    rows.group_by { |row| [row["year_th"], row["month"]] }.each_key do |year_th, month|
      sync = AgriculturalMarketPriceSync.find_or_initialize_by(year_th: year_th, month: month)
      sync.assign_attributes(record_count: AgriculturalMarketPrice.where(year_th: year_th, month: month).count,
        completed_at: Time.current)
      sync.save!
    end

    rows.each do |row|
      price = AgriculturalMarketPrice.find_by(
        year_th: row["year_th"], month: row["month"],
        product_name: row["product_name"], province_code: row["province_code"]
      )
      raise "Agricultural price migration verification failed" unless price &&
        price.value == BigDecimal(row["value"].to_s) &&
        price.price_baht_per_kg == (row["price_baht_per_kg"] && BigDecimal(row["price_baht_per_kg"].to_s))
    end
  end

  def down
    # Retain the MongoDB copy and the PostgreSQL source for safe rollback.
  end
end
