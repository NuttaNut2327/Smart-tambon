class AgriculturalMarketPriceSync
  include Mongoid::Document
  include Mongoid::Timestamps

  field :year_th, type: Integer
  field :month, type: Integer
  field :record_count, type: Integer
  field :completed_at, type: Time

  index({ year_th: 1, month: 1 }, unique: true)

  validates :year_th, :month, presence: true
end
