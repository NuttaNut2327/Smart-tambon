module CameraAlerts
  # Tells the duty group about an alert that occurred outside office hours, before anyone has confirmed it. The decision is
  # stored on the alert while the edge waits for its answer, and an edge sends one alert at a time, so counting the stored
  # alerts is enough to keep the limit per camera.
  class DutyNotifier
    TAG = "camera_alert.created"
    INTERVAL = 5.minutes
    MAX_DELAY = 30.minutes
    MAX_TITLE_LENGTH = 200
    MAX_CAMERA_LENGTH = 100
    BODY = <<~TEXT.strip
      ยังไม่ยืนยัน: {{title}}
      กล้อง: {{location_name}}
      เวลา: {{reported_at}}
      ตรวจสอบที่: {{link}}
    TEXT

    # True when a message was queued. Never raises, because the alert is already stored and its receipt must be answered.
    def self.call(alert) = new(alert).call

    # Sends the queued message.
    def self.deliver(alert) = new(alert).deliver

    def initialize(alert)
      @alert = alert
    end

    def call
      return false unless due?

      @alert.set(duty_notified_at: Time.current)
      return true if CameraAlertDutyJob.perform_later(@alert.id.to_s)

      not_queued("EnqueueError")
    rescue StandardError => error
      not_queued(error.class)
    end

    # Once a send was attempted the alert counts towards the limit, even when it failed: after a timeout the provider may
    # still have posted the message. Only an alert for which nothing was attempted leaves the next one free to send.
    def deliver
      return withdraw unless CameraAlert::AWAITING_REVIEW.include?(@alert.status)

      deliveries = Notifications::Service.call(organization_key: @alert.organization_key, event: TAG, variables:, body: BODY)
      withdraw if deliveries.empty?
    end

    private

    def due?
      @alert.received_at - @alert.occurred_at <= MAX_DELAY && @alert.node&.duty_time?(@alert.occurred_at) &&
        subscribed_channel? && !announced_recently?
    end

    def subscribed_channel?
      NotificationChannel.for_organization(@alert.organization_key).enabled.any? { |channel| channel.subscribed?(TAG) }
    end

    def announced_recently?
      CameraAlert.where(node_id: @alert.node_id, :duty_notified_at.gt => INTERVAL.ago, **same_camera).exists?
    end

    def same_camera
      return { camera_ref: @alert.camera_ref } if @alert.camera_ref

      { camera_ref: nil, station_code: @alert.station_code, camera_name: @alert.camera_name }
    end

    def variables
      {
        "title" => one_line(@alert.title, MAX_TITLE_LENGTH),
        "location_name" => one_line(@alert.camera_label, MAX_CAMERA_LENGTH),
        "reported_at" => Notifications::Dispatcher.thai_time(@alert.occurred_at),
        "link" => "#{NotificationSetting.current.base_url}/camera_alerts"
      }
    end

    # The text comes from the edge. Invisible format characters, such as those that reverse the direction, are dropped too.
    def one_line(text, limit)
      text.to_s.gsub(/\p{Cf}/, "").gsub(/[[:space:][:cntrl:]]+/, " ").strip.truncate(limit)
    end

    def not_queued(reason)
      Rails.logger.error("Camera alert duty message not queued: #{reason}")
      withdraw if @alert.duty_notified_at
      false
    rescue StandardError => error
      Rails.logger.error("Camera alert #{@alert.id} stays marked as announced: #{error.class}")
      false
    end

    def withdraw = @alert.set(duty_notified_at: nil)
  end
end
