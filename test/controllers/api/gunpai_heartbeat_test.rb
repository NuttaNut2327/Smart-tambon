require "test_helper"
require_relative "../../support/gunpai_fixtures"

class Api::GunpaiHeartbeatTest < ActionDispatch::IntegrationTest
  include GunpaiFixtures

  setup { create_gunpai_world }
  teardown { destroy_gunpai_world }

  test "heartbeat replaces the camera list and answers with the node name" do
    @node.set(reported_cameras: [reported_camera(camera_id: "old")])
    cameras = [reported_camera, reported_camera(camera_id: "676800000000000000000002", camera_name: "cam2", title: nil, latitude: nil, longitude: nil)]
    heartbeat cameras
    assert_response :ok
    assert_equal({ "node" => @node.name }, response.parsed_body)
    assert_in_delta Time.current, @node.reload.last_seen_at, 10.seconds
    assert @node.online?
    assert_equal cameras, @node.reported_cameras

    heartbeat []
    assert_response :ok
    assert_empty @node.reload.reported_cameras
  end

  test "accepts at most 200 cameras" do
    cameras = Array.new(201) { |index| reported_camera(camera_id: "camera#{index}") }
    heartbeat cameras
    assert_refused
    heartbeat cameras.first(200)
    assert_response :ok
    assert_equal 200, @node.reload.reported_cameras.size
  end

  test "stores only the contract's fields, cut to length" do
    heartbeat [reported_camera(title: " #{'ก' * 300}", password: "ลับ", rtsp: { url: "ลับ" })]
    assert_response :ok
    stored = @node.reload.reported_cameras.sole
    assert_equal reported_camera.keys.sort, stored.keys.sort
    assert_equal "ก" * 200, stored["title"]
  end

  test "refuses fields of the wrong type" do
    [nil, {}, "x", [nil], ["cam1"], [[]]].each { |cameras| assert_heartbeat_refused cameras }
    [nil, "", " ", 5, { "$ne" => "" }, ["a"], "a/b", "a.b", "a" * 201].each { |id| assert_heartbeat_refused [reported_camera(camera_id: id)] }
    %i[station_code camera_name title].each do |field|
      [5, ["a"], { "$gt" => "" }].each { |value| assert_heartbeat_refused [reported_camera(field => value)] }
    end
    %i[latitude longitude].each do |field|
      ["14.05", [14], { "$gt" => 0 }, true].each { |value| assert_heartbeat_refused [reported_camera(field => value)] }
    end
    [nil, 2, "1"].each do |schema|
      send_heartbeat({ schema:, cameras: [] })
      assert_refused
    end
  end

  test "a position that cannot exist is left out instead of taking the node offline" do
    heartbeat [reported_camera(latitude: 91)]
    assert_response :ok
    assert_equal [nil, nil], @node.reload.reported_cameras.sole.values_at("latitude", "longitude")
    send_heartbeat('{"schema":1,"cameras":[{"camera_id":"a","latitude":1e999,"longitude":100}]}')
    assert_response :ok
    assert_equal [nil, nil], @node.reload.reported_cameras.sole.values_at("latitude", "longitude")
  end

  # JSON can escape half of a surrogate pair, which becomes text that is not valid UTF-8.
  test "broken characters never cause a server error" do
    send_heartbeat('{"schema":1,"cameras":[{"camera_id":"a\\udc00"}]}')
    assert_refused
    send_heartbeat('{"schema":1,"cameras":[{"camera_id":"a","title":"x\\udc00"}]}')
    assert_response :ok
    assert @node.reload.reported_cameras.sole["title"].start_with?("x")
  end

  test "a camera listed twice is kept once" do
    heartbeat [reported_camera, reported_camera(title: "ซ้ำ")]
    assert_response :ok
    assert_equal ["ประตูโรงสูบน้ำ"], @node.reload.reported_cameras.pluck("title")
  end

  test "heartbeat never changes a mapped camera" do
    camera = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: reported_camera["camera_id"])
    before = camera.reload.attributes
    heartbeat [reported_camera(title: "ชื่ออื่น", latitude: 14.09, longitude: 100.09)]
    assert_response :ok
    assert_equal before, camera.reload.attributes
  end

  test "renaming cam1 keeps the mapping" do
    camera = create_cctv_camera(gunpai_node_id: @node.id, gunpai_camera_id: reported_camera["camera_id"])
    heartbeat [reported_camera(camera_name: "cam7")]
    assert_response :ok
    assert_equal "cam7", @node.reload.reported_cameras.sole["camera_name"]
    assert_equal camera, CctvCamera.for_gunpai(@node.id, reported_camera["camera_id"])
  end

  test "heartbeat works after the responsible user became invalid" do
    organization_key = @node.organization_key
    @staff.update!(organization_key: @outsider.organization_key)
    assert_not @node.reload.valid?
    heartbeat [reported_camera]
    assert_response :ok
    assert_equal [organization_key, 1], [@node.reload.organization_key, @node.reported_cameras.size]
    assert @node.online?
  end

  test "refuses a wrong or revoked token" do
    heartbeat [reported_camera], token: "wrong"
    assert_refused 401
    @node.revoke!
    heartbeat [reported_camera]
    assert_refused 401
  end

  private

  def heartbeat(cameras, token: @token) = send_heartbeat({ schema: 1, cameras: }, token:)

  def send_heartbeat(body, token: @token)
    put api_gunpai_heartbeat_path, params: body.is_a?(String) ? body : body.to_json,
                                   headers: { "Content-Type" => "application/json", "Authorization" => "Bearer #{token}" }
  end

  def assert_heartbeat_refused(cameras)
    heartbeat cameras
    assert_refused message: cameras.inspect
  end

  def assert_refused(status = 422, message: nil)
    assert_equal status, response.status, message
    assert response.parsed_body["error"].present?
    assert_nil @node.reload.last_seen_at
    assert_empty @node.reported_cameras
  end
end
