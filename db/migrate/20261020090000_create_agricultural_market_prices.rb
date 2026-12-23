class CreateAgriculturalMarketPrices < ActiveRecord::Migration[7.2]
  def change
    create_table :agricultural_market_prices do |t|
      t.integer :year_th, null: false
      t.integer :month, null: false
      t.string :product_name, null: false
      t.string :province_code, null: false
      t.decimal :value, precision: 14, scale: 4, null: false
      t.string :unit, null: false
      t.decimal :price_baht_per_kg, precision: 14, scale: 4
      t.timestamps
    end

    add_index :agricultural_market_prices, [:year_th, :month, :province_code, :product_name],
      unique: true, name: "index_agricultural_market_prices_on_period_and_product"
  end
end
