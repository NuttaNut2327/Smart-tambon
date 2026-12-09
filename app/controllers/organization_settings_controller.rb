require "rqrcode"

# Settings for one อบต., edited by its subdistrict admins and shared by every account in the organisation.
class OrganizationSettingsController < ApplicationController
  skip_before_action :authenticate_user!, only: :logo
  skip_before_action :require_access_configuration!, only: :logo
  before_action :require_organization_admin!, except: :logo
  before_action :set_setting, except: %i[logo pa_channels create_pa_channel update_pa_channel destroy_pa_channel]
  before_action :set_pa_subdistrict_code, only: %i[pa_channels create_pa_channel update_pa_channel]

  def show; end

  def public_reporting
    render :show
  end

  def pa_channels = render_pa_channels

  def create_pa_channel
    fields = params.require(:notification_channel).permit(:name)
    channel = pa_channel_scope.new(fields.merge(tags: ["broadcast"], created_by: current_user.username))
    unless @pa_subdistrict_code
      channel.errors.add(:base, "ไม่พบรหัสตำบลของหน่วยงาน กรุณาตรวจการตั้งค่าพื้นที่ดูแลก่อนเพิ่มช่อง")
      return render_pa_channels(status: :unprocessable_entity, channel:)
    end
    return render_pa_channels(status: :unprocessable_entity, channel:) unless channel.valid?(:new_pa_channel)

    channel.target = PaChannelSequence.next_topic(@pa_subdistrict_code)
    save_pa_channel(channel)
  end

  def update_pa_channel
    channel = pa_channel_scope.where(id: params[:id]).first
    return head :not_found unless channel

    channel.assign_attributes(pa_channel_params)
    save_pa_channel(channel)
  end

  def destroy_pa_channel
    channel = pa_channel_scope.where(id: params[:id]).first
    return head :not_found unless channel

    PaChannelSequence.preserve_topic_number(channel.target)
    channel.destroy
    redirect_to pa_channels_organization_settings_path, notice: "ลบช่องเสียงตามสาย #{channel.name} แล้ว", status: :see_other
  end

  def update
    return reset_organization_information if params[:reset_organization_information] == "1"

    @setting.assign_attributes(setting_params)
    @setting.report_sources_text = params.dig(:organization_setting, :report_sources_text) if params.dig(:organization_setting).key?(:report_sources_text)
    # "ใช้ค่าของระบบ" leaves map layers unset so the system default applies.
    @setting.map_layers = params.dig(:organization_setting, :map_layers_mode) == "custom" ? Array(params.dig(:organization_setting, :map_layers)).compact_blank : nil
    @setting.map_zoom = nil if params.dig(:organization_setting, :map_zoom).blank?
    @setting.assign_gistda_api_key(params.dig(:organization_setting, :gistda_api_key), clear: params.dig(:organization_setting, :clear_gistda_api_key) == "1")
    %w[citizen_line_channel_access_token citizen_line_channel_secret].each do |name|
      @setting.public_send(:"assign_#{name}", params.dig(:organization_setting, name),
        clear: params.dig(:organization_setting, "clear_#{name}") == "1")
    end
    @setting.updated_by = current_user.username
    replace_logo
    if @setting.save
      destination = params[:settings_tab] == "public_reporting" ? public_reporting_organization_settings_path : organization_settings_path
      redirect_to destination, notice: "บันทึกการตั้งค่า อบต. เรียบร้อยแล้ว"
    else
      render :show, status: :unprocessable_entity
    end
  rescue IncidentPhotoUploadService::InvalidUpload => error
    @setting.errors.add(:logo, error.message)
    render :show, status: :unprocessable_entity
  end

  def test_citizen_line
    info = CitizenLine::Client.new(setting: @setting).bot_info
    @setting.set(citizen_line_bot_name: info["displayName"]) if info["displayName"].present?
    redirect_to public_reporting_organization_settings_path(anchor: "settings-citizen-line"), notice: "เชื่อมต่อ LINE OA ประชาชนสำเร็จ: #{info['displayName']} (#{info['basicId']})"
  rescue Notifications::Senders::DeliveryError => error
    redirect_to public_reporting_organization_settings_path(anchor: "settings-citizen-line"), alert: error.message
  end

  def regenerate_public_link
    @setting.inc(public_report_version: 1)
    @setting.set(updated_by: current_user.username)
    redirect_to public_reporting_organization_settings_path(anchor: "settings-public-report"), notice: "สร้างลิงก์แจ้งเหตุใหม่แล้ว ลิงก์เดิมทั้งหมดใช้งานไม่ได้อีกต่อไป"
  end

  def public_report_qr
    source = @setting.report_sources.find { |item| item["type"] == params[:source_type] && item["name"] == params[:source_name] }
    return head :not_found unless source

    url = view_context.public_incident_report_link(source_type: source["type"], source_name: source["name"])
    png = RQRCode::QRCode.new(url).as_png(size: 720, border_modules: 4)
    send_data png.to_s, type: "image/png", disposition: params[:download] == "1" ? "attachment" : "inline",
      filename: "smart-tambon-report-#{source['type']}.png"
  end

  def public_community_qr
    url = public_community_url(slug: @setting.public_community_slug)
    png = RQRCode::QRCode.new(url).as_png(size: 720, border_modules: 4)
    send_data png.to_s, type: "image/png", disposition: params[:download] == "1" ? "attachment" : "inline",
      filename: "smart-tambon-community-#{@setting.public_community_slug}.png"
  end

  def logo
    setting = OrganizationSetting.where(organization_key: params[:key]).first
    return redirect_to(view_context.image_path("logo-smart-tambon.png")) if setting&.logo.blank?

    object = IncidentPhotoUploadService.download(setting.logo)
    expires_in 1.hour, public: true
    send_data object.body.read, type: setting.logo["content_type"], disposition: "inline"
  rescue IncidentPhotoUploadService::ObjectNotFound, Aws::S3::Errors::ServiceError
    redirect_to view_context.image_path("logo-smart-tambon.png")
  end

  private

  def pa_channel_scope = NotificationChannel.for_organization(current_user.organization_key).where(kind: "pa_mqtt")

  def pa_channel_params
    params.require(:notification_channel).permit(:name, :pa_status_topic, :enabled)
  end

  def set_pa_subdistrict_code
    # For shared accounts, use the subdistrict that owns the organization.
    owner_id = current_user.organization_key.to_s[/\Asubdistrict:([0-9]+)\z/, 1] || current_user.subdistrict_id
    unless owner_id
      area_ids = current_user.accessible_subdistrict_ids
      owner_id = area_ids.first if area_ids.one?
    end
    code = Subdistrict.find_by(id: owner_id)&.code if owner_id
    @pa_subdistrict_code = code if code&.match?(/\A[0-9]{6,}\z/)
  end

  def save_pa_channel(channel)
    channel.updated_by = current_user.username
    saved = channel.save
    if request.format.json?
      return render json: { enabled: channel.enabled? } if saved

      return render json: { message: channel.errors.full_messages.join(" · ") }, status: :unprocessable_entity
    end
    return render_pa_channels(status: :unprocessable_entity, channel:) unless saved

    redirect_to pa_channels_organization_settings_path, notice: "บันทึกช่องเสียงตามสาย #{channel.name} แล้ว"
  end

  def render_pa_channels(status: :ok, channel: nil)
    @pa_channels = pa_channel_scope.asc(:name).to_a
    @pa_clips = BroadcastIntro.for_organization(current_user.organization_key).in_library.asc(:name).to_a
    @pa_channels.map! { |saved| saved.id == channel.id ? channel : saved } if channel&.persisted?
    @new_pa_channel = channel&.new_record? ? channel : NotificationChannel.new(kind: "pa_mqtt")
    render :pa_channels, status:
  end

  def require_organization_admin!
    return if current_user.subdistrict_admin?

    redirect_to(system_admin? ? system_settings_path : root_path, alert: "เฉพาะผู้ดูแลประจำ อบต. เท่านั้นที่ตั้งค่า อบต. ได้")
  end

  def set_setting
    @setting = OrganizationSetting.for(current_user)
    @setting.ensure_public_community_slug!
  end

  def reset_organization_information
    IncidentPhotoUploadService.delete_photo(@setting.logo) if @setting.logo.present?
    @setting.assign_attributes(organization_name: nil, executive_name: nil, address: nil, phone: nil,
                               email: nil, website: nil, logo: nil, updated_by: current_user.username)
    @setting.save!
    redirect_to organization_settings_path(anchor: "settings-organization"), notice: "คืนค่าข้อมูล อบต. เป็นค่าเริ่มต้นแล้ว"
  rescue IncidentPhotoUploadService::ObjectNotFound, Aws::S3::Errors::ServiceError
    @setting.assign_attributes(organization_name: nil, executive_name: nil, address: nil, phone: nil,
                               email: nil, website: nil, logo: nil, updated_by: current_user.username)
    @setting.save!
    redirect_to organization_settings_path(anchor: "settings-organization"), notice: "คืนค่าข้อมูล อบต. เป็นค่าเริ่มต้นแล้ว"
  end

  def setting_params
    params.require(:organization_setting).permit(:organization_name, :executive_name, :address, :phone, :email, :website,
                                                 :notify_new_incidents, :notification_sound, :notify_pending_activities,
                                                 :map_basemap, :map_zoom, :public_report_enabled, :public_report_welcome,
                                                 :public_community_enabled,
                                                 :citizen_line_enabled, :citizen_line_login_channel_id, :citizen_line_liff_id)
  end

  def replace_logo
    if params.dig(:organization_setting, :remove_logo) == "1"
      IncidentPhotoUploadService.delete_photo(@setting.logo) if @setting.logo
      @setting.logo = nil
    end
    # A new logo is an upload (stored in the image library) or a picture picked from the library.
    upload = params.dig(:organization_setting, :logo_file).presence
    picked = ImageLibrary.pick(current_user, params.dig(:organization_setting, :logo_library_image_id)).first
    return unless upload || picked

    previous = @setting.logo
    image = picked || ImageLibrary.import!(upload:, owner_user_id: current_user.id, subdistrict_id: current_user.subdistrict_id,
                                           source: "logo", uploaded_by: current_user.username)
    @setting.logo = image.attachment
    IncidentPhotoUploadService.delete_photo(previous) if previous
  end
end
