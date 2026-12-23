class DropLegacyAgriculturalMarketPrices < ActiveRecord::Migration[7.2]
  def up
    return unless table_exists?(:agricultural_market_prices)

    rows = connection.select_all("SELECT year_th, month, product_name, province_code, value, unit, price_baht_per_kg FROM agricultural_market_prices")
    rows.each do |row|
      price = AgriculturalMarketPrice.find_by(
        year_th: row["year_th"], month: row["month"],
        product_name: row["product_name"], province_code: row["province_code"]
      )
      raise "Agricultural price missing from MongoDB" unless price &&
        price.value == BigDecimal(row["value"].to_s) &&
        price.unit == row["unit"] &&
        price.price_baht_per_kg == (row["price_baht_per_kg"] && BigDecimal(row["price_baht_per_kg"].to_s))
    end

    drop_table :agricultural_market_prices
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Agricultural market prices now live in MongoDB"
  end
end
