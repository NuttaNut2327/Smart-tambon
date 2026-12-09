require "aws-sdk-s3"
require "ipaddr"

module Broadcasts
  # Broadcast media lives in MinIO. Webhooks and services such as Meta can fetch it through
  # signed, expiring public links (/broadcast_media/:token).
  module Media
    LINK_TTL = 7.days
    MAX_PA_CLIP_SIZE = 5.megabytes
    class InvalidPaClip < StandardError; end
    class InvalidPaMediaUrl < StandardError; end

    def self.public_url(broadcast, kind)
      record = broadcast.public_send(kind)
      return unless record

      token = verifier.generate({ "id" => broadcast.id.to_s, "kind" => kind.to_s, "file" => record["id"] }, expires_in: LINK_TTL)
      "#{base_url}/broadcast_media/#{token}"
    end

    def self.resolve(token)
      payload = verifier.verified(token)
      return unless payload.is_a?(Hash)

      if payload["kind"] == "pa_clip"
        clip = BroadcastIntro.where(id: payload["id"]).first
        return clip&.media&.merge("filename" => "pa-clip.mp3", "no_store" => true)
      end
      return unless %w[audio image].include?(payload["kind"])

      broadcast = Broadcast.where(id: payload["id"]).first
      record = broadcast&.public_send(payload["kind"])
      record if record && record["id"] == payload["file"]
    end

    def self.public_pa_clip_urls(clips)
      url = pa_media_base_url
      clips.transform_values do |clip|
        token = verifier.generate({ "id" => clip.id.to_s, "kind" => "pa_clip" }, expires_in: LINK_TTL)
        "#{url}#{Rails.application.routes.url_helpers.broadcast_media_path(token: token)}"
      end
    end

    def self.store(broadcast, kind, data:, content_type:, filename:)
      extension = { "audio/mpeg" => "mp3", "image/png" => "png", "image/jpeg" => "jpg", "image/webp" => "webp" }.fetch(content_type, "bin")
      upload = ActionDispatch::Http::UploadedFile.new(tempfile: Tempfile.new(["broadcast", ".#{extension}"]).tap { |file| file.binmode; file.write(data); file.rewind },
                                                      filename:, type: content_type)
      record = kind.to_s == "audio" ? store_audio(broadcast, upload, content_type, data) : IncidentPhotoUploadService.store!(prefix: "broadcasts/#{broadcast.id}", upload:)
      previous = broadcast.public_send(kind)
      broadcast.set(kind => record)
      IncidentPhotoUploadService.delete_photo(previous) if previous
      record
    end

    # Audio isn't an image, so it skips the image validation and is written straight to the bucket.
    def self.store_audio(broadcast, upload, content_type, data)
      key = "broadcasts/#{broadcast.id}/voice-#{SecureRandom.hex(6)}.mp3"
      store_audio_object(key, upload, content_type)
      { "id" => SecureRandom.uuid, "key" => key, "filename" => upload.original_filename, "content_type" => content_type,
        "byte_size" => data.bytesize, "sha256" => Digest::SHA256.hexdigest(data), "uploaded_at" => Time.current }
    end

    def self.store_pa_clip!(clip, upload)
      raise InvalidPaClip, "เลือกไฟล์เสียง MP3" unless upload.is_a?(ActionDispatch::Http::UploadedFile)
      raise InvalidPaClip, "ไฟล์เสียงต้องมีขนาดไม่เกิน 5 MB" if upload.size > MAX_PA_CLIP_SIZE
      raise InvalidPaClip, "รองรับเฉพาะไฟล์เสียง MP3" unless Marcel::MimeType.for(upload.tempfile) == "audio/mpeg"

      key = "broadcast-intros/#{clip.id}.mp3"
      store_audio_object(key, upload, "audio/mpeg")
      { "key" => key, "content_type" => "audio/mpeg", "byte_size" => upload.size }
    end

    def self.store_audio_object(key, upload, content_type)
      client = Aws::S3::Client.new(
        endpoint: ENV.fetch("MINIO_ENDPOINT", "http://localhost:9000"), region: "us-east-1", force_path_style: true,
        access_key_id: ENV.fetch("MINIO_ACCESS_KEY", "minioadmin"), secret_access_key: ENV.fetch("MINIO_SECRET_KEY", "minioadmin123")
      )
      upload.tempfile.rewind
      client.put_object(bucket: ENV.fetch("MINIO_BUCKET", "smart-tambon-incidents"), key:, body: upload.tempfile, content_type:)
    end
    private_class_method :store_audio_object

    def self.base_url
      (NotificationSetting.current.base_url.presence || ENV["APP_URL"].presence || "http://localhost:3000").delete_suffix("/")
    end

    def self.pa_media_base_url
      url = base_url
      uri = URI.parse(url)
      host = uri.hostname.to_s.downcase.delete_suffix(".")
      if !uri.is_a?(URI::HTTP) || host.blank? || local_only_host?(host) || uri.userinfo || uri.query || uri.fragment
        raise InvalidPaMediaUrl, "ตั้งค่า URL ของระบบที่เครื่องเสียงตามสายเข้าถึงได้ก่อนส่งไฟล์เสียง"
      end

      url
    rescue URI::InvalidURIError
      raise InvalidPaMediaUrl, "ตั้งค่า URL ของระบบที่เครื่องเสียงตามสายเข้าถึงได้ก่อนส่งไฟล์เสียง"
    end

    def self.local_only_host?(host)
      return true if host == "localhost" || host.end_with?(".localhost")

      address = IPAddr.new(host).native
      address.loopback? || address.to_i.zero?
    rescue IPAddr::InvalidAddressError
      false
    end
    private_class_method :pa_media_base_url, :local_only_host?

    def self.verifier = Rails.application.message_verifier(:broadcast_media)
  end
end
