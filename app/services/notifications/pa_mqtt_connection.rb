require "mqtt"

module Notifications
  class PaMqttConnection
    class Error < StandardError; end

    TEST_TIMEOUT = 8
    BROKER_REFUSALS = {
      "Connection refused: unacceptable protocol version" => "MQTT Server ไม่รองรับเวอร์ชันโปรโตคอลที่ระบบใช้",
      "Connection refused: client identifier rejected" => "MQTT Server ปฏิเสธ Client ID ของระบบ",
      "Connection refused: server unavailable" => "MQTT Server ยังไม่พร้อมรับการเชื่อมต่อ",
      "Connection refused: bad user name or password" => "MQTT Server ปฏิเสธชื่อผู้ใช้หรือรหัสผ่าน",
      "Connection refused: not authorised" => "MQTT Server ไม่อนุญาตให้บัญชีนี้เชื่อมต่อ"
    }.freeze

    def self.build(configuration)
      if configuration.is_a?(Hash)
        client = MQTT::Client.new(configuration.fetch(:host), configuration.except(:host))
        if configuration[:ssl]
          if configuration[:verify_host] == false
            client.ssl_context.verify_mode = OpenSSL::SSL::VERIFY_NONE
          else
            client.ssl_context.set_params
          end
        end
      elsif configuration
        uri = URI.parse(configuration)
        raise Error, "MQTT_URL ต้องระบุโฮสต์และขึ้นต้นด้วย mqtt:// หรือ mqtts://" unless %w[mqtt mqtts].include?(uri.scheme) && uri.host.present?

        client = MQTT::Client.new(configuration)
      else
        raise Error, "กรุณากรอก Host ของ MQTT Server หรือตั้งค่า MQTT_URL ของระบบ"
      end
      client.client_id = "smart-tambon-pa-#{SecureRandom.hex(4)}"
      client
    rescue URI::InvalidURIError
      raise Error, "รูปแบบ MQTT_URL ของระบบไม่ถูกต้อง"
    end

    def self.test(configuration)
      client = build(configuration)
      Timeout.timeout(TEST_TIMEOUT) { client.connect {} }
    rescue Timeout::Error, Errno::ETIMEDOUT
      raise Error, "MQTT Server ไม่ตอบกลับภายในเวลาที่กำหนด โปรดตรวจสอบ Host, Port และเครือข่าย"
    rescue SocketError
      raise Error, "ค้นหาที่อยู่ MQTT Server ไม่พบ โปรดตรวจสอบ Host และการตั้งค่า DNS"
    rescue Errno::ECONNREFUSED
      raise Error, "ไม่สามารถเปิดการเชื่อมต่อที่ Port นี้ได้ โปรดตรวจสอบว่า MQTT Server เปิดรับที่ Port ที่ระบุ"
    rescue OpenSSL::SSL::SSLError
      raise Error, "การเชื่อมต่อ TLS ไม่สำเร็จ โปรดตรวจสอบว่าเปิด TLS ตรงกับ Port และใบรับรองตรงกับ Host"
    rescue MQTT::ProtocolException => error
      raise Error, BROKER_REFUSALS.fetch(error.message, "MQTT Server ตอบกลับด้วยโปรโตคอลที่ไม่ถูกต้อง โปรดตรวจสอบ Port และการตั้งค่า TLS")
    rescue EOFError, Errno::ECONNRESET, Errno::EPIPE
      raise Error, "ปลายทางปิดการเชื่อมต่อก่อนตอบรับ MQTT โปรดตรวจสอบ Port และการตั้งค่า TLS"
    rescue MQTT::Exception, SystemCallError, IOError
      raise Error, "ไม่สามารถเชื่อมต่อ MQTT Server ได้ โปรดตรวจสอบเครือข่ายหรือไฟร์วอลล์ของเซิร์ฟเวอร์"
    ensure
      client.disconnect(false) if client&.connected?
    end
  end
end
