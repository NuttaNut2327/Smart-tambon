module CameraAlerts
  # Counts what one run of a purge deleted and could not delete. A single failure is passed over and tried again by the next
  # run, but a picture store that is down ends the run, so that waiting for it does not hold up the jobs that follow.
  class PurgeResult < Struct.new(:deleted, :failed)
    MAX_UNAVAILABLE_IN_A_ROW = 3

    # The block deletes one item and returns false when there was nothing to delete. The order is random, so that items
    # which fail every time cannot end every run before the same later ones.
    def self.tally(items)
      result = new(0, 0)
      errors = Hash.new(0)
      unavailable_in_a_row = 0
      items.to_a.shuffle.each do |item|
        result.deleted += 1 if yield(item)
        unavailable_in_a_row = 0
      rescue StandardError => error
        result.failed += 1
        errors[error.class.name] += 1
        break if error.is_a?(ImageStore::Unavailable) && (unavailable_in_a_row += 1) == MAX_UNAVAILABLE_IN_A_ROW
      end
      Rails.logger.error("Camera alert pictures not deleted: #{errors}") if errors.any?
      result
    end
  end
end
