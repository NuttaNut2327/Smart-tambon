# The inbox where staff review alerts from Gunpai cameras. Every action reads through CameraAlert.visible_to, so an
# alert of another organization does not exist here.
class CameraAlertsController < ApplicationController
  PAGE_SIZE = 30
  TABS = { "pending" => "รอตรวจ", "confirmed" => "ยืนยันแล้ว", "dismissed" => "ปัดตก" }.freeze
  IMAGE_TYPES = { ".jpg" => "image/jpeg", ".webp" => "image/webp" }.freeze

  CONFIRM_REFUSALS = {
    CameraAlerts::Confirm::Unmapped => "ยังไม่จับคู่กล้อง กรุณาจับคู่ก่อนเปิดเหตุการณ์",
    CameraAlerts::Confirm::NoResponsibleUser => "โหนดนี้ยังไม่มีผู้รับผิดชอบที่ใช้งานได้ กรุณาติดต่อผู้ดูแล",
    CameraAlerts::Confirm::InProgress => "มีผู้กำลังเปิดเหตุการณ์นี้ กรุณาลองใหม่",
    CameraAlerts::Confirm::NotPending => "รายการนี้ถูกตรวจแล้ว"
  }.freeze

  # Before the sign-in check, which would remember the address and return to it after the next sign-in.
  prepend_before_action :refuse_signed_out_refresh, only: %i[index summary]
  before_action :set_alert, only: %i[image dismiss confirm]

  def index
    load_alerts
    render partial: "list" if params[:fragment] == "list"
  end

  def summary
    render json: { pending_count: CameraAlert.visible_to(current_user).awaiting_review.count }
  end

  # The browser may keep a picture but must ask again each time, so access is checked on every request.
  def image
    key = params[:variant] == "thumb" ? @alert.thumbnail_key : @alert.image_key
    return head(:not_found) unless @alert.image? && key
    return unless stale?(etag: [@alert.id.to_s, params[:variant]])

    extension = File.extname(key)
    send_data CameraAlerts::ImageStore.read(key), type: IMAGE_TYPES.fetch(extension), disposition: "inline",
                                                  filename: "camera-alert-#{@alert.id}#{extension}"
  rescue CameraAlerts::ImageStore::Unavailable
    # Without this a browser would keep the failure and have it confirmed as unchanged later.
    response.delete_header("ETag")
    head :not_found
  end

  def dismiss
    unless CameraAlert::DISMISS_REASONS.key?(params[:reason])
      load_alerts
      flash.now[:alert] = "กรุณาเลือกเหตุผลที่ปัดตก"
      return render(:index, status: :unprocessable_entity)
    end

    if @alert.dismiss!(user: current_user, reason: params[:reason])
      redirect_to camera_alerts_path, notice: "ปัดตกแจ้งเตือนแล้ว"
    elsif @alert.status == "pending" && @alert.incident_open?
      open_incident({}) # Only finishes the alert, because the incident exists.
    else
      redirect_to camera_alerts_path, alert: "รายการนี้ถูกตรวจแล้ว"
    end
  end

  def confirm
    open_incident(confirm_params)
  end

  private

  def open_incident(attributes)
    result = CameraAlerts::Confirm.call(alert: @alert, user: current_user, attributes:)
    path = incident_path_for(result.incident)
    if result.photo_failed
      redirect_to path, alert: "เปิดเหตุการณ์แล้ว แต่แนบภาพไม่สำเร็จ"
    else
      redirect_to path, notice: result.already_confirmed ? "รายการนี้เปิดเป็นเหตุการณ์แล้ว" : "เปิดเหตุการณ์แล้ว"
    end
  rescue Mongoid::Errors::Validations => error
    @refused_incident = error.document
    load_alerts
    render :index, status: :unprocessable_entity
  rescue *CONFIRM_REFUSALS.keys => error
    redirect_to camera_alerts_path, alert: CONFIRM_REFUSALS.fetch(error.class)
  end

  # The pages refresh in the background, also after the session has ended.
  def refuse_signed_out_refresh
    head :unauthorized if (action_name == "summary" || params[:fragment] == "list") && !user_signed_in?
  end

  def confirm_params
    params.require(:incident).permit(*CameraAlerts::Confirm::ATTRIBUTES)
  end

  # The inbox when the incident has been deleted since.
  def incident_path_for(incident)
    return camera_alerts_path unless incident && Incident.visible_to(current_user).where(_id: incident.id).exists?

    incident.category == "disaster" ? disasters_path(incident_id: incident.id) : general_incidents_path(incident_id: incident.id)
  end

  def set_alert
    @alert = CameraAlert.visible_to(current_user).where(_id: params[:id].to_s).first
    head :not_found unless @alert
  end

  def load_alerts
    @status = params[:status].presence_in(TABS.keys) || "pending"
    scope = CameraAlert.visible_to(current_user)
    scope = @status == "pending" ? scope.awaiting_review : scope.where(status: @status)
    @total_pages = [(scope.count.to_f / PAGE_SIZE).ceil, 1].max
    @page = params[:page].to_s.to_i.clamp(1, @total_pages)
    @alerts = scope.newest_first.skip((@page - 1) * PAGE_SIZE).limit(PAGE_SIZE).to_a
    CameraAlert.preload_sources(@alerts)
  end
end
