module Api
  module Gunpai
    # Tells that a node is alive and which cameras it has. The list only offers choices for the mapping page: it never
    # changes a CCTV camera.
    class HeartbeatsController < BaseController
      class Invalid < StandardError; end

      SCHEMA = 1
      MAX_CAMERAS = 200
      MAX_TEXT_LENGTH = 200
      # The id becomes a path segment on the mapping page, so it may not hold a slash or a dot.
      CAMERA_ID_FORMAT = /\A[\w-]{1,200}\z/

      rescue_from(Invalid) { |error| render_error error.message, 422 }

      # One atomic, unvalidated write: a node whose responsible user became invalid must still be able to report.
      def update
        current_node.set(reported_cameras:, last_seen_at: Time.current)
        render json: { node: current_node.name }
      end

      private

      def reported_cameras
        raise Invalid, "รองรับเฉพาะ schema #{SCHEMA}" unless payload["schema"] == SCHEMA

        cameras = payload["cameras"]
        raise Invalid, "cameras ต้องเป็นรายการกล้อง" unless cameras.is_a?(Array) && cameras.all?(Hash)
        raise Invalid, "ส่งกล้องได้ไม่เกิน #{MAX_CAMERAS} ตัว" if cameras.size > MAX_CAMERAS

        cameras.map { |camera| reported_camera(camera) }.uniq { |camera| camera["camera_id"] }
      end

      def reported_camera(camera)
        id = camera["camera_id"]
        raise Invalid, "camera_id ไม่ถูกต้อง" unless id.is_a?(String) && id.valid_encoding? && CAMERA_ID_FORMAT.match?(id)

        latitude = coordinate(camera, "latitude", 90)
        longitude = coordinate(camera, "longitude", 180)
        latitude = longitude = nil unless latitude && longitude
        { "camera_id" => id, "station_code" => text(camera, "station_code"), "camera_name" => text(camera, "camera_name"),
          "title" => text(camera, "title"), "latitude" => latitude, "longitude" => longitude }
      end

      def text(camera, key)
        value = camera[key]
        return if value.nil?
        raise Invalid, "#{key} ต้องเป็นข้อความ" unless value.is_a?(String)

        value.scrub.strip.first(MAX_TEXT_LENGTH).presence
      end

      # A position only prefills the mapping form, so one that cannot exist is left out rather than refused.
      def coordinate(camera, key, limit)
        value = camera[key]
        return if value.nil?
        raise Invalid, "#{key} ต้องเป็นตัวเลข" unless value.is_a?(Numeric)

        value.to_f if value.between?(-limit, limit)
      end
    end
  end
end
