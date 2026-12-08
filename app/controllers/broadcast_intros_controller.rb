class BroadcastIntrosController < ApplicationController
  before_action :require_intro_manager!

  def index
    no_store
    render json: intro_scope.asc(:name).map { |intro| clip_json(intro) }
  end

  def create
    fields = params.require(:broadcast_intro).permit(:name, :audio)
    upload = fields[:audio]
    entered_name = fields[:name].to_s.strip
    filename = upload.respond_to?(:original_filename) ? File.basename(upload.original_filename, ".*").truncate(100) : nil
    intro = BroadcastIntro.new(organization_key: current_user.organization_key, created_by: current_user.username,
                               name: entered_name.presence || filename)
    intro.media = Broadcasts::Media.store_pa_clip!(intro, upload)
    intro.save!
    if request.format.json?
      render json: clip_json(intro), status: :created
    else
      redirect_to pa_channels_organization_settings_path(anchor: "settings-pa-audio-library"),
                  flash: { pa_audio_notice: "เพิ่มไฟล์เสียง #{intro.name} แล้ว" }, status: :see_other
    end
  rescue ActionController::ParameterMissing, Broadcasts::Media::InvalidPaClip => error
    upload_error(error.is_a?(ActionController::ParameterMissing) ? "เลือกไฟล์เสียง MP3" : error.message, :unprocessable_entity, name: entered_name)
  rescue Mongoid::Errors::Validations
    discard_upload(intro)
    upload_error("ระบุชื่อไฟล์เสียงไม่เกิน 100 ตัวอักษร", :unprocessable_entity, name: entered_name)
  rescue Mongo::Error, Aws::S3::Errors::ServiceError, Seahorse::Client::NetworkingError
    upload_error("จัดเก็บไฟล์เสียงไม่สำเร็จ กรุณาลองใหม่", :service_unavailable, name: entered_name)
  end

  def show
    intro = intro_scope.where(id: params[:id]).first
    return head :not_found unless intro

    audio = IncidentPhotoUploadService.download(intro.media)
    no_store
    send_data audio.body.read, type: "audio/mpeg", disposition: "inline", filename: "pa-clip.mp3"
  rescue IncidentPhotoUploadService::ObjectNotFound
    head :not_found
  rescue Aws::S3::Errors::ServiceError, Seahorse::Client::NetworkingError
    head :service_unavailable
  end

  def destroy
    intro = intro_scope.where(id: params[:id]).first
    return head :not_found unless intro

    if intro.in_use?
      return redirect_to pa_channels_organization_settings_path(anchor: "settings-pa-audio-library"),
                         flash: { pa_audio_delete_alert: "#{intro.name} ยังถูกเลือกใช้ในข่าวหรือรายการข่าว เปลี่ยนเสียงที่เลือกก่อนลบ" },
                         status: :see_other
    end

    # Retire the library entry while letting already-issued audio links expire normally.
    intro.set(removed_at: Time.current)
    redirect_to pa_channels_organization_settings_path(anchor: "settings-pa-audio-library"),
                flash: { pa_audio_notice: "ลบไฟล์เสียง #{intro.name} ออกจากคลังแล้ว" }, status: :see_other
  end

  private

  def intro_scope = BroadcastIntro.for_organization(current_user.organization_key).in_library

  def clip_json(intro)
    { id: intro.id.to_s, name: intro.name, audio_url: broadcast_intro_path(intro) }
  end

  def upload_error(message, status, name:)
    return render(json: { error: message }, status:) if request.format.json?

    redirect_to pa_channels_organization_settings_path(anchor: "settings-pa-audio-library"),
                flash: { pa_audio_alert: message, pa_audio_name: name.to_s[0, 100] }, status: :see_other
  end

  def require_intro_manager!
    head :forbidden unless current_user.subdistrict_admin? && current_user.organization_key.present?
  end

  def discard_upload(intro)
    IncidentPhotoUploadService.delete_photo(intro.media) if intro&.media
  rescue Aws::S3::Errors::ServiceError, Seahorse::Client::NetworkingError => error
    Rails.logger.warn("[broadcast intro] cleanup failed for #{intro.id}: #{error.class}")
  end
end
