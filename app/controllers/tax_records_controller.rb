class TaxRecordsController < ApplicationController
  before_action :load_record, only: %i[show edit update destroy photo]
  before_action :load_setting, only: %i[index show new create edit update]

  def index
    @year = params[:year].presence&.to_i || Date.current.year + 543
    @type = params[:tax_type].presence_in(TaxRecord::TAX_TYPES.keys) || "sign"
    @review = params[:review_status].presence_in(TaxRecord::REVIEW_STATUSES.keys)
    scope = organization_records.where(tax_year: @year)
    @tab_counts = TaxRecord::TAX_TYPES.keys.index_with { |type| scope.where(tax_type: type).count }
    scope = scope.where(tax_type: @type)
    scope = scope.where(review_status: @review) if @review
    @records = scope.order_by(created_at: :desc).to_a
    @settings = TaxYearSetting.where(organization_key: organization_key, tax_year: @year).index_by(&:tax_type)
    @years = (organization_records.distinct(:tax_year).compact + [@year]).uniq.sort.reverse
    @map_points = @records.filter_map do |record|
      next unless record.latitude && record.longitude
      { id: record.id.to_s, lat: record.latitude, lon: record.longitude,
        label: record.property_name.presence || record.address, type: record.tax_type,
        status: record.payment_status(@settings[record.tax_type]), url: tax_record_path(record) }
    end
    @boundary = current_user.access_area&.as_geojson || current_user.subdistrict&.as_geojson
    if !current_user.system_admin? && (line_setting = OrganizationSetting.for(current_user))&.citizen_liff_ready?
      @public_link = line_setting.citizen_liff_url(liff_public_tax_form_path(token: tax_form_token))
    end
  end

  def show; end

  def new
    @record = TaxRecord.new(tax_year: params[:year].presence || Date.current.year + 543,
                            tax_type: params[:tax_type].presence_in(TaxRecord::TAX_TYPES.keys) || "sign")
  end

  def create
    uploads = TaxPhotoUploadService.uploads_from(params)
    @record = TaxRecord.new(record_params.merge(organization_key: organization_key,
      owner_user_id: current_user.id, source: "staff"))
    TaxPhotoUploadService.validate!(uploads)
    validate_location_scope(@record)
    if @record.errors.empty? && @record.save
      TaxPhotoUploadService.attach!(@record, uploads) if uploads.any?
      redirect_to tax_record_path(@record), notice: "บันทึกข้อมูลภาษีแล้ว"
    else
      render :new, status: :unprocessable_entity
    end
  rescue TaxPhotoUploadService::InvalidUpload => error
    @record.errors.add(:base, error.message)
    render :new, status: :unprocessable_entity
  rescue Aws::S3::Errors::ServiceError, Seahorse::Client::NetworkingError => error
    Rails.logger.error("Tax photo upload failed: #{error.class}: #{error.message}")
    @record.destroy if @record.persisted?
    @record.errors.add(:base, "อัปโหลดรูปไม่สำเร็จ กรุณาลองใหม่")
    render :new, status: :unprocessable_entity
  end

  def edit
    return redirect_to tax_record_path(@record), alert: "ไม่มีสิทธิ์แก้ไข" unless can_edit?
  end

  def update
    return redirect_to tax_record_path(@record), alert: "ไม่มีสิทธิ์แก้ไข" unless can_edit?

    uploads = TaxPhotoUploadService.uploads_from(params)
    removed_ids = Array(params.dig(:tax_record, :remove_photo_ids)).compact_blank
    kept_count = Array(@record.photos).count { |photo| !removed_ids.include?(photo["id"]) }
    TaxPhotoUploadService.validate!(uploads, existing_count: kept_count)
    attributes = record_params
    attributes[:reviewed_by_user_id] = current_user.id if attributes[:review_status].present?
    @record.assign_attributes(attributes)
    validate_location_scope(@record)
    if @record.errors.empty? && @record.save
      TaxPhotoUploadService.attach!(@record, uploads) if uploads.any?
      TaxPhotoUploadService.remove!(@record, removed_ids) if removed_ids.any?
      redirect_to tax_record_path(@record), notice: "อัปเดตข้อมูลภาษีแล้ว"
    else
      render :edit, status: :unprocessable_entity
    end
  rescue TaxPhotoUploadService::InvalidUpload => error
    @record.errors.add(:base, error.message)
    render :edit, status: :unprocessable_entity
  rescue Aws::S3::Errors::ServiceError, Seahorse::Client::NetworkingError => error
    Rails.logger.error("Tax photo upload failed: #{error.class}: #{error.message}")
    redirect_to tax_record_path(@record), alert: "บันทึกข้อมูลแล้ว แต่อัปโหลดรูปไม่สำเร็จ"
  end

  def destroy
    return redirect_to tax_records_path, alert: "ไม่มีสิทธิ์ลบ" unless can_edit?

    year = @record.tax_year
    type = @record.tax_type
    TaxPhotoUploadService.purge!(@record)
    @record.destroy
    redirect_to tax_records_path(year: year, tax_type: type), notice: "ลบข้อมูลภาษีแล้ว"
  end

  def photo
    photo = Array(@record.photos).find { |item| item["id"] == params[:photo_id] }
    return head :not_found unless photo

    object = TaxPhotoUploadService.download(photo, variant: params[:variant])
    expires_in 1.hour, public: false
    send_data object.body.read, filename: photo["filename"].presence || "tax-photo",
      type: photo["content_type"].presence || object.content_type, disposition: "inline"
  rescue TaxPhotoUploadService::ObjectNotFound
    head :not_found
  end

  private

  def organization_key
    current_user.organization_key
  end

  def organization_records
    TaxRecord.where(organization_key: organization_key)
  end

  def load_record
    @record = organization_records.find(params[:id])
  end

  def load_setting
    type = @record&.tax_type || params.dig(:tax_record, :tax_type) || params[:tax_type]
    year = @record&.tax_year || params.dig(:tax_record, :tax_year) || params[:year]
    @setting = TaxYearSetting.where(organization_key: organization_key, tax_type: type, tax_year: year.to_i).first
  end

  def can_edit?
    @record.organization_key == organization_key
  end

  helper_method :can_edit?

  def record_params
    params.require(:tax_record).permit(:tax_year, :tax_type, :taxpayer_name, :taxpayer_phone,
      :taxpayer_identifier, :property_name, :address, :parcel_number, :latitude, :longitude,
      :sign_kind, :sign_width_cm, :sign_height_cm, :sign_count, :land_use, :land_area_sqw,
      :building_area_sqm, :land_appraised_value, :building_appraised_value, :primary_residence,
      :assessed_amount, :fine_amount, :paid_amount, :due_on, :paid_on,
      :review_status, :notes)
  end

  def tax_form_token
    Rails.application.message_verifier(:public_tax_form).generate({ organization_key: organization_key })
  end

  def validate_location_scope(record)
    boundary = current_user.access_boundary
    return if current_user.system_admin? || !boundary || record.latitude.blank? || record.longitude.blank?
    return unless record.latitude.between?(-90, 90) && record.longitude.between?(-180, 180)

    point = boundary.factory.point(record.longitude, record.latitude)
    record.errors.add(:base, "ตำแหน่งอยู่นอกพื้นที่รับผิดชอบ") unless boundary.contains?(point)
  end
end
