require "test_helper"
require "minitest/mock"

class NotificationsServiceTest < ActiveSupport::TestCase
  test "call delegates event delivery to the dispatcher" do
    dispatcher = Object.new
    received = nil
    dispatcher.define_singleton_method(:dispatch) { |**arguments| received = arguments; [:sent] }

    Notifications::Dispatcher.stub(:new, dispatcher) do
      result = Notifications::Service.call(
        organization_key: "org-1",
        event: "incident.created",
        variables: { "title" => "ไฟไหม้" },
        resource_id: "incident-1"
      )
      assert_equal [:sent], result
    end

    assert_equal "incident.created", received[:tag]
    assert_equal({ "title" => "ไฟไหม้" }, received[:variables])
    assert_equal "incident-1", received[:incident_id]
  end

  test "publish uses the shared provider sender" do
    channel = Struct.new(:kind).new("line")
    sender = Object.new
    received = nil
    sender.define_singleton_method(:deliver) { |text, **arguments| received = [text, arguments]; true }

    Notifications::Senders.stub(:for, sender) do
      assert Notifications::Service.publish(channel: channel, text: "ข้อความ", event: "broadcast", data: { title: "ข่าว" })
    end

    assert_equal ["ข้อความ", { tag: "broadcast", data: { title: "ข่าว" } }], received
  end

  test "PA publishing uses the configured broker and verifies TLS certificates" do
    setting = NotificationSetting.new(pa_mqtt_host: "pa.example.test", pa_mqtt_port: "8884", pa_mqtt_username: "publisher")
    setting.assign_pa_mqtt_password("pa-password")
    target = "tambon/A/pi-01/commands"
    channel = Struct.new(:kind, :target).new("pa_mqtt", target)
    context = OpenSSL::SSL::SSLContext.new
    client = Struct.new(:client_id, :ssl_context) do
      def connect = yield self
    end.new(nil, context)
    published = nil
    client.define_singleton_method(:publish) { |*arguments| published = arguments }

    build_client = lambda do |host, options|
      assert_equal "pa.example.test", host
      assert_equal({ port: 8884, ssl: true, verify_host: true, username: "publisher", password: "pa-password" }, options)
      client
    end

    MQTT::Client.stub(:new, build_client) do
      assert_equal target, Notifications::Service.publish(channel:, setting:, text: "ข่าว", event: "broadcast",
                                                         data: { audio_url: "https://example.test/audio.mp3" })
    end

    assert_equal OpenSSL::SSL::VERIFY_PEER, context.verify_mode
    topic, payload, retain, qos = published
    assert_equal target, topic
    assert_equal({ "text" => "ข่าว", "lang" => "th" }, JSON.parse(payload))
    assert_equal [true, 1], [retain, qos]
  end

  test "PA configuration falls back to MQTT_URL when no custom host is saved" do
    setting = NotificationSetting.new
    url = "mqtt://legacy.example.test:1883"
    ENV.stub(:[], ->(key) { assert_equal "MQTT_URL", key; url }) do
      assert setting.kind_available?("pa_mqtt")
      assert_equal url, setting.pa_mqtt_connection
    end
  end

  test "each optional PA speech setting is sent without adding the other field" do
    setting = NotificationSetting.new(pa_mqtt_host: "pa.example.test")
    channel = Struct.new(:kind, :target).new("pa_mqtt", "smarttambon/550513/1")
    payloads = []
    mqtt = Object.new
    mqtt.define_singleton_method(:connect) { |&block| block.call(self) }
    mqtt.define_singleton_method(:publish) { |topic, payload, *| payloads << [topic, JSON.parse(payload)] }

    Notifications::PaMqttConnection.stub(:build, mqtt) do
      [{ speed: 125 }, { repeat: 3 }].each do |data|
        Notifications::Service.publish(channel:, setting:, text: "ประกาศด่วน", event: "broadcast", data:)
      end
    end

    assert_equal [
      [channel.target, { "text" => "ประกาศด่วน", "lang" => "th", "speed" => 125 }],
      [channel.target, { "text" => "ประกาศด่วน", "lang" => "th", "repeat" => 3 }]
    ], payloads
  end

  test "an MQTTS address enables TLS with either an inline port or the port field" do
    setting = NotificationSetting.new(pa_mqtt_host: "mqtts://pa.example.test", pa_mqtt_port: "58883", pa_mqtt_tls: false)
    assert setting.valid?
    assert_equal({ host: "pa.example.test", port: 58_883, ssl: true, verify_host: true, username: nil, password: nil }, setting.pa_mqtt_connection)

    setting.pa_mqtt_host = "mqtts://[2001:db8::1]:8883"
    assert_not setting.valid?
    assert_includes setting.errors.full_messages, "Port ในที่อยู่ mqtts:// ต้องตรงกับช่อง Port หรือเว้นช่อง Port ไว้"

    setting.pa_mqtt_port = nil
    assert setting.valid?
    assert_equal ["2001:db8::1", 8883], setting.pa_mqtt_connection.values_at(:host, :port)

    setting.pa_mqtt_host = "mqtts://publisher:sample-password@pa.example.test"
    assert_not setting.valid?
  end
end
