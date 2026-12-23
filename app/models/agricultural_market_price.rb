class AgriculturalMarketPrice
  include Mongoid::Document
  include Mongoid::Timestamps

  field :year_th, type: Integer
  field :month, type: Integer
  field :product_name, type: String
  field :province_code, type: String
  field :value, type: BigDecimal
  field :unit, type: String
  field :price_baht_per_kg, type: BigDecimal

  index({ year_th: 1, month: 1, province_code: 1, product_name: 1 }, unique: true)

  validates :year_th, :month, :product_name, :province_code, :value, :unit, presence: true
  validates :month, inclusion: { in: 1..12 }

  scope :national, -> { where(province_code: "TH00") }

  def self.product_options
    national.only(:product_name, :unit, :year_th, :month).desc(:year_th, :month)
      .each_with_object({}) do |price, options|
        next unless AgriculturalProductCatalog::PRICE_UNITS.include?(price.unit)

        options[price.product_name] ||= price.unit
      end.sort.to_h
  end
end
