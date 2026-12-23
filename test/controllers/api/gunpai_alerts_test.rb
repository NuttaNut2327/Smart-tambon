require "test_helper"
require "minitest/mock"
require "vips"
require_relative "../../support/gunpai_fixtures"
require_relative "../../support/object_store_stub"

class Api::GunpaiAlertsTest < ActionDispatch::IntegrationTest
  include GunpaiFixtures
  include ObjectStoreStub

  setup do
    create_gunpai_world
    stub_object_store
  end

  teardown do
    restore_object_store
    destroy_gunpai_world
  end

  test "stores an alert with its picture and marks the node online" do
    post_alert payload
    assert_response :created
    alert = CameraAlert.first
    assert_equal({ "status" => "accepted", "id" => alert.id.to_s }, response.parsed_body)
    assert_equal 1, CameraAlert.count
    assert_equal [@node.id, @node.organization_key, "pending"], [alert.node_id, alert.organization_key, alert.status]
    assert_equal @node, alert.node
    assert_equal %w[676900000000000000000001 C000102 676800000000000000000001 cam1 warning],
                 [alert.event_id, alert.station_code, alert.camera_ref, alert.camera_name, alert.level]
    assert_equal ["พื้นที่หวงห้ามนอกเวลา", "พบคนในเขตโรงสูบน้ำ"], [alert.rule_name, alert.message]
    assert_equal Time.iso8601("2026-12-23T22:14:05+07:00"), alert.occurred_at
    assert_in_delta Time.current, alert.received_at, 10.seconds

    base = "camera_alerts/#{@node.id}/#{alert.id}"
    assert_equal ["#{base}.jpg", "#{base}_thumb.webp"], [alert.image_key, alert.thumbnail_key]
    assert_equal [alert.image_key, alert.thumbnail_key].sort, @stored_objects.keys.sort
    assert_equal jpeg, CameraAlerts::ImageStore.read(alert.image_key).b
    assert_equal "image/webp", Marcel::MimeType.for(StringIO.new(@stored_objects[alert.thumbnail_key]))
    assert @node.reload.online?
  end

  test "ignores fields outside the contract" do
    post_alert payload(data: { person: "ชื่อลับ" }, finding: "ข้อมูลลับ", status: "confirmed", organization_key: "other")
    assert_response :created
    stored = CameraAlert.first.attributes
    assert_empty stored.keys & %w[data finding]
    assert_no_match(/ลับ/, stored.to_s)
    assert_equal ["pending", @node.organization_key], stored.values_at("status", "organization_key")
  end

  test "a repeated event returns the first alert" do
    post_alert payload
    id = response.parsed_body["id"]
    @node.set(last_seen_at: 1.hour.ago)
    post_alert payload
    assert_response :ok
    assert_equal({ "status" => "duplicate", "id" => id }, response.parsed_body)
    assert_equal [1, 2], [CameraAlert.count, @stored_objects.size]
    assert @node.reload.online?
  end

  test "two nodes may send the same event id" do
    other = GunpaiNode.create!(name: "โหนดสอง", subdistrict_id: @subdistrict.id, responsible_user_id: @staff.id)
    [@token, other.issue_token!].each do |token|
      post_alert payload, token: token
      assert_response :created
    end
    assert_equal 2, CameraAlert.count
  end

  test "refuses a wrong, missing, query string or revoked token" do
    post_alert payload, token: "wrong"
    assert_refused 401
    post_alert payload, token: nil
    assert_refused 401
    post_alert payload, token: nil, path: "#{api_gunpai_alerts_path}?token=#{@token}"
    assert_refused 401
    post_alert "{broken", token: "wrong"
    assert_refused 401
    @node.revoke!
    post_alert payload
    assert_refused 401
    assert_equal({ "error" => "unauthorized" }, response.parsed_body)
    assert_nil @node.reload.last_seen_at
  end

  test "accepts an alert after the responsible user became invalid" do
    organization_key = @node.organization_key
    @staff.update!(organization_key: @outsider.organization_key)
    post_alert payload
    assert_response :created
    assert_equal organization_key, CameraAlert.first.organization_key
    assert_equal organization_key, @node.reload.organization_key
    assert @node.online?
  end

  test "accepts an unmapped camera and an alert without a picture" do
    post_alert payload(camera_id: nil, image_base64: nil)
    assert_response :created
    alert = CameraAlert.first
    assert_nil alert.camera_ref
    assert_nil alert.image_key
    assert_nil alert.thumbnail_key
    assert_empty @stored_objects
  end

  test "refuses a damaged picture" do
    png = Vips::Image.black(8, 8).pngsave_buffer
    empty_jpeg = "\xFF\xD8\xFF\xD9".b
    [Base64.strict_encode64("not a jpeg"), Base64.strict_encode64(png), Base64.strict_encode64(empty_jpeg),
     "%%%", Base64.encode64(jpeg), "", 5].each do |image|
      post_alert payload(image_base64: image)
      assert_refused 422
    end
  end

  test "limits the decoded picture to 5 MB" do
    [1, 1.megabyte].each do |extra|
      post_alert payload(image_base64: Base64.strict_encode64(padded_jpeg(5.megabytes + extra)))
      assert_refused 413
    end
    post_alert payload(image_base64: Base64.strict_encode64(padded_jpeg(5.megabytes)))
    assert_response :created
  end

  test "refuses bad fields" do
    [{ schema: 2 }, { schema: nil }, { event_id: nil }, { event_id: " " }, { event_id: { "$ne" => "" } }, { level: "x" }, { level: nil },
     { message: ["a"] }, { occurred_at: nil }, { occurred_at: "yesterday" }, { occurred_at: "2026-12-23T22:14:05" }, { occurred_at: 1_700_000_000 },
     { occurred_at: "2026-02-30T22:14:05+07:00" }, { occurred_at: "2026-12-23T22:14:05+99:00" }].each do |override|
      post_alert payload(**override)
      assert_refused 422
    end
    post_alert payload.except(:event_id)
    assert_refused 422
  end

  test "refuses a body that is not a JSON object" do
    ["", "{", "[]", "\"text\"", "null", "{\"message\": \"\xFF\"}"].each do |body|
      post_alert body
      assert_refused 422
    end
  end

  test "neither the picture nor the token reaches the log or an error" do
    marker = "SECRETPICTURE#{SecureRandom.hex(8)}"
    log = StringIO.new
    logger = ActiveSupport::Logger.new(log, level: :debug)
    Rails.logger.broadcast_to(logger)
    post_alert payload(image_base64: marker)
    assert_refused 422
    assert_not_includes response.body, marker
    post_alert "{\"image_base64\": \"#{marker}\", broken"
    assert_refused 422
    assert_not_includes response.body, marker
    post_alert payload(image_base64: marker), token: nil, path: "#{api_gunpai_alerts_path}?token=#{@token}"
    assert_refused 401

    assert_includes log.string, "Api::Gunpai::AlertsController"
    assert_not_includes log.string, marker
    assert_not_includes log.string, @token
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end

  test "keeps nothing while the picture store is down and accepts the retry" do
    image_client.stub_responses(:put_object, Seahorse::Client::NetworkingError.new(StandardError.new("down")))
    post_alert payload
    assert_refused 503

    restore_object_store
    stub_object_store
    post_alert payload
    assert_response :created
    assert_equal 2, @stored_objects.size
    assert CameraAlert.first.image_key.present?
  end

  # The edge gives up after 10 seconds. This server accepts connections but never reads or answers, and the picture is too
  # large for the network buffers, so writing it hangs as well.
  test "answers within ten seconds when the picture store hangs" do
    body = payload(image_base64: Base64.strict_encode64(padded_jpeg(5.megabytes))).to_json
    with_hanging_store do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      post_alert body
      assert_refused 503
      assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 9
    end
  end

  test "a slow cleanup is cut off and the original error is still reported" do
    image_client.stub_responses(:delete_object, ->(_context) { sleep 2; {} })
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    CameraAlert.stub(:create!, ->(*) { raise Mongo::Error::SocketError, "insert failed" }) do
      error = assert_raises(Mongo::Error::SocketError) { CameraAlerts::Ingest.call(node: @node, payload:) }
      assert_match(/insert failed/, error.message)
    end
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 3.7
  end

  test "a picture that is left behind is logged without its key" do
    image_client.stub_responses(:put_object, "InternalError")
    image_client.stub_responses(:delete_object, "InternalError")
    log = StringIO.new
    Rails.stub(:logger, Logger.new(log)) { assert_raises(CameraAlerts::ImageStore::Unavailable) { CameraAlerts::Ingest.call(node: @node, payload:) } }
    assert_match(/left behind: CameraAlerts::ImageStore::Unavailable/, log.string)
    assert_no_match(/camera_alerts\//, log.string)
  end

  test "removes the original when its thumbnail cannot be stored" do
    image_client.stub_responses(:put_object, lambda { |context|
      next "InternalError" if context.params[:key].end_with?(".webp")

      @stored_objects[context.params[:key]] = context.params[:body]
      {}
    })
    post_alert payload
    assert_refused 503
  end

  test "removes the pictures when the alert cannot be saved" do
    CameraAlert.stub(:create!, ->(*) { raise Mongo::Error::SocketError, "down" }) { post_alert payload }
    assert_refused 503
  end

  test "an insert whose reply is lost keeps the alert and its pictures" do
    create = CameraAlert.method(:create!)
    reply_lost = lambda do |**attributes|
      create.call(attributes)
      raise Mongo::Error::SocketError, "reply lost"
    end
    CameraAlert.stub(:create!, reply_lost) { post_alert payload }
    assert_response :created
    alert = CameraAlert.first
    assert_equal({ "status" => "accepted", "id" => alert.id.to_s }, response.parsed_body)
    assert_pictures_kept alert

    post_alert payload
    assert_response :ok
    assert_equal({ "status" => "duplicate", "id" => alert.id.to_s }, response.parsed_body)
    assert_pictures_kept alert
  end

  # The driver may repeat an insert whose first reply was lost, and then reports our own document as the duplicate.
  test "a duplicate error caused by our own insert is still an accepted alert" do
    create = CameraAlert.method(:create!)
    inserted_twice = ->(**attributes) { 2.times { create.call(attributes) } }
    CameraAlert.stub(:create!, inserted_twice) { post_alert payload }
    assert_response :created
    assert_equal "accepted", response.parsed_body["status"]
    assert_pictures_kept CameraAlert.first
  end

  test "keeps the pictures when it cannot tell whether the alert was saved" do
    where = CameraAlert.method(:where)
    down = false
    lookup = ->(*args, **options) { down ? raise(Mongo::Error::SocketError, "lookup failed") : where.call(*args, **options) }
    insert = lambda do |**|
      down = true
      raise Mongo::Error::SocketError, "insert failed"
    end
    CameraAlert.stub(:create!, insert) do
      CameraAlert.stub(:where, lookup) do
        error = assert_raises(Mongo::Error::SocketError) { CameraAlerts::Ingest.call(node: @node, payload: payload) }
        assert_match(/insert failed/, error.message)
        assert_equal 2, @stored_objects.size

        down = false
        post_alert payload
        assert_response 503
        assert_equal 4, @stored_objects.size
      end
    end
  end

  test "an edge clock ahead of time is accepted and is not late" do
    post_alert payload(occurred_at: 1.hour.from_now.iso8601)
    assert_response :created
    assert_not CameraAlert.first.late?
  end

  test "an alert is late when received more than five minutes after it occurred" do
    now = Time.current
    assert_not CameraAlert.new(occurred_at: now - 5.minutes, received_at: now).late?
    assert CameraAlert.new(occurred_at: now - 5.minutes - 1.second, received_at: now).late?
  end

  test "cuts long text and still recognizes the repeat" do
    long = payload(event_id: "e" * 300, camera_name: "ก" * 300, message: "ข" * 1500, image_base64: nil)
    post_alert long
    assert_response :created
    alert = CameraAlert.first
    assert_equal [200, 200, 1000], [alert.event_id, alert.camera_name, alert.message].map(&:length)
    post_alert long
    assert_response :ok
  end

  test "simultaneous repeats keep one alert and one set of objects" do
    results = 2.times.map { Thread.new { CameraAlerts::Ingest.call(node: @node, payload: payload) } }.map(&:value)
    assert_equal [false, true], results.map(&:duplicate).sort_by { |value| value ? 1 : 0 }
    assert_equal 1, CameraAlert.count
    assert_equal 2, @stored_objects.size
  end

  # Forces the overlap the test above only makes likely: the repeat finishes while the first is storing its picture.
  test "a repeat that finishes first wins and the other removes its own objects" do
    winner = nil
    store = CameraAlerts::ImageStore.method(:store!)
    overlapping = lambda do |**options|
      store.call(**options).tap do
        if winner.nil?
          winner = :running
          winner = CameraAlerts::Ingest.call(node: @node, payload: payload)
        end
      end
    end
    loser = CameraAlerts::ImageStore.stub(:store!, overlapping) { CameraAlerts::Ingest.call(node: @node, payload: payload) }

    assert_equal [false, true], [winner.duplicate, loser.duplicate]
    assert_equal winner.alert, loser.alert
    assert_equal [winner.alert.image_key, winner.alert.thumbnail_key].sort, @stored_objects.keys.sort
  end

  test "alerts are visible only inside the organization" do
    post_alert payload
    assert_equal [1, 0, 1], [@staff, @outsider, @system_admin].map { |user| CameraAlert.visible_to(user).count }
  end

  private

  def payload(**overrides)
    { schema: 1, event_id: "676900000000000000000001", station_code: "C000102", camera_id: "676800000000000000000001",
      camera_name: "cam1", rule_name: "พื้นที่หวงห้ามนอกเวลา", message: "พบคนในเขตโรงสูบน้ำ", level: "warning",
      occurred_at: "2026-12-23T22:14:05+07:00", image_base64: Base64.strict_encode64(jpeg) }.merge(overrides)
  end

  def jpeg = @jpeg ||= Vips::Image.black(64, 48, bands: 3).add([40, 120, 80]).cast(:uchar).jpegsave_buffer

  # Decoders ignore bytes after the end of a JPEG, so padding gives an exact size.
  def padded_jpeg(size) = jpeg + ("\0" * (size - jpeg.bytesize)).b

  def post_alert(body, token: @token, path: api_gunpai_alerts_path)
    headers = { "Content-Type" => "application/json" }
    headers["Authorization"] = "Bearer #{token}" if token
    post path, params: body.is_a?(String) ? body : body.to_json, headers: headers
  end

  def assert_refused(status)
    assert_response status
    assert_equal "application/json", response.media_type
    assert response.parsed_body["error"].present?
    assert_equal [0, 0], [CameraAlert.count, @stored_objects.size]
  end

  def assert_pictures_kept(alert)
    assert_equal 1, CameraAlert.count
    assert_equal [alert.image_key, alert.thumbnail_key].sort, @stored_objects.keys.sort
  end

  def with_hanging_store
    server = TCPServer.new("127.0.0.1", 0)
    endpoint, ENV["MINIO_ENDPOINT"] = ENV["MINIO_ENDPOINT"], "http://127.0.0.1:#{server.addr[1]}"
    CameraAlerts::ImageStore.instance_variable_set(:@client, nil)
    yield
  ensure
    ENV["MINIO_ENDPOINT"] = endpoint
    server&.close
  end

  def image_client = CameraAlerts::ImageStore.instance_variable_get(:@client)
end
