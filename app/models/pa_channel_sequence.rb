class PaChannelSequence
  include Mongoid::Document

  field :_id, type: String
  field :last_number, type: Integer

  def self.preserve_topic_number(topic)
    match = /\Asmarttambon\/([0-9]{6,})\/([1-9][0-9]*)\z/.match(topic.to_s)
    return unless match

    # An existing device can still be subscribed to the topic after the channel is removed.
    subdistrict_code, number = match.captures
    sequence = collection.find(_id: subdistrict_code)
    update = { "$max" => { last_number: number.to_i } }
    sequence.update_one(update, upsert: true)
  rescue Mongo::Error::OperationFailure => error
    raise unless error.code == 11000

    sequence.update_one(update)
  end

  def self.next_topic(subdistrict_code)
    prefix = "smarttambon/#{subdistrict_code}/"
    numbered_topic = /\A#{Regexp.escape(prefix)}([1-9][0-9]*)\z/
    existing_number = NotificationChannel.where(kind: "pa_mqtt", target: numbered_topic).pluck(:target)
                                         .map { |target| target.delete_prefix(prefix).to_i }.max || 0

    # Initialize from any pre-existing numbered topics and advance atomically per subdistrict.
    sequence = collection.find(_id: subdistrict_code)
    advance = [{ "$set" => { last_number: { "$add" => [{ "$max" => ["$last_number", existing_number] }, 1] } } }]
    record = begin
      sequence.find_one_and_update(advance, upsert: true, return_document: :after)
    rescue Mongo::Error::OperationFailure => error
      raise unless error.code == 11000 # A concurrent first request inserted the same counter.

      sequence.find_one_and_update(advance, return_document: :after)
    end
    "#{prefix}#{record.fetch('last_number')}"
  end
end
