class PublicTaxFormsController < ApplicationController
  skip_before_action :authenticate_user!, :require_access_configuration!
  before_action :load_scope

  def show
    @record = TaxRecord.new(tax_year: Date.current.year + 543, tax_type: "sign")
  end

  def create
    return head :unprocessable_entity if params[:website].present?

    uploads = TaxPhotoUploadService.uploads_from(params)
    @record = TaxRecord.new(public_params.merge(organization_key: @owner.organization_key,
      owner_user_id: @owner.id, source: "line_liff", review_status: "pending"))
    TaxPhotoUploadService.validate!(uploads)
    boundary = @owner.access_boundary
    if @record.latitude.present? && @record.longitude.present? && boundary
      point = boundary.factory.point(@record.longitude, @record.latitude)
      @record.errors.add(:base, "ตำแหน่งอยู่นอกพื้นที่รับผิดชอบ") unless boundary.contains?(point)
    end
    begin
      identity = CitizenLine::IdTokenVerifier.call(id_token: params[:line_id_token],
        channel_id: @setting.citizen_line_login_channel_id)
      @record.reporter_line_user_id = identity.fetch("sub")
      @record.reporter_line_display_name = identity["name"].to_s.truncate(120)
    rescue CitizenLine::IdTokenVerifier::VerificationError, KeyError => error
      @record.errors.add(:base, "ไม่สามารถยืนยันบัญชี LINE ได้: #{error.message}")
    end

    if @record.errors.empty? && @record.save
      TaxPhotoUploadService.attach!(@record, uploads) if uploads.any?
      render :success
    else
      render :show, status: :unprocessable_entity
    end
  rescue TaxPhotoUploadService::InvalidUpload => error
    @record.errors.add(:base, error.message)
    render :show, status: :unprocessable_entity
  rescue Aws::S3::Errors::ServiceError, Seahorse::Client::NetworkingError => error
    Rails.logger.error("Public tax photo upload failed: #{error.class}: #{error.message}")
    @record.destroy if @record.persisted?
    @record.errors.add(:base, "อัปโหลดรูปไม่สำเร็จ กรุณาลองใหม่")
    render :show, status: :unprocessable_entity
  end

  private

  def load_scope
    payload = Rails.application.message_verifier(:public_tax_form).verify(params[:token])
    @owner = User.find_by(organization_key: payload["organization_key"] || payload[:organization_key], role: :subdistrict_admin)
    return head :not_found unless @owner

    @setting = OrganizationSetting.for(@owner)
    return head :not_found unless @setting&.citizen_liff_ready?

    @area_name = @setting.display_name(@owner.access_area&.name || @owner.subdistrict&.name_th)
  rescue ActiveSupport::MessageVerifier::InvalidSignature
    head :not_found
  end

  def public_params
    params.require(:tax_record).permit(:tax_year, :tax_type, :taxpayer_name, :taxpayer_phone,
      :property_name, :address, :parcel_number, :latitude, :longitude, :sign_kind,
      :sign_width_cm, :sign_height_cm, :sign_count, :land_use, :land_area_sqw,
      :building_area_sqm, :land_appraised_value, :building_appraised_value,
      :primary_residence, :notes)
  end
end
