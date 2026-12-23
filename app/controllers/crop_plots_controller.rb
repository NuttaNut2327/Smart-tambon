require "base64"

class CropPlotsController < ApplicationController
  before_action :load_plot, only: %i[edit update destroy add_crop_cycle update_crop_cycle destroy_crop_cycle photo]

  def index
    @price_products = AgriculturalMarketPrice.product_options
    @plots = CropPlot.visible_to(current_user).desc(:updated_at).to_a
    @crop = params[:crop].to_s.strip.first(80)
    @village = params[:village].to_s.strip.first(80)
    @plots.select! { |plot| plot.farm_activities.any? { |activity| activity["kind"] == @crop } ||
      (plot.farm_activities.empty? && plot.current_cycle&.dig("crop") == @crop) } if @crop.present?
    @plots.select! { |plot| plot.village == @village } if @village.present?
    @crop_options = CropPlot.visible_to(current_user).to_a.flat_map do |plot|
      plot.farm_activities.any? ? plot.farm_activities.filter_map { |activity| activity["kind"] } : [plot.current_cycle&.dig("crop")]
    end.compact.uniq.sort
    @village_options = village_options
    @boundary = current_user.access_area&.as_geojson || current_user.subdistrict&.as_geojson
  end

  def new
    @plot = CropPlot.new
    prepare_form
  end

  def edit
    prepare_form
  end

  def create
    attributes = plot_attributes
    @plot = CropPlot.new(attributes.merge(
      organization_key: current_user.organization_key, owner_user_id: current_user.id,
      subdistrict_id: current_user.subdistrict_id
    ))
    @pending_crop_cycles = parsed_new_crop_cycles(activities: @plot.farm_activities)
    @plot.crop_cycles = @pending_crop_cycles
    shape = normalized_geometry(params.dig(:crop_plot, :geometry_json))
    @plot.assign_attributes(shape) if shape
    @plot.errors.add(:geometry, "กรุณาวาดขอบเขตแปลงภายในพื้นที่ดูแล") unless shape
    uploads = crop_uploads
    ImageLibrary.validate!(uploads)
    @signature_payloads = validated_signatures
    return render_invalid(:new) if @plot.errors.any? || !@plot.save

    @evidence_stage = true
    attach_evidence!(uploads)
    redirect_to crop_plots_path(plot_id: @plot.id), notice: "เพิ่มแปลงเพาะปลูกแล้ว"
  rescue ImageLibrary::InvalidUpload, ArgumentError => error
    return redirect_to(edit_crop_plot_path(@plot), alert: "บันทึกแปลงแล้ว แต่แนบหลักฐานไม่สำเร็จ: #{error.message}") if @evidence_stage

    @pending_crop_cycles ||= pending_cycle_inputs
    @plot ||= CropPlot.new
    @plot.errors.add(:base, error.message)
    render_invalid(:new)
  end

  def update
    original_activities = Array(@plot.farm_activities).dup
    original_cycles = Array(@plot.crop_cycles).dup
    attributes = plot_attributes
    @plot.assign_attributes(attributes)
    @pending_crop_cycles = parsed_new_crop_cycles(activities: @plot.farm_activities)
    if params.dig(:crop_plot, :geometry_json).present?
      shape = normalized_geometry(params.dig(:crop_plot, :geometry_json))
      unless shape
        @plot.errors.add(:geometry, "ขอบเขตแปลงไม่ถูกต้องหรืออยู่นอกพื้นที่ดูแล")
        return render_invalid(:edit)
      end
      attributes.merge!(shape)
    end
    @plot.assign_attributes(attributes)
    previous_cycles = cycles_after_confirmed_activity_deletions!(original_activities, original_cycles,
      attributes["farm_activities"], params.dig(:crop_plot, :deleted_activity_ids))
    validate_existing_cycle_links!(previous_cycles, attributes["farm_activities"])
    @plot.crop_cycles = previous_cycles + @pending_crop_cycles
    uploads = crop_uploads
    ImageLibrary.validate!(uploads)
    @signature_payloads = validated_signatures
    unless @plot.save
      @plot.crop_cycles = original_cycles
      return render_invalid(:edit)
    end

    @evidence_stage = true
    attach_evidence!(uploads)
    redirect_to crop_plots_path(plot_id: @plot.id), notice: "แก้ไขข้อมูลแปลงแล้ว"
  rescue ImageLibrary::InvalidUpload, ArgumentError => error
    return redirect_to(edit_crop_plot_path(@plot), alert: "บันทึกข้อมูลแล้ว แต่แนบหลักฐานไม่สำเร็จ: #{error.message}") if @evidence_stage

    @pending_crop_cycles ||= pending_cycle_inputs
    @plot.errors.add(:base, error.message)
    render_invalid(:edit)
  end

  def destroy
    @plot.destroy
    redirect_to crop_plots_path, notice: "ลบแปลงเพาะปลูกแล้ว"
  end

  def photo
    attachment = (Array(@plot.photos) + [@plot.owner_signature, @plot.surveyor_signature].compact)
      .find { |item| item["id"] == params[:photo_id] }
    return head(:not_found) unless attachment

    object = ProjectPhotoUploadService.download(attachment, variant: params[:variant])
    expires_in 1.hour, public: false
    send_data object.body.read, filename: attachment["filename"].presence || "crop-evidence.webp",
      type: attachment["content_type"].presence || object.content_type, disposition: "inline"
  rescue ProjectPhotoUploadService::ObjectNotFound
    head :not_found
  end

  def add_crop_cycle
    cycle = permitted_cycle_attributes(params.require(:crop_cycle))
    normalize_cycle_units!(cycle, activities: @plot.farm_activities)
    validate_cycle_dates!(cycle)
    validate_cycle_estimate!(cycle)

    @plot.crop_cycles = Array(@plot.crop_cycles) + [cycle.merge("id" => SecureRandom.uuid, "created_at" => Time.current.iso8601)]
    return redirect_to(crop_plots_path(plot_id: @plot.id), alert: @plot.errors.full_messages.join(" · ")) unless @plot.save
    redirect_to crop_plots_path(plot_id: @plot.id), notice: "เพิ่มข้อมูลผลผลิตแล้ว"
  rescue ArgumentError, Date::Error => error
    redirect_to crop_plots_path(plot_id: @plot.id), alert: error.message
  end

  def update_crop_cycle
    cycle = @plot.crop_cycles.find { |item| item["id"] == params[:cycle_id] }
    return redirect_to(crop_plots_path(plot_id: @plot.id), alert: "ไม่พบรอบเพาะปลูก") unless cycle

    changes = permitted_cycle_attributes(params.require(:crop_cycle))
    changes.transform_values! { |value| value.to_s.strip }
    changes["price_unit"] ||= cycle["price_unit"] if changes["crop_selection"] == cycle["crop"]
    normalize_cycle_units!(changes, activities: @plot.farm_activities,
      allow_legacy: cycle["activity_id"].blank? && @plot.farm_activities.empty?, existing_product: cycle["crop"])
    validate_cycle_dates!(changes)
    validate_cycle_estimate!(changes)

    cycles = @plot.crop_cycles.map do |item|
      next item unless item["id"] == params[:cycle_id]

      history = Array(item["edit_history"]) + [{ "before" => item.slice(*changes.keys),
        "changed_by" => current_user.username, "changed_at" => Time.current.iso8601 }]
      item.merge(changes).merge("edit_history" => history)
    end
    @plot.crop_cycles = cycles
    return redirect_to(edit_crop_plot_path(@plot), alert: @plot.errors.full_messages.join(" · ")) unless @plot.save
    redirect_to crop_plots_path(plot_id: @plot.id), notice: "แก้ไขข้อมูลผลผลิตแล้ว"
  rescue ArgumentError, Date::Error => error
    redirect_to edit_crop_plot_path(@plot), alert: error.message
  end

  def destroy_crop_cycle
    cycle = Array(@plot.crop_cycles).find { |item| item["id"] == params[:cycle_id] }
    unless cycle
      return respond_to do |format|
        format.html { redirect_to edit_crop_plot_path(@plot, step: 2), alert: "ไม่พบข้อมูลผลผลิตที่ต้องการลบ" }
        format.json { render json: { error: "ไม่พบข้อมูลผลผลิตที่ต้องการลบ" }, status: :not_found }
      end
    end

    @plot.crop_cycles = @plot.crop_cycles.reject { |item| item["id"] == params[:cycle_id] }
    if @plot.save
      respond_to do |format|
        format.html { redirect_to edit_crop_plot_path(@plot, step: 2), notice: "ลบข้อมูลผลผลิตแล้ว" }
        format.json { render json: { deleted_id: params[:cycle_id], remaining_count: @plot.crop_cycles.size } }
      end
    else
      message = @plot.errors.full_messages.join(" · ")
      respond_to do |format|
        format.html { redirect_to edit_crop_plot_path(@plot, step: 2), alert: message }
        format.json { render json: { error: message }, status: :unprocessable_entity }
      end
    end
  end

  private

  def load_plot
    @plot = CropPlot.visible_to(current_user).find(params[:id])
  end

  def plot_attributes
    raw = params.require(:crop_plot)
    attributes = raw.permit(:parcel_id, :latitude, :longitude, :village,
      :subdistrict_name, :district_name, :owner_name, :owner_citizen_id, :owner_phone,
      :cultivator_type, :cultivator_name, :cultivator_phone, :right_document_type,
      :right_document_number, :land_number, :survey_page_number, :map_sheet_number,
      :water_source, :surveyor_name, :surveyed_on).to_h
    attributes["tax_map_number"] = nil if raw.key?(:parcel_id)
    attributes["farmer_name"] = attributes["cultivator_name"].presence || attributes["owner_name"]
    attributes["farmer_phone"] = attributes["cultivator_phone"].presence || attributes["owner_phone"]
    Date.iso8601(raw[:surveyed_on]) if raw[:surveyed_on].present?
    %w[document agricultural unused water_road].each do |part|
      area = raw["#{part}_area"]
      next unless area
      rai, ngan, wah = %w[rai ngan wah].map { |unit| Float(area[unit].presence || 0) }
      raise ArgumentError, "พื้นที่ต้องไม่ติดลบและจำนวนงานต้องน้อยกว่า 4" if [rai, ngan, wah].any?(&:negative?) || ngan >= 4 || wah >= 100
      attributes["#{part}_area_sqw"] = rai * 400 + ngan * 100 + wah
    end
    attributes["farm_activities"] = activity_rows(raw[:farm_activities])
    attributes["buildings"] = structured_rows(raw[:buildings], %w[kind width_m length_m structure built_year])
    attributes
  end

  def structured_rows(raw, keys)
    entries = raw.respond_to?(:values) ? raw.values : Array(raw)
    entries.filter_map do |entry|
      next unless entry.respond_to?(:permit)
      data = entry.permit(*keys).to_h.transform_values { |value| value.to_s.strip.first(120) }
      data if data.values.any?(&:present?)
    end.first(30)
  end

  def activity_rows(raw)
    entries = raw.respond_to?(:values) ? raw.values : Array(raw)
    rows = entries.filter_map do |entry|
      next unless entry.respond_to?(:permit)

      data = entry.permit(:id, :category, :kind, :production_mode,
        :ended_on,
        :tree_count, :tree_age_years, :animal_count, :pond_count, :water_surface_sqm,
        :area_rai, :area_ngan, :area_wah).to_h.transform_values { |value| value.to_s.strip.first(120) }
      next if data.except("id").values.none?(&:present?)
      raise ArgumentError, "กรุณาระบุหมวดหมู่และชนิดพืชหรือสัตว์" if data["category"].blank? || data["kind"].blank?
      mode = data["production_mode"].presence || (AgriculturalActivityCatalog.animal_category?(data["category"]) ? "batch" : "seasonal")
      raise ArgumentError, "รูปแบบการผลิตไม่ตรงกับหมวดหมู่" unless AgriculturalActivityCatalog.modes_for(data["category"]).key?(mode)

      area_parts = %w[area_rai area_ngan area_wah].map { |key| Float(data[key].presence || 0, exception: false) }
      raise ArgumentError, "พื้นที่กิจกรรมต้องเป็นตัวเลขไม่ติดลบ" unless area_parts.all? { |value| value&.finite? && value >= 0 }
      raise ArgumentError, "จำนวนงานหรือตารางวาของกิจกรรมไม่ถูกต้อง" if area_parts[1] >= 4 || area_parts[2] >= 100

      data["production_mode"] = mode
      Date.iso8601(data["ended_on"]) if data["ended_on"].present?
      data["id"] = data["id"].presence || SecureRandom.uuid
      data
    end.first(30)
    raise ArgumentError, "รหัสกิจกรรมซ้ำกัน กรุณาลองบันทึกอีกครั้ง" if rows.map { |row| row["id"] }.uniq.size != rows.size

    rows
  end

  def parsed_new_crop_cycles(activities:)
    entries = pending_cycle_inputs
    raise ArgumentError, "เพิ่มรอบเพาะปลูกได้ไม่เกิน 30 รอบต่อครั้ง" if entries.size > 30

    entries.filter_map do |entry|
      cycle = permitted_cycle_attributes(entry)
      cycle.transform_values! { |value| value.to_s.strip }
      next if %w[crop crop_selection season planted_on expected_harvest_on expected_yield reference_price
        expected_yield_kg_per_rai reference_price_baht_per_kg].all? { |key| cycle[key].blank? } &&
        cycle["status"].in?([nil, "", "planting"])
      normalize_cycle_units!(cycle, activities: activities)
      cycle["season"] ||= ""
      validate_cycle_dates!(cycle)
      validate_cycle_estimate!(cycle)

      cycle.merge("id" => SecureRandom.uuid, "created_at" => Time.current.iso8601)
    end
  rescue Date::Error
    raise ArgumentError, "กรุณาระบุวันที่เริ่มปลูกและวันเก็บเกี่ยวให้ถูกต้อง"
  end

  def validate_cycle_estimate!(cycle)
    raise ArgumentError, "กรุณาระบุผลผลิตคาดการณ์และราคาอ้างอิง" if cycle["expected_yield"].blank? || cycle["reference_price"].blank?

    %w[expected_yield reference_price expected_yield_kg_per_rai reference_price_baht_per_kg].each do |key|
      next if cycle[key].blank?

      number = Float(cycle[key], exception: false)
      raise ArgumentError, "กรุณาระบุผลผลิตและราคาเป็นตัวเลขมากกว่า 0" unless number&.positive? && number <= 1_000_000
    end
  end

  def permitted_cycle_attributes(raw)
    raw.permit(:activity_id, :crop, :crop_selection, :season, :planted_on,
      :expected_harvest_on, :status, :expected_yield, :reference_price,
      :price_unit, :expected_yield_kg_per_rai, :reference_price_baht_per_kg).to_h
  end

  def normalize_cycle_units!(cycle, activities:, allow_legacy: false, existing_product: nil)
    activity = Array(activities).each_with_index.find { |item, index| (item["id"].presence || "legacy-#{index}") == cycle["activity_id"] }&.first
    raise ArgumentError, "กรุณาเลือกกิจกรรมจากหน้า 2" if !activity && !allow_legacy
    cycle["activity_id"] = activity["id"].presence || cycle["activity_id"] if activity
    cycle["production_mode"] = activity["production_mode"] if activity
    cycle["activity_kind"] = activity["kind"] if activity
    cycle["activity_category"] = activity["category"] if activity
    selection = cycle.delete("crop_selection").to_s.strip
    if selection.present?
      raise ArgumentError, "กรุณาเลือกสินค้าที่มีในฐานข้อมูลราคา" unless AgriculturalMarketPrice.product_options.key?(selection) || selection == existing_product
      cycle["crop"] = selection
    end
    cycle["crop"] = cycle["crop"].to_s.strip
    raise ArgumentError, "กรุณาเลือกสินค้าที่ใช้เทียบราคา" if cycle["crop"].blank?

    unit = AgriculturalMarketPrice.product_options[cycle["crop"]] || cycle["price_unit"].presence || "บาท/กก."
    raise ArgumentError unless AgriculturalProductCatalog::PRICE_UNITS.include?(unit)

    cycle["price_unit"] = unit
    cycle["yield_unit"] = AgriculturalProductCatalog.yield_unit_for(unit,
      animal: activity && AgriculturalActivityCatalog.animal_category?(activity["category"]))
    cycle["expected_yield"] ||= cycle["expected_yield_kg_per_rai"] if cycle.key?("expected_yield_kg_per_rai")
    cycle["reference_price"] ||= cycle["reference_price_baht_per_kg"] if cycle.key?("reference_price_baht_per_kg")
  end

  def validate_cycle_dates!(cycle)
    started = Date.iso8601(cycle["planted_on"].to_s)
    ending = Date.iso8601(cycle["expected_harvest_on"].to_s) if cycle["expected_harvest_on"].present?
    raise ArgumentError, "กรุณาระบุวันสิ้นสุดของกิจกรรมที่ทำเป็นรอบ" if %w[seasonal recurring batch].include?(cycle["production_mode"].presence || "seasonal") && !ending
    raise ArgumentError, "วันสิ้นสุดต้องไม่ก่อนวันเริ่ม" if ending && ending < started
    raise ArgumentError, "ข้อมูลผลผลิตไม่ถูกต้อง" if cycle["crop"].blank? || cycle["crop"].length > 120 || !CropPlot::STATUSES.key?(cycle["status"])
  end

  def validate_existing_cycle_links!(cycles, activities)
    ids = Array(activities).each_with_index.map { |activity, index| activity["id"].presence || "legacy-#{index}" }
    raise ArgumentError, "ไม่สามารถลบกิจกรรมที่มีข้อมูลผลผลิตอยู่ กรุณาตรวจสอบหน้า 3" if cycles.any? { |cycle| cycle["activity_id"].present? && !ids.include?(cycle["activity_id"]) }
    cycles.each do |cycle|
      next if cycle["activity_id"].blank?

      activity = Array(activities).each_with_index.find do |item, index|
        (item["id"].presence || "legacy-#{index}") == cycle["activity_id"]
      end&.first
      next unless activity

      if (cycle["activity_kind"].present? && cycle["activity_kind"] != activity["kind"]) ||
          (cycle["production_mode"].present? && cycle["production_mode"] != activity["production_mode"])
        raise ArgumentError, "กิจกรรมที่มีข้อมูลผลผลิตแล้วเปลี่ยนชนิดหรือรูปแบบไม่ได้ กรุณาสร้างกิจกรรมใหม่"
      end
    end
  end

  def cycles_after_confirmed_activity_deletions!(previous_activities, cycles, current_activities, confirmed_ids)
    current_ids = Array(current_activities).each_with_index.map { |activity, index| activity["id"].presence || "legacy-#{index}" }
    previous_ids = previous_activities.each_with_index.map { |activity, index| activity["id"].presence || "legacy-#{index}" }
    removed_ids = previous_ids - current_ids
    linked_ids = cycles.filter_map do |cycle|
      cycle["activity_id"].presence || (previous_ids.size == 1 ? previous_ids.first : nil)
    end
    affected_ids = removed_ids & linked_ids
    unless (affected_ids - Array(confirmed_ids).map(&:to_s)).empty?
      raise ArgumentError, "กิจกรรมนี้มีข้อมูลผลผลิตที่บันทึกไว้ กรุณายืนยันการลบกิจกรรมและข้อมูลผลผลิตที่ผูกอยู่"
    end

    cycles.reject do |cycle|
      activity_id = cycle["activity_id"].presence || (previous_ids.size == 1 ? previous_ids.first : nil)
      removed_ids.include?(activity_id)
    end
  end

  def pending_cycle_inputs
    raw = params.dig(:crop_plot, :new_crop_cycles)
    raw.respond_to?(:values) ? raw.values : Array(raw)
  end

  def crop_uploads
    uploads = Array(params.dig(:crop_plot, :photos)).compact_blank
    raise ImageLibrary::InvalidUpload, "แนบภาพได้ไม่เกิน 12 รูป" if uploads.size + Array(@plot.photos).size > 12
    uploads
  end

  def attach_evidence!(uploads)
    if uploads.any?
      added = ImageLibrary.attachments!(uploads: uploads, existing: @plot.photos,
        owner_user_id: @plot.owner_user_id, subdistrict_id: @plot.subdistrict_id,
        source: "crop_plot", uploaded_by: current_user.username)
      @plot.set(photos: Array(@plot.photos) + added) if added.any?
    end
    @signature_payloads.each do |field, bytes|
      image = ImageLibrary.import_data!(data: bytes, filename: "#{field}-signature.png",
        original_content_type: "image/png", owner_user_id: @plot.owner_user_id,
        subdistrict_id: @plot.subdistrict_id, source: "crop_signature", uploaded_by: current_user.username)
      @plot.set(field => image.attachment)
    end
  end

  def validated_signatures
    { owner_signature: "owner", surveyor_signature: "surveyor" }.filter_map do |field, label|
      data = params.dig(:crop_plot, "#{label}_signature_data").to_s
      next if data.blank?

      encoded = data.match(/\Adata:image\/png;base64,([A-Za-z0-9+\/=]+)\z/)
      raise ImageLibrary::InvalidUpload, "ลายเซ็นไม่ถูกต้อง" unless encoded && data.bytesize < 1.megabyte

      [field, Base64.strict_decode64(encoded[1])]
    end.to_h
  end

  def prepare_form
    @price_products = AgriculturalMarketPrice.product_options
    @boundary = current_user.access_area&.as_geojson || current_user.subdistrict&.as_geojson
    @village_options = village_options
  end

  def village_options
    villages = ImportedDataset.visible_to(current_user).where(data_type: "population").flat_map do |dataset|
      Array(dataset.current_version&.records).filter_map do |record|
        number = record["village_number"].to_s.strip
        name = record["village_name"].to_s.strip
        next if number.blank? && name.blank?

        value = number.presence || name
        label = number.present? ? "หมู่ที่ #{number}#{name.present? ? " · #{name}" : ""}" : name
        [label, value]
      end
    end
    known_values = villages.map(&:last)
    CropPlot.visible_to(current_user).distinct(:village).compact.each do |value|
      next if value.blank? || known_values.include?(value.to_s)

      villages << ["หมู่ที่ #{value}", value.to_s]
    end
    if @plot&.village.present? && !villages.any? { |_, value| value == @plot.village }
      villages << ["หมู่ที่ #{@plot.village}", @plot.village]
    end
    villages.uniq { |_, value| value }.sort_by { |_, value| [value.to_i.zero? ? 1 : 0, value.to_i, value.to_s] }
  end

  def render_invalid(view)
    prepare_form
    render view, status: :unprocessable_entity
  end

  def normalized_geometry(raw)
    CropPlotGeometryService.normalize(raw.to_s, boundary: current_user.access_area || current_user.subdistrict)
  end
end
