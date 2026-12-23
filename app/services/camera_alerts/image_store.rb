require "aws-sdk-s3"

module CameraAlerts
  # Keeps alert pictures as private MinIO objects: the original JPEG plus a WebP thumbnail for the inbox.
  class ImageStore
    class InvalidImage < StandardError; end
    class Unavailable < StandardError; end

    STORAGE_ERRORS = [Aws::S3::Errors::ServiceError, Seahorse::Client::NetworkingError].freeze

    def self.store!(alert_id:, node_id:, data:)
      raise InvalidImage, "ภาพต้องเป็นไฟล์ JPEG" unless Marcel::MimeType.for(StringIO.new(data)) == "image/jpeg"

      thumbnail = ImageLibrary.convert(data)[:thumbnail]
      base = "camera_alerts/#{node_id}/#{alert_id}"
      keys = { image_key: "#{base}.jpg", thumbnail_key: "#{base}_thumb.webp" }
      begin
        put!(keys[:image_key], data, "image/jpeg")
        put!(keys[:thumbnail_key], thumbnail, "image/webp")
      rescue Unavailable
        # A failed request may still have stored its object, so both keys are removed.
        discard(*keys.values)
        raise
      end
      keys
    rescue ImageLibrary::InvalidUpload => error
      raise InvalidImage, error.message
    end

    def self.read(key)
      guard { client.get_object(bucket:, key:).body.read }
    end

    def self.delete(*keys)
      guard { keys.compact.each { |key| client.delete_object(bucket:, key:) } }
    end

    # Best effort cleanup after a failure, so the original error is the one reported.
    def self.discard(*keys)
      keys.compact.each do |key|
        delete(key)
      rescue Unavailable => error
        Rails.logger.warn("Camera alert picture #{key} was left behind: #{error.message}")
      end
    end

    def self.put!(key, body, content_type)
      guard { client.put_object(bucket:, key:, body:, content_type:) }
    end

    def self.guard
      yield
    rescue *STORAGE_ERRORS => error
      Rails.logger.error("Camera alert picture store failed: #{error.class}")
      raise Unavailable, "ที่เก็บภาพขัดข้องชั่วคราว"
    end

    def self.client
      @client ||= Aws::S3::Client.new(
        endpoint: ENV.fetch("MINIO_ENDPOINT", "http://minio:9000"),
        access_key_id: ENV.fetch("MINIO_ACCESS_KEY", "minioadmin"),
        secret_access_key: ENV.fetch("MINIO_SECRET_KEY", "minioadmin123"),
        region: ENV.fetch("MINIO_REGION", "us-east-1"),
        force_path_style: true
      )
    end

    def self.bucket
      ENV.fetch("MINIO_BUCKET", "smart-tambon-incidents")
    end

    private_class_method :put!, :guard, :client, :bucket
  end
end
