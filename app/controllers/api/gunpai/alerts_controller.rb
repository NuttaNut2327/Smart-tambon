module Api
  module Gunpai
    class AlertsController < BaseController
      def create
        result = CameraAlerts::Ingest.call(node: current_node, payload:)
        # First, because a failure below makes the edge repeat the alert, and a duplicate is never announced.
        CameraAlerts::DutyNotifier.call(result.alert) unless result.duplicate
        mark_node_seen!
        render json: { status: result.duplicate ? "duplicate" : "accepted", id: result.alert.id.to_s },
               status: result.duplicate ? :ok : :created
      rescue CameraAlerts::Ingest::Invalid => error
        render_error error.message, 422
      rescue CameraAlerts::Ingest::ImageTooLarge => error
        render_error error.message, 413
      rescue CameraAlerts::ImageStore::Unavailable => error
        render_error error.message, 503
      end
    end
  end
end
