module Broadcasts
  # Sends a broadcast through its delivery modes: text (+ image) to Facebook/Instagram/LINE/Telegram/Signal/webhooks,
  # spoken text and optional audio clips to PA over MQTT, and an in-app alert for the อบต.'s signed-in staff. Each target succeeds
  # or fails on its own; results go to the delivery log.
  class Publisher
    InternalTarget = Struct.new(:id, :name, :kind)

    def self.call(broadcast) = new(broadcast).call

    def initialize(broadcast)
      @broadcast = broadcast
    end

    def call
      channels = @broadcast.channels.select(&:enabled?)
      internal = @broadcast.delivers?("internal")
      raise "ยังไม่ได้เลือกรูปแบบหรือช่องทางเผยแพร่" if channels.empty? && !internal && !@broadcast.publish_to_public_web?

      @broadcast.set(status: "publishing", error_message: nil)
      results = channels.map { |channel| deliver(channel) }
      results << deliver_internal if internal
      failures = results.count(false)
      @broadcast.set(status: "published", published_at: Time.current,
                     error_message: failures.positive? ? "ส่งไม่สำเร็จ #{failures} จาก #{results.size} ช่องทาง — ดูรายละเอียดในประวัติการส่ง" : nil)
    end

    private

    def deliver(channel)
      pa_channel = channel.kind == "pa_mqtt"
      reference = Notifications::Service.publish(
        channel: channel,
        text: pa_channel ? @broadcast.spoken_text : @broadcast.post_text,
        event: "broadcast",
        data: pa_channel ? pa_payload : payload_for(channel)
      )
      channel.set(last_sent_at: Time.current, last_error: nil)
      @broadcast.log_delivery!(channel, status: "sent", reference: reference.to_s.presence)
      true
    rescue Notifications::Senders::DeliveryError, StandardError => error
      channel.set(last_error: error.message.to_s.truncate(300))
      @broadcast.log_delivery!(channel, status: "failed", error: error.message.to_s.truncate(300))
      false
    end

    def pa_payload
      return @pa_payload if defined?(@pa_payload)

      speech = { speed: @broadcast.pa_speed, repeat: @broadcast.pa_repeat }.compact
      ids = { intro: @broadcast.pa_intro_id, outro: @broadcast.pa_outro_id }.compact_blank
      return @pa_payload = speech if ids.empty?

      available = BroadcastIntro.for_organization(@broadcast.organization_key).in_library.where(:_id.in => ids.values).to_a
                                .index_by { |clip| clip.id.to_s }
      clips = ids.transform_values do |id|
        clip = available[id]
        raise Notifications::Senders::DeliveryError, "ไม่พบไฟล์เสียงเปิดหรือเสียงปิดที่เลือก" unless clip&.media&.dig("key").present?

        clip
      end
      urls = Media.public_pa_clip_urls(clips)
      @pa_payload = speech.merge(pa_clips: urls.to_h { |position, url| [position, { url:, title: clips.fetch(position).name }] })
    end

    # One Announcement per broadcast; publishing again refreshes it and shows it to everyone again.
    def deliver_internal
      target = InternalTarget.new("internal", BroadcastDelivery::MODES.dig("internal", :label), BroadcastDelivery::INTERNAL_KIND)
      announcement = Announcement.find_or_initialize_by(broadcast_id: @broadcast.id)
      now = Time.current
      announcement.assign_attributes(title: @broadcast.title.presence || @broadcast.program_name, body: @broadcast.post_text.presence || @broadcast.program_name,
                                     level: @broadcast.internal_alert_level, frequency: "once", display_mode: "dismissible", active: true,
                                     starts_at: now, ends_at: now + @broadcast.internal_alert_hours.hours,
                                     target_organization_key: @broadcast.organization_key, target_roles: [], target_subdistrict_ids: [])
      announcement.receipts.delete_all if announcement.persisted?
      announcement.save!
      @broadcast.log_delivery!(target, status: "sent", reference: announcement.id.to_s)
      true
    rescue StandardError => error
      @broadcast.log_delivery!(target, status: "failed", error: error.message.to_s.truncate(300))
      false
    end

    def payload_for(channel)
      data = { broadcast_id: @broadcast.id.to_s, title: @broadcast.title, bullets: @broadcast.bullets, image_url: Media.public_url(@broadcast, :image) }
      if channel.kind == "webhook"
        audio = @broadcast.audio
        data.merge!(audio_url: Media.public_url(@broadcast, :audio), audio_content_type: audio&.dig("content_type"),
                    audio_bytes: audio&.dig("byte_size"), audio_sha256: audio&.dig("sha256"), script: @broadcast.script,
                    expires_at: (Time.current + Media::LINK_TTL).iso8601)
      end
      data.compact
    end
  end
end
