require "test_helper"
require_relative "../support/gunpai_fixtures"

class CctvCameraTest < ActiveSupport::TestCase
  include GunpaiFixtures

  REF = "676800000000000000000001"

  setup { create_gunpai_world }
  teardown { destroy_gunpai_world }

  test "ordinary cameras still need a stream" do
    camera = build_camera
    assert_not camera.valid?
    assert_equal %i[stream_type stream_url], camera.errors.attribute_names.sort

    [{ gunpai_node_id: @node.id }, { gunpai_camera_id: REF }, { gunpai_node_id: @node.id, gunpai_camera_id: " " }].each do |half|
      assert_not build_camera(**half).valid?, half.inspect
    end

    linked = build_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    assert linked.gunpai_linked?
    assert linked.valid?, linked.errors.full_messages.to_sentence
  end

  test "an rtsp URL is still refused on a linked camera" do
    camera = build_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF, stream_url: "rtsp://10.0.0.5/live", stream_type: "hls")
    assert_not camera.valid?
    assert_equal [:stream_url], camera.errors.attribute_names
  end

  test "a linked camera with a stream still needs a known stream type" do
    camera = build_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF, stream_url: "https://example.com/watch")
    assert_not camera.valid?
    assert_equal [:stream_type], camera.errors.attribute_names
  end

  test "a linked camera without a stream keeps no stream type" do
    camera = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    camera.update!(stream_url: "", stream_type: "bogus")
    assert_nil camera.reload.stream_type
    assert_nil camera.as_map_json[:stream_type_label]
  end

  test "cameras without a mapping never conflict with each other" do
    cameras = [create_cctv_camera, create_cctv_camera, create_cctv_camera(gunpai_camera_id: "")]
    # Documents written before the mapping existed have neither field.
    legacy = 2.times.map do
      id = BSON::ObjectId.new
      CctvCamera.collection.insert_one(cameras.first.attributes.except("gunpai_node_id", "gunpai_camera_id").merge("_id" => id))
      CctvCamera.find(id)
    end
    legacy.each { |camera| camera.update!(name: "แก้ชื่อ") }
    assert_equal 5, CctvCamera.count
    assert(legacy.none?(&:gunpai_linked?))
  end

  test "the database keeps one CCTV camera per Gunpai camera" do
    create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    error = assert_raises(Mongo::Error::OperationFailure) { create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF) }
    assert_equal 11000, error.code
    other = GunpaiNode.create!(name: "โหนดสอง", subdistrict_id: @subdistrict.id, responsible_user_id: @staff.id)
    assert create_cctv_camera(gunpai_node_id: other.id, gunpai_camera_id: REF)
  end

  test "for_gunpai finds only an exact mapping" do
    camera = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    create_cctv_camera
    assert_equal camera, CctvCamera.for_gunpai(@node.id, REF)
    [nil, "", " ", "other", { "$ne" => "" }, [REF]].each { |ref| assert_nil CctvCamera.for_gunpai(@node.id, ref), ref.inspect }
    assert_nil CctvCamera.for_gunpai(BSON::ObjectId.new, REF)
    assert_nil CctvCamera.for_gunpai(nil, REF)
  end

  test "looking up a mapping uses its index" do
    create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    [REF, { "$in" => [REF, "other"] }].each do |ref|
      plan = CctvCamera.where(gunpai_node_id: @node.id, gunpai_camera_id: ref).explain.dig("queryPlanner", "winningPlan").to_json
      assert_includes plan, "gunpai_node_id_1_gunpai_camera_id_1", ref.inspect
      assert_not_includes plan, "COLLSCAN"
    end
  end

  test "a linked camera must be in the node's subdistrict" do
    camera = build_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF, longitude: 101.05)
    assert_not camera.valid?
    assert_equal ["กล้องอยู่นอกตำบลของโหนด Gunpai"], camera.errors[:base]

    linked = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    assert_not linked.update(longitude: 101.05)
    # Moving the node must not make its cameras impossible to edit.
    @node.set(subdistrict_id: @other_subdistrict.id)
    assert linked.reload.update(name: "ชื่อใหม่")
  end

  test "an alert takes its camera from the mapping at read time" do
    alert = CameraAlert.create!(node_id: @node.id, organization_key: @node.organization_key, event_id: "1", level: "warning",
                                camera_ref: REF, camera_name: "cam1", occurred_at: Time.current, received_at: Time.current)
    assert_equal [nil, "cam1"], [alert.cctv_camera, alert.camera_label]
    @node.set(reported_cameras: [reported_camera])
    assert_equal "ประตูโรงสูบน้ำ", alert.camera_label
    @node.set(reported_cameras: [reported_camera(title: nil)])
    assert_equal "cam1", alert.camera_label

    camera = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: REF)
    assert_equal [camera, "กล้องเดิม"], [alert.cctv_camera, alert.camera_label]

    alert.camera_ref = nil
    assert_equal [nil, "cam1"], [alert.cctv_camera, alert.camera_label]
  end

  private

  def build_camera(**attributes)
    CctvCamera.new(user_id: @staff.id, name: "กล้องทดสอบ", latitude: 14.05, longitude: 100.05, **attributes)
  end
end
