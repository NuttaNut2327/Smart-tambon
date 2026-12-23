require "net/http"

class AgriculturalMarketPriceSyncService
  ENDPOINT = "https://agriapi.nabc.go.th/api/monthly-prices/year-month".freeze
  MAX_PAGES = 20

  def self.call
    token = ENV["NABC_API_TOKEN"].to_s.strip
    raise "NABC_API_TOKEN is not configured" if token.blank?

    # Monthly averages are commonly published after the month ends. Retry missing
    # months daily, but never fetch a month again after it has been saved.
    (1..3).each do |months_ago|
      period = Date.current << months_ago
      next if AgriculturalMarketPriceSync.exists?(year_th: period.year + 543, month: period.month)

      rows = fetch_month(period, token)
      next if rows.empty?

      rows.each do |item|
        name = item["product_name"].to_s.strip
        code = item["province_code"].to_s.strip
        next if name.blank? || code != "TH00"

        value = BigDecimal(item["value"].to_s, exception: false)
        next unless value&.positive?

        unit = item["unit"].to_s.strip
        price = case unit.delete(" ")
                when "บาท/กก." then value
                when "บาท/ตัน" then value / 1_000
                end
        record = AgriculturalMarketPrice.find_or_initialize_by(
          year_th: period.year + 543, month: period.month, province_code: code, product_name: name
        )
        record.assign_attributes(value: value, unit: unit, price_baht_per_kg: price)
        record.save!
      end
      count = AgriculturalMarketPrice.where(year_th: period.year + 543, month: period.month).count
      next if count.zero?

      AgriculturalMarketPriceSync.create!(year_th: period.year + 543, month: period.month,
        record_count: count, completed_at: Time.current)
    end
  end

  def self.fetch_month(period, token)
    rows = []
    (1..MAX_PAGES).each do |page|
      uri = URI(ENDPOINT)
      uri.query = URI.encode_www_form(year_th: period.year + 543, month: period.month, page: page)
      request = Net::HTTP::Get.new(uri)
      request["X-API-Token"] = token
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 3, read_timeout: 15) { |http| http.request(request) }
      raise "NABC monthly price request failed (HTTP #{response.code})" unless response.is_a?(Net::HTTPSuccess)

      payload = JSON.parse(response.body)
      page_rows = payload["data"]
      raise "NABC monthly price response has no data array" unless page_rows.is_a?(Array)

      rows.concat(page_rows)
      pagination = payload["pagination"] || payload["meta"] || {}
      total_pages = pagination["total_pages"] || pagination["last_page"]
      return rows if page_rows.empty? || (total_pages && page >= total_pages.to_i)
    end
    raise "NABC monthly price response exceeded #{MAX_PAGES} pages"
  end
end
