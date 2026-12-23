class CropImpactAssessmentService
  def initialize(user:, geometry:, on: Date.current)
    @user = user
    @geometry = geometry
    @on = on
  end

  def call
    return empty_result unless @geometry.is_a?(Hash) && %w[Polygon MultiPolygon].include?(@geometry["type"])

    rows = CropPlot.visible_to(@user).where(:geometry.ne => nil).filter_map do |plot|
      clipped = CropPlotGeometryService.overlap(plot.geometry, @geometry)
      next unless clipped && clipped[:area_rai].positive?

      activities = Array(plot.farm_activities).each_with_index.map do |activity, index|
        activity.merge("id" => activity["id"].presence || "legacy-#{index}")
      end
      activities = [{ "id" => nil, "kind" => nil, "category" => nil, "production_mode" => "seasonal" }] if activities.empty?
      valuations = activities.map { |activity| assess_activity(plot, activity, activities.size, clipped[:area_rai]) }
      values = valuations.filter_map { |item| item[:estimated_full_loss_baht] }
      first = valuations.first
      { id: plot.id.to_s, code: plot.display_code, village: plot.village,
        crop: valuations.map { |item| item[:activity_kind] }.compact.uniq.join(", ").presence || first[:crop],
        geometry: clipped[:geometry], area_rai: clipped[:area_rai].round(2), plot_area_rai: plot.area_rai,
        activities: valuations, estimated_full_loss_baht: values.any? ? values.sum.round(2) : nil,
        missing_for_valuation: valuations.flat_map { |item| item[:missing_for_valuation] }.uniq,
        price_unavailable_reason: valuations.filter_map { |item| item[:price_unavailable_reason] }.uniq.join("; ").presence }
    end

    { plot_count: rows.size, affected_area_rai: rows.sum { |row| row[:area_rai] }.round(2),
      valued_plot_count: rows.count { |row| row[:estimated_full_loss_baht] },
      estimated_full_loss_baht: rows.sum { |row| row[:estimated_full_loss_baht].to_f }.round(2),
      plots: rows.sort_by { |row| -row[:area_rai] } }
  end

  private

  def empty_result
    { plot_count: 0, affected_area_rai: 0, valued_plot_count: 0, estimated_full_loss_baht: 0, plots: [] }
  end

  def assess_activity(plot, activity, activity_count, overlap)
    animal = AgriculturalActivityCatalog.animal_category?(activity["category"])
    cycle = active_cycle(plot, activity, activity_count, animal)
    product = cycle&.dig("crop")
    price_unit = cycle&.dig("price_unit").presence || AgriculturalProductCatalog.price_unit_for(product) || "บาท/กก."
    animal ||= cycle&.dig("yield_unit") == "ตัว/แปลง" || price_unit == "บาท/ตัว"
    yield_unit = cycle&.dig("yield_unit").presence || AgriculturalProductCatalog.yield_unit_for(price_unit, animal: animal) || "กก./ไร่"
    expected_yield = positive_number(cycle&.dig("expected_yield") || cycle&.dig("expected_yield_kg_per_rai"))
    manual_price = positive_number(cycle&.dig("reference_price") || cycle&.dig("reference_price_baht_per_kg"))
    market = product.present? && expected_yield ? AgriculturalMarketPriceService.for(product, unit: price_unit) : nil
    price = market&.dig(:price_baht_per_unit) || manual_price
    plot_area = positive_number(plot.area_rai) || positive_number(CropPlotGeometryService.overlap_rai(plot.geometry, plot.geometry))
    activity_area = area_rai(activity)
    activity_area = plot_area if activity_area.nil? && activity_count == 1
    exposed_area = plot_area && activity_area ? overlap * [activity_area / plot_area, 1].min : nil
    quantity = if animal
      plot_area && expected_yield ? expected_yield * overlap / plot_area : nil
    else
      exposed_area && expected_yield ? exposed_area * expected_yield : nil
    end
    missing = []
    missing << "ข้อมูลผลผลิตที่ครอบคลุมวันที่ประเมิน" unless cycle
    missing << "พื้นที่ของกิจกรรม #{activity['kind']}" if cycle && !animal && !activity_area
    missing << "ผลผลิตคาดการณ์ (#{yield_unit})" if cycle && !expected_yield
    missing << "ราคา (#{price_unit}) หรือสินค้าที่ตรงกับข้อมูลราคา" if cycle && !price
    missing << "พื้นที่แปลงจากแผนที่" if cycle && !plot_area
    { activity_id: activity["id"], activity_kind: activity["kind"], production_mode: activity["production_mode"],
      crop: product, area_rai: exposed_area&.round(2), expected_yield: expected_yield,
      yield_basis: case activity["production_mode"]
      when "continuous", "ongoing" then "ต่อปี"
      when "inventory" then "ณ วันที่สำรวจ"
      when "batch" then "ต่อรุ่น"
      else "ต่อรอบ"
      end,
      yield_unit: yield_unit, price_baht_per_unit: price, price_unit: price_unit,
      matched_price_product: market&.dig(:product),
      price_source: market&.dig(:source) || (price && manual_price ? "ราคาที่เจ้าหน้าที่ระบุ" : nil),
      price_date: market&.dig(:date),
      estimated_full_loss_baht: price && quantity ? (quantity * price).round(2) : nil,
      price_unavailable_reason: market&.dig(:unavailable_reason), missing_for_valuation: missing,
      allocation_note: (animal || activity_count > 1 || (plot_area && activity_area && activity_area < plot_area)) ?
        "ประมาณพื้นที่หรือจำนวนที่เสี่ยงตามสัดส่วนพื้นที่แปลง" : nil }
  end

  def active_cycle(plot, activity, activity_count, animal)
    return if activity["ended_on"].present? && Date.iso8601(activity["ended_on"]) < @on

    Array(plot.crop_cycles).select do |cycle|
      linked = cycle["activity_id"] == activity["id"] || (cycle["activity_id"].blank? && activity_count == 1)
      linked && cycle_active_on?(cycle, activity["production_mode"], animal)
    end.max_by { |cycle| cycle["planted_on"].to_s }
  rescue Date::Error
    nil
  end

  def cycle_active_on?(cycle, activity_mode, animal)
    started = Date.iso8601(cycle["planted_on"].to_s)
    ending = Date.iso8601(cycle["expected_harvest_on"].to_s) if cycle["expected_harvest_on"].present?
    mode = activity_mode.presence || cycle["production_mode"].presence || "seasonal"
    return false if cycle["status"] == "harvested" && mode != "recurring"
    return false if animal && %w[ongoing inventory].include?(mode) && started < @on.prev_year
    return recurring_window?(started, ending) if mode == "recurring" && ending && started <= @on

    started <= @on && (!ending || @on <= ending)
  rescue Date::Error
    false
  end

  def recurring_window?(started, ending)
    [@on.year - 1, @on.year].any? do |year|
      from = started.change(year: year)
      crosses_year = ending.month < started.month || (ending.month == started.month && ending.day < started.day)
      to = ending.change(year: year + (crosses_year ? 1 : 0))
      from <= @on && @on <= to
    rescue Date::Error
      false
    end
  end

  def area_rai(activity)
    rai = positive_number(activity["area_rai"]) || 0
    ngan = positive_number(activity["area_ngan"]) || 0
    wah = positive_number(activity["area_wah"]) || 0
    area = rai + ngan / 4.0 + wah / 400.0
    area.positive? ? area : nil
  end

  def positive_number(value)
    number = Float(value, exception: false)
    number if number&.positive?
  end
end
