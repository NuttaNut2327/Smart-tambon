class GunpaiNodesController < ApplicationController
  ALREADY_MAPPED = "กล้องนี้ถูกจับคู่แล้ว"
  DUPLICATE_KEY = 11000

  before_action :require_node_manager!
  before_action :set_node, only: %i[show edit update rotate_token revoke map_camera]

  def index
    @nodes = GunpaiNode.visible_to(current_user).order_by(name: :asc).to_a
    @subdistricts_by_id = Subdistrict.where(id: @nodes.map(&:subdistrict_id).uniq).index_by(&:id)
  end

  # The page may carry a new token, so no cache may keep it.
  def show
    no_store
    @new_token = flash[:gunpai_token]
    @responsible_user = @node.responsible_user
    load_cameras
  end

  def new
    @node = GunpaiNode.new
    load_form_options
  end

  def create
    @node = GunpaiNode.new(node_params)
    @node.acting_user = current_user
    if @node.save
      show_token_once("เพิ่มโหนด Gunpai", "เพิ่มโหนด #{@node.name} เรียบร้อยแล้ว")
    else
      load_form_options
      render :new, status: :unprocessable_entity
    end
  end

  def edit
    load_form_options
  end

  def update
    @node.acting_user = current_user
    if @node.update(node_params)
      @node.record_history!("แก้ไขข้อมูลโหนด", current_user)
      redirect_to gunpai_node_path(@node), notice: "อัปเดตโหนด #{@node.name} เรียบร้อยแล้ว"
    else
      load_form_options
      render :edit, status: :unprocessable_entity
    end
  end

  def rotate_token
    return redirect_to(gunpai_node_path(@node), alert: "โหนดนี้ถูกยกเลิกแล้ว") if @node.revoked?

    show_token_once("ออก token ใหม่", "ออก token ใหม่แล้ว token เดิมใช้ไม่ได้อีก")
  end

  def revoke
    return redirect_to(gunpai_node_path(@node), alert: "โหนดนี้ถูกยกเลิกแล้ว") if @node.revoked?

    @node.revoke!
    @node.record_history!("ยกเลิกโหนด", current_user)
    redirect_to gunpai_node_path(@node), notice: "ยกเลิกโหนด #{@node.name} เรียบร้อยแล้ว"
  end

  # Mapping stays possible on a revoked node, because its earlier alerts are still reviewed.
  def map_camera
    case params[:mode]
    when "existing" then link_camera(editable_camera(params[:cctv_camera_id]))
    when "new" then link_camera(CctvCamera.new(new_camera_params.merge(user_id: current_user.id, status: "active")))
    when "unlink" then unlink_camera
    else refuse_mapping("กรุณาเลือกวิธีจับคู่กล้อง")
    end
  end

  private

  def require_node_manager!
    return if user_manager?

    redirect_to root_path, alert: "เฉพาะผู้ดูแลระบบหรือผู้ดูแลประจำ อบต. เท่านั้นที่จัดการโหนด Gunpai ได้"
  end

  def set_node
    @node = GunpaiNode.where(id: params[:id]).first
    return if @node&.manageable_by?(current_user)

    redirect_to gunpai_nodes_path, alert: "ไม่พบโหนดที่ต้องการ"
  end

  # The plain token exists only here and in the next page view.
  def show_token_once(history_title, notice)
    flash[:gunpai_token] = @node.issue_token!
    @node.record_history!(history_title, current_user)
    redirect_to gunpai_node_path(@node), notice:
  end

  # Unmapped cameras come first. A mapped camera the node stopped reporting stays listed so it can be unlinked.
  def load_cameras
    mapped = CctvCamera.where(gunpai_node_id: @node.id).to_a.index_by(&:gunpai_camera_id)
    gone = mapped.except(*@node.reported_cameras.pluck("camera_id")).map { |id, camera| { "camera_id" => id, "title" => camera.name } }
    @cameras = (@node.reported_cameras + gone).map { |reported| [reported, mapped[reported["camera_id"]]] }
                                              .partition { |_reported, camera| camera.nil? }.flatten(1)
    @selectable_cameras = CctvCamera.visible_to(current_user).where(subdistrict_id: @node.subdistrict_id).order_by(name: :asc)
                                    .select { |camera| !camera.gunpai_linked? && camera.editable_by?(current_user) }
  end

  def editable_camera(id)
    camera = CctvCamera.visible_to(current_user).where(_id: id.to_s).first
    camera if camera&.editable_by?(current_user)
  end

  def new_camera_params = params.permit(:name, :latitude, :longitude)

  def link_camera(camera)
    reported = @node.reported_camera(params[:camera_id])
    return refuse_mapping("ไม่พบกล้องนี้ในรายการของโหนด") unless reported
    return refuse_mapping("ไม่พบกล้องที่เลือก หรือคุณไม่มีสิทธิ์แก้ไขกล้องนั้น") unless camera
    return refuse_mapping(ALREADY_MAPPED) if camera.gunpai_linked? || CctvCamera.for_gunpai(@node.id, params[:camera_id])

    camera.assign_attributes(gunpai_node_id: @node.id, gunpai_camera_id: params[:camera_id], acting_user: current_user)
    return refuse_mapping(camera.errors.full_messages.to_sentence) unless camera.save

    @node.record_history!("จับคู่กล้อง #{reported["title"] || reported["camera_name"]} กับ #{camera.name}", current_user)
    redirect_to gunpai_node_path(@node), notice: "จับคู่กล้อง #{camera.name} เรียบร้อยแล้ว"
  rescue Mongo::Error::OperationFailure => error
    # Two people mapped the same Gunpai camera at once; the unique index let only one through.
    raise unless error.code == DUPLICATE_KEY

    refuse_mapping(ALREADY_MAPPED)
  end

  def unlink_camera
    camera = CctvCamera.for_gunpai(@node.id, params[:camera_id])
    return refuse_mapping("ไม่พบกล้องนี้ในรายการของโหนด") unless camera
    return refuse_mapping("คุณไม่มีสิทธิ์แก้ไขกล้องนี้") unless camera.editable_by?(current_user)
    return refuse_mapping("ใส่ URL สตรีมก่อนยกเลิกการจับคู่") if camera.stream_url.blank?
    return refuse_mapping(camera.errors.full_messages.to_sentence) unless camera.update(gunpai_node_id: nil, gunpai_camera_id: nil)

    @node.record_history!("ยกเลิกการจับคู่กล้อง #{camera.name}", current_user)
    redirect_to gunpai_node_path(@node), notice: "ยกเลิกการจับคู่กล้อง #{camera.name} เรียบร้อยแล้ว"
  end

  def refuse_mapping(message) = redirect_to(gunpai_node_path(@node), alert: message)

  def load_form_options
    users = User.where.not(role: :system_admin)
    # An existing node keeps its organization, even for a system admin.
    organization_key = @node.new_record? ? (current_user.organization_key unless system_admin?) : @node.organization_key
    users = users.where(organization_key:) if organization_key
    @responsible_users = users.includes(:access_area).order(:username).to_a
    ids = system_admin? ? @responsible_users.flat_map(&:accessible_subdistrict_ids).uniq : current_user.accessible_subdistrict_ids
    @subdistricts = Subdistrict.where(id: ids).alphabetical.to_a
  end

  def node_params
    params.require(:gunpai_node).permit(:name, :subdistrict_id, :responsible_user_id, :duty_from, :duty_to)
  end
end
