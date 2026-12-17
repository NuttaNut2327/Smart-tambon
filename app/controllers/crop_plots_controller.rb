require "base64"

class CropPlotsController < ApplicationController
  before_action :load_plot, only: %i[edit update destroy add_crop_cycle update_crop_cycle photo]

  def index
    @plots = CropPlot.visible_to(current_user).desc(:updated_at).to_a
    @crop = params[:crop].to_s.strip.first(80)
    @village = params[:village].to_s.strip.first(80)
    @plots.select! { |plot| plot.current_cycle&.dig("crop") == @crop } if @crop.present?
    @plots.select! { |plot| plot.village == @village } if @village.present?
    @crop_options = CropPlot.visible_to(current_user).to_a.filter_map { |plot| plot.current_cycle&.dig("crop") }.uniq.sort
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
    @pending_crop_cycles = parsed_new_crop_cycles
    @plot = CropPlot.new(plot_attributes.merge(
      organization_key: current_user.organization_key, owner_user_id: current_user.id,
      subdistrict_id: current_user.subdistrict_id
    ))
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
    @pending_crop_cycles = parsed_new_crop_cycles
    attributes = plot_attributes
    if params.dig(:crop_plot, :geometry_json).present?
      shape = normalized_geometry(params.dig(:crop_plot, :geometry_json))
      unless shape
        @plot.errors.add(:geometry, "ขอบเขตแปลงไม่ถูกต้องหรืออยู่นอกพื้นที่ดูแล")
        return render_invalid(:edit)
      end
      attributes.merge!(shape)
    end
    @plot.assign_attributes(attributes)
    previous_cycles = Array(@plot.crop_cycles).dup
    @plot.crop_cycles = previous_cycles + @pending_crop_cycles
    uploads = crop_uploads
    ImageLibrary.validate!(uploads)
    @signature_payloads = validated_signatures
    unless @plot.save
      @plot.crop_cycles = previous_cycles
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
    cycle = params.require(:crop_cycle).permit(:crop, :season, :planted_on, :expected_harvest_on, :status).to_h
    cycle["crop"] = cycle["crop"].to_s.strip
    planted = Date.iso8601(cycle["planted_on"])
    harvest = Date.iso8601(cycle["expected_harvest_on"])
    raise ArgumentError if cycle["crop"].blank? || harvest < planted || !CropPlot::STATUSES.key?(cycle["status"])

    @plot.push(crop_cycles: cycle.merge("id" => SecureRandom.uuid, "created_at" => Time.current.iso8601))
    redirect_to crop_plots_path(plot_id: @plot.id), notice: "เพิ่มรอบเพาะปลูกแล้ว"
  rescue ArgumentError, Date::Error
    redirect_to crop_plots_path(plot_id: @plot.id), alert: "กรุณาระบุพืชและช่วงวันที่ให้ถูกต้อง"
  end

  def update_crop_cycle
    status = params[:status].to_s
    cycle = @plot.crop_cycles.find { |item| item["id"] == params[:cycle_id] }
    return redirect_to(crop_plots_path(plot_id: @plot.id), alert: "ไม่พบรอบเพาะปลูก") unless cycle
    return redirect_to(crop_plots_path(plot_id: @plot.id), alert: "สถานะไม่ถูกต้อง") unless CropPlot::STATUSES.key?(status)

    cycles = @plot.crop_cycles.map do |item|
      next item unless item["id"] == params[:cycle_id]

      history = Array(item["status_history"]) + [{ "from" => item["status"], "to" => status,
        "changed_by" => current_user.username, "changed_at" => Time.current.iso8601 }]
      item.merge("status" => status, "status_history" => history)
    end
    @plot.update!(crop_cycles: cycles)
    redirect_to crop_plots_path(plot_id: @plot.id), notice: "อัปเดตสถานะรอบเพาะปลูกแล้ว"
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
    %w[document agricultural unused water_road].each do |part|
      area = raw["#{part}_area"]
      next unless area
      rai, ngan, wah = %w[rai ngan wah].map { |unit| Float(area[unit].presence || 0) }
      raise ArgumentError, "พื้นที่ต้องไม่ติดลบและจำนวนงานต้องน้อยกว่า 4" if [rai, ngan, wah].any?(&:negative?) || ngan >= 4 || wah >= 100
      attributes["#{part}_area_sqw"] = rai * 400 + ngan * 100 + wah
    end
    attributes["farm_activities"] = structured_rows(raw[:farm_activities], %w[category kind tree_count tree_age_years animal_count pond_count water_surface_sqm area_rai area_ngan area_wah])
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

  def parsed_new_crop_cycles
    entries = pending_cycle_inputs
    raise ArgumentError, "เพิ่มรอบเพาะปลูกได้ไม่เกิน 30 รอบต่อครั้ง" if entries.size > 30

    entries.map do |entry|
      cycle = entry.permit(:crop, :season, :planted_on, :expected_harvest_on, :status).to_h
      cycle.transform_values! { |value| value.to_s.strip }
      cycle["season"] ||= ""
      if cycle["crop"].blank? || cycle["planted_on"].blank? || cycle["expected_harvest_on"].blank?
        raise ArgumentError, "กรุณาระบุชนิดพืชและช่วงวันที่ของรอบเพาะปลูก"
      end
      planted = Date.iso8601(cycle["planted_on"])
      harvest = Date.iso8601(cycle["expected_harvest_on"])
      if cycle["crop"].blank? || cycle["crop"].length > 120 || cycle["season"].length > 120 || harvest < planted || !CropPlot::STATUSES.key?(cycle["status"])
        raise ArgumentError, "กรุณาระบุข้อมูลรอบเพาะปลูกให้ถูกต้อง"
      end

      cycle.merge("id" => SecureRandom.uuid, "created_at" => Time.current.iso8601)
    end
  rescue Date::Error
    raise ArgumentError, "กรุณาระบุวันที่เริ่มปลูกและวันเก็บเกี่ยวให้ถูกต้อง"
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
