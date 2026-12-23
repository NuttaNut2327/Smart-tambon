require "test_helper"
require_relative "../support/gunpai_fixtures"

class GunpaiNodesTest < ActionDispatch::IntegrationTest
  include GunpaiFixtures

  setup { create_gunpai_world }
  teardown { destroy_gunpai_world }

  test "subdistrict admin creates a node and sees the token once" do
    sign_in @admin
    get new_gunpai_node_path
    assert_response :success
    assert_select "select[name='gunpai_node[responsible_user_id]'] option[value='#{@staff.id}']"
    assert_select "select[name='gunpai_node[responsible_user_id]'] option[value='#{@outsider.id}']", count: 0

    post gunpai_nodes_path, params: { gunpai_node: node_params.merge(organization_key: @outsider.organization_key) }
    node = GunpaiNode.find_by(name: "โหนดใหม่")
    assert_redirected_to gunpai_node_path(node)
    assert_equal @staff.organization_key, node.organization_key
    assert_equal @admin.username, node.histories.last["actor"]

    follow_redirect!
    assert_response :success
    assert_includes response.headers["Cache-Control"], "no-store"
    token = css_select("[data-gunpai-token]").first.text.strip
    assert_equal node, GunpaiNode.authenticate(token)

    get gunpai_node_path(node)
    assert_response :success
    assert_not_includes response.body, token
    assert_select "[data-gunpai-token]", count: 0
  end

  test "subdistrict admin cannot choose an area or responsible user outside the organization" do
    sign_in @admin
    [{ subdistrict_id: @other_subdistrict.id }, { responsible_user_id: @outsider.id }, { responsible_user_id: @system_admin.id }].each do |override|
      assert_no_difference -> { GunpaiNode.count } do
        post gunpai_nodes_path, params: { gunpai_node: node_params.merge(override) }
      end
      assert_response :unprocessable_entity
      assert_select ".form-errors p"
    end

    patch gunpai_node_path(@node), params: { gunpai_node: { responsible_user_id: @outsider.id } }
    assert_response :unprocessable_entity
    assert_equal @staff.id, @node.reload.responsible_user_id
  end

  test "staff and other organizations cannot manage nodes" do
    sign_in @staff
    attempts = [
      -> { get gunpai_node_path(@node) }, -> { get edit_gunpai_node_path(@node) },
      -> { patch gunpai_node_path(@node), params: { gunpai_node: { name: "ถูกแก้" } } },
      -> { post rotate_token_gunpai_node_path(@node) }, -> { post revoke_gunpai_node_path(@node) }
    ]
    [-> { get gunpai_nodes_path }, -> { get new_gunpai_node_path },
     -> { post gunpai_nodes_path, params: { gunpai_node: node_params } }, *attempts].each do |attempt|
      attempt.call
      assert_redirected_to root_path
    end
    sign_out @staff

    sign_in @outsider
    attempts.each do |attempt|
      attempt.call
      assert_redirected_to gunpai_nodes_path
      assert_equal "ไม่พบโหนดที่ต้องการ", flash[:alert]
    end
    get gunpai_nodes_path
    assert_response :success
    assert_not_includes response.body, @node.name

    assert_equal 1, GunpaiNode.count
    assert_equal "โหนดทดสอบ", @node.reload.name
    assert_equal @node, GunpaiNode.authenticate(@token)
  end

  test "rotate and revoke record who did it" do
    sign_in @admin
    post rotate_token_gunpai_node_path(@node)
    assert_redirected_to gunpai_node_path(@node)
    assert_equal @admin.username, @node.reload.histories.last["actor"]
    assert_nil GunpaiNode.authenticate(@token)
    follow_redirect!
    fresh = css_select("[data-gunpai-token]").first.text.strip
    assert_equal @node, GunpaiNode.authenticate(fresh)

    post revoke_gunpai_node_path(@node)
    assert_redirected_to gunpai_node_path(@node)
    assert @node.reload.revoked?
    assert_equal 2, @node.histories.size
    assert_equal @admin.username, @node.histories.last["actor"]
    assert_nil GunpaiNode.authenticate(fresh)
  end

  test "a revoked node cannot get a new token" do
    @node.revoke!
    sign_in @admin
    assert_no_changes -> { @node.reload.token_digest } do
      post rotate_token_gunpai_node_path(@node)
    end
    assert_redirected_to gunpai_node_path(@node)
    assert_equal "โหนดนี้ถูกยกเลิกแล้ว", flash[:alert]
  end

  test "pages show the connection state and last contact" do
    sign_in @admin
    get gunpai_nodes_path
    assert_select ".cctv-status", text: "ออฟไลน์"
    seen_at = Time.current
    @node.set(last_seen_at: seen_at)
    get gunpai_nodes_path
    assert_select ".cctv-status", text: "ออนไลน์"
    assert_includes response.body, seen_at.in_time_zone.strftime("%d/%m/%Y %H:%M")
    @node.revoke!
    get gunpai_node_path(@node)
    assert_select ".cctv-status", text: "ยกเลิกแล้ว"
  end

  test "system admin edits any node" do
    sign_in @system_admin
    get edit_gunpai_node_path(@node)
    assert_response :success
    patch gunpai_node_path(@node), params: { gunpai_node: { name: "ชื่อใหม่", duty_from: "20:00" } }
    assert_redirected_to gunpai_node_path(@node)
    assert_equal ["ชื่อใหม่", "20:00"], [@node.reload.name, @node.duty_from]
    assert_equal @system_admin.username, @node.histories.last["actor"]
  end

  test "system admin cannot move a node to another organization" do
    sign_in @system_admin
    get edit_gunpai_node_path(@node)
    assert_select "option[value='#{@admin.id}']"
    assert_select "select[name='gunpai_node[responsible_user_id]'] option[value='#{@outsider.id}']", count: 0

    before = @node.reload.attributes
    patch gunpai_node_path(@node), params: { gunpai_node: { name: "ย้าย", responsible_user_id: @outsider.id, organization_key: @outsider.organization_key } }
    assert_response :unprocessable_entity
    assert_select ".form-errors p", text: /ผู้รับผิดชอบ/
    assert_equal before, @node.reload.attributes

    patch gunpai_node_path(@node), params: { gunpai_node: { name: "ชื่อเดิมองค์กรเดิม", organization_key: @outsider.organization_key } }
    assert_redirected_to gunpai_node_path(@node)
    assert_equal @staff.organization_key, @node.reload.organization_key
  end

  test "camera page links managers to the nodes" do
    sign_in @admin
    get cctv_cameras_path
    assert_select "a[href=?]", gunpai_nodes_path, text: /โหนด Gunpai/
    sign_out @admin
    sign_in @staff
    get cctv_cameras_path
    assert_select "a[href=?]", gunpai_nodes_path, count: 0
  end

  private

  def node_params
    { name: "โหนดใหม่", subdistrict_id: @subdistrict.id, responsible_user_id: @staff.id, duty_from: "18:00", duty_to: "06:00" }
  end
end
