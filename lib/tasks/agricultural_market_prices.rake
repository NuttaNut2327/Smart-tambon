namespace :agricultural_market_prices do
  desc "Save newly published NABC monthly national farmgate prices"
  task sync: :environment do
    AgriculturalMarketPriceSyncService.call
  end
end
