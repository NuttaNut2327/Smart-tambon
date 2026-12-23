namespace :camera_alerts do
  desc "Delete the pictures of camera alerts that nobody confirmed within 30 days, and old pictures without an alert"
  task purge_images: :environment do
    steps = { "expired alert pictures" => -> { CameraAlert.purge_expired_images! },
              "orphaned picture files" => -> { CameraAlerts::ImageStore.purge_orphans! } }
    failed = steps.reject do |name, step|
      result = step.call
      puts "Deleted #{result.deleted} #{name}, #{result.failed} failed"
      true
    rescue StandardError => error
      # The class only, because a message can contain keys.
      warn "Could not delete #{name}: #{error.class}"
      false
    end
    abort if failed.any?
  end
end
