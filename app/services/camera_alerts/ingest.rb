module CameraAlerts
  # Stores one alert from a node exactly once, however often the edge repeats it. The pictures are stored before the
  # document, so a storage failure leaves no alert behind and the edge's retry still brings the picture.
  class Ingest
    class Invalid < StandardError; end
    class ImageTooLarge < StandardError; end

    Result = Struct.new(:alert, :duplicate, keyword_init: true)

    SCHEMA = 1
    MAX_IMAGE_SIZE = 5.megabytes
    MAX_BASE64_LENGTH = (MAX_IMAGE_SIZE / 3.0).ceil * 4
    MAX_NAME_LENGTH = 200
    MAX_MESSAGE_LENGTH = 1000
    # ISO 8601 with a mandatory zone: a local time without one would be off by hours.
    TIME_FORMAT = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?(Z|[+-](0\d|1[0-4]):[0-5]\d)\z/
    DUPLICATE_KEY = 11000

    def self.call(...) = new(...).call

    def initialize(node:, payload:)
      @node = node
      @payload = payload.to_h.stringify_keys
      @received_at = Time.current
    end

    def call
      event_id = text("event_id")
      raise Invalid, "ต้องระบุ event_id" if event_id.nil?

      existing = find(event_id)
      return Result.new(alert: existing, duplicate: true) if existing

      create(event_id, attributes, image_data)
    rescue ImageStore::InvalidImage => error
      raise Invalid, error.message
    end

    private

    def find(event_id) = CameraAlert.where(node_id: @node.id, event_id:).first

    def create(event_id, attributes, data)
      id = BSON::ObjectId.new
      keys = data ? ImageStore.store!(alert_id: id, node_id: @node.id, data:) : {}
      begin
        alert = CameraAlert.create!(_id: id, node_id: @node.id, organization_key: @node.organization_key, event_id:,
                                    received_at: @received_at, **attributes, **keys)
        Result.new(alert:, duplicate: false)
      rescue StandardError => error
        stored = stored_after(error, id, event_id)
        ImageStore.discard(*keys.values) unless stored&.id == id
        raise error unless stored

        Result.new(alert: stored, duplicate: stored.id != id)
      end
    end

    # A failed insert may still have been applied when only its reply was lost, so the database decides whether an alert
    # exists. When that lookup fails too, the original error is raised and the pictures stay: an alert may need them.
    def stored_after(error, id, event_id)
      duplicate_key = error.is_a?(Mongo::Error::OperationFailure) && error.code == DUPLICATE_KEY
      duplicate_key ? find(event_id) : CameraAlert.where(_id: id).first
    rescue StandardError
      raise error
    end

    def attributes
      raise Invalid, "รองรับเฉพาะ schema #{SCHEMA}" unless @payload["schema"] == SCHEMA
      raise Invalid, "level ต้องเป็น #{CameraAlert::LEVELS.join(', ')}" unless CameraAlert::LEVELS.include?(@payload["level"])

      { station_code: text("station_code"), camera_ref: text("camera_id"), camera_name: text("camera_name"),
        rule_name: text("rule_name"), message: text("message", MAX_MESSAGE_LENGTH), level: @payload["level"], occurred_at: }
    end

    def text(key, limit = MAX_NAME_LENGTH)
      value = @payload[key]
      return if value.nil?
      raise Invalid, "#{key} ต้องเป็นข้อความ" unless value.is_a?(String)

      value.scrub.strip.first(limit).presence
    end

    def occurred_at
      value = @payload["occurred_at"]
      raise ArgumentError unless value.is_a?(String) && TIME_FORMAT.match?(value)

      DateTime.iso8601(value).to_time
    rescue ArgumentError
      raise Invalid, "occurred_at ต้องเป็นเวลา ISO 8601 พร้อม timezone"
    end

    def image_data
      encoded = @payload["image_base64"]
      return if encoded.nil?
      raise Invalid, "image_base64 ต้องเป็นข้อความ" unless encoded.is_a?(String)

      too_large! if encoded.length > MAX_BASE64_LENGTH
      data = decode(encoded)
      too_large! if data.bytesize > MAX_IMAGE_SIZE
      data
    end

    def decode(encoded)
      Base64.strict_decode64(encoded)
    rescue ArgumentError
      raise Invalid, "image_base64 ไม่ใช่ base64 ที่ถูกต้อง"
    end

    def too_large! = raise(ImageTooLarge, "ภาพต้องมีขนาดไม่เกิน #{MAX_IMAGE_SIZE / 1.megabyte} MB")
  end
end
