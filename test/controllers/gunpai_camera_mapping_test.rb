require "test_helper"
require "minitest/mock"
require_relative "../support/gunpai_fixtures"

class GunpaiCameraMappingTest < ActionDispatch::IntegrationTest
  include GunpaiFixtures

  REF = "676800000000000000000001"
  OTHER_REF = "676800000000000000000002"

  setup do
    create_gunpai_world
    @node.set(reported_cameras: [reported_camera, reported_camera(camera_id: OTHER_REF, camera_name: "cam2", title: "ลานจอดรถ")])
    sign_in @admin
  end
  teardown { destroy_gunpai_world }

  test "map to an existing camera" do
    camera = create_cctv_camera
    map mode: "existing", cctv_camera_id: camera.id
    assert_redirected_to gunpai_node_path(@node)
    assert_nil shown_alert
    assert_equal camera, CctvCamera.for_gunpai(@node.id, REF)
    assert_equal ["กล้องเดิม", "https://example.com/cam.m3u8", @staff.id], [camera.reload.name, camera.stream_url, camera.user_id]
    entry = @node.reload.histories.last
    assert_equal @admin.username, entry["actor"]
    assert_match(/จับคู่.*ประตูโรงสูบน้ำ.*กล้องเดิม/, entry["title"])
  end

  test "create a new camera" do
    map mode: "new", name: "กล้องใหม่", latitude: "14.06", longitude: "100.06",
        stream_url: "rtsp://10.0.0.5", user_id: @outsider.id, gunpai_camera_id: OTHER_REF
    assert_redirected_to gunpai_node_path(@node)
    camera = CctvCamera.for_gunpai(@node.id, REF)
    assert_equal 1, CctvCamera.count
    assert_equal ["กล้องใหม่", 14.06, 100.06, nil, nil], [camera.name, camera.latitude, camera.longitude, camera.stream_url, camera.stream_type]
    assert_equal [@admin.id, @subdistrict.id], [camera.user_id, camera.subdistrict_id]
    assert_equal @admin.username, @node.reload.histories.last["actor"]
  end

  test "a new camera needs a name and a position" do
    [{ name: "" }, { name: { "$ne" => "" } }, { latitude: "" }, { longitude: "x" }, { latitude: ["14.05"] }].each do |override|
      map(mode: "new", name: "กล้องใหม่", latitude: "14.05", longitude: "100.05", **override)
      assert_map_refused
    end
  end

  test "a Gunpai camera maps to only one CCTV camera" do
    first = create_cctv_camera
    second = create_cctv_camera(name: "กล้องที่สอง")
    map mode: "existing", cctv_camera_id: first.id
    [{ mode: "existing", cctv_camera_id: second.id }, { mode: "new", name: "กล้องใหม่", latitude: "14.05", longitude: "100.05" }].each do |choice|
      map(**choice)
      assert_redirected_to gunpai_node_path(@node)
      assert_equal "กล้องนี้ถูกจับคู่แล้ว", shown_alert
    end
    assert_equal [first, 2], [CctvCamera.for_gunpai(@node.id, REF), CctvCamera.count]
    assert_not second.reload.gunpai_linked?
    assert_equal 1, @node.reload.histories.size
  end

  test "a CCTV camera serves only one Gunpai camera" do
    camera = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: OTHER_REF)
    map mode: "existing", cctv_camera_id: camera.id
    assert_equal "กล้องนี้ถูกจับคู่แล้ว", shown_alert
    assert_equal OTHER_REF, camera.reload.gunpai_camera_id
  end

  test "a camera outside the node's subdistrict is refused" do
    sign_in @system_admin
    outside = create_cctv_camera(longitude: 101.05)
    map mode: "existing", cctv_camera_id: outside.id
    assert_map_refused "กล้องอยู่นอกตำบลของโหนด Gunpai", cameras: 1
    map mode: "new", name: "กล้องใหม่", latitude: "14.05", longitude: "101.05"
    assert_map_refused "กล้องอยู่นอกตำบลของโหนด Gunpai", cameras: 1
  end

  test "staff cannot map" do
    camera = create_cctv_camera
    sign_in @staff
    map mode: "existing", cctv_camera_id: camera.id
    assert_redirected_to root_path
    assert_not camera.reload.gunpai_linked?
  end

  test "another organization cannot map even where the areas overlap" do
    camera = create_cctv_camera
    sign_in @outsider
    map mode: "existing", cctv_camera_id: camera.id
    assert_redirected_to gunpai_nodes_path
    assert_not camera.reload.gunpai_linked?
  end

  test "the camera must be one the editor may edit" do
    # The node is in an area this admin does not cover, and the camera belongs to another organization.
    @node.set(subdistrict_id: @other_subdistrict.id)
    camera = create_cctv_camera(user_id: @outsider.id, longitude: 101.05)
    [camera.id, BSON::ObjectId.new, "x", { "$ne" => "" }].each do |id|
      map mode: "existing", cctv_camera_id: id
      assert_map_refused "ไม่พบกล้องที่เลือก หรือคุณไม่มีสิทธิ์แก้ไขกล้องนั้น", cameras: 1
    end
  end

  test "refuses an unknown mode and a camera the node never reported" do
    map mode: "x"
    assert_map_refused
    map ref: "never", mode: "new", name: "กล้องใหม่", latitude: "14.05", longitude: "100.05"
    assert_map_refused "ไม่พบกล้องนี้ในรายการของโหนด"
  end

  test "unlinking a camera without a stream is refused" do
    camera = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF, stream_url: nil)
    map mode: "unlink"
    assert_redirected_to gunpai_node_path(@node)
    assert_equal "ใส่ URL สตรีมก่อนยกเลิกการจับคู่", shown_alert
    assert camera.reload.gunpai_linked?

    camera.update!(stream_url: "https://example.com/cam.m3u8")
    # A camera the node no longer reports can still be unlinked.
    @node.set(reported_cameras: [])
    map mode: "unlink"
    assert_nil shown_alert
    assert_equal [nil, nil], [camera.reload.gunpai_node_id, camera.gunpai_camera_id]
    assert_equal @admin.username, @node.reload.histories.last["actor"]
    map mode: "unlink"
    assert_equal "ไม่พบกล้องนี้ในรายการของโหนด", shown_alert
  end

  test "node page lists unmapped cameras first with prefilled values" do
    mapped = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    free = create_cctv_camera(name: "กล้องว่าง")
    create_cctv_camera(name: "กล้องนอกตำบล", longitude: 101.05)
    get gunpai_node_path(@node)
    assert_response :success
    rows = css_select("[data-gunpai-camera]")
    assert_equal [OTHER_REF, REF], rows.pluck("data-gunpai-camera")
    assert_includes rows.first.text, "ยังไม่จับคู่"
    assert_not_includes rows.last.text, "ยังไม่จับคู่"
    assert_includes rows.last.text, mapped.name
    assert_equal ["ลานจอดรถ", "14.05", "100.05"], %w[name latitude longitude].map { |name| rows.first.at_css("input[name=#{name}]")["value"] }
    assert_equal [free.id.to_s], rows.first.css("select[name=cctv_camera_id] option").pluck("value").compact_blank
  end

  test "node page still lists a mapped camera the node stopped reporting" do
    create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: "gone")
    get gunpai_node_path(@node)
    assert_select "[data-gunpai-camera=gone] input[name=mode][value=unlink]"
  end

  test "reported names are shown as text" do
    @node.set(reported_cameras: [reported_camera(title: "<script>alert(1)</script>")])
    get gunpai_node_path(@node)
    assert_includes response.body, "&lt;script&gt;alert(1)"
    assert_not_includes response.body, "<script>alert(1)"
  end

  test "camera pages handle a linked camera without a stream" do
    linked = create_cctv_camera(name: "ไม่มีสตรีม", gunpai_node_id: @node.id, gunpai_camera_id: REF, stream_url: nil)
    get cctv_cameras_path
    assert_response :success
    assert_select ".cctv-watch", count: 0
    assert_select "td", text: /ยังไม่มีภาพสด/
    get edit_cctv_camera_path(linked)
    assert_select "input[name='cctv_camera[stream_url]']:not([required])"
    patch cctv_camera_path(linked), params: { cctv_camera: { name: "ชื่อใหม่", stream_url: "", stream_type: "" } }
    assert_redirected_to cctv_cameras_path
    assert_equal "ชื่อใหม่", linked.reload.name

    ordinary = create_cctv_camera
    get cctv_cameras_path
    assert_select ".cctv-watch", count: 1, text: /ดูสด/
    get edit_cctv_camera_path(ordinary)
    assert_select "input[name='cctv_camera[stream_url]'][required]"
  end

  test "two people mapping the same Gunpai camera at once leave one mapping" do
    first = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    second = create_cctv_camera(name: "กล้องที่สอง")
    CctvCamera.stub(:for_gunpai, nil) { map mode: "existing", cctv_camera_id: second.id }
    assert_equal "กล้องนี้ถูกจับคู่แล้ว", shown_alert
    assert_equal first, CctvCamera.for_gunpai(@node.id, REF)
    assert_not second.reload.gunpai_linked?
    assert_empty @node.reload.histories
  end

  private

  # What the next page will show. The flash helper would also return the previous page's message.
  def shown_alert = session.dig("flash", "flashes", "alert")

  def map(ref: REF, **params)
    patch map_gunpai_node_camera_path(@node, ref), params:
  end

  def assert_map_refused(message = nil, cameras: 0)
    assert_redirected_to gunpai_node_path(@node)
    message ? assert_equal(message, shown_alert) : assert(shown_alert.present?)
    assert_equal [cameras, 0], [CctvCamera.count, CctvCamera.where(gunpai_camera_id: REF).count]
    assert_empty @node.reload.histories
  end
end
