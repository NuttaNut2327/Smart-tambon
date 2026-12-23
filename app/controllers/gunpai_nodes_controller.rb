class GunpaiNodesController < ApplicationController
  before_action :require_node_manager!
  before_action :set_node, only: %i[show edit update rotate_token revoke]

  def index
    @nodes = GunpaiNode.visible_to(current_user).order_by(name: :asc).to_a
    @subdistricts_by_id = Subdistrict.where(id: @nodes.map(&:subdistrict_id).uniq).index_by(&:id)
  end

  # The page may carry a new token, so no cache may keep it.
  def show
    no_store
    @new_token = flash[:gunpai_token]
    @responsible_user = @node.responsible_user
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
