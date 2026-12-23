# Sends the after-hours message in the background, so the edge never waits on LINE/Telegram.
class CameraAlertDutyJob < ActiveJob::Base
  queue_as :default

  def perform(alert_id)
    alert = CameraAlert.where(_id: alert_id).first
    CameraAlerts::DutyNotifier.deliver(alert) if alert
  end
end
