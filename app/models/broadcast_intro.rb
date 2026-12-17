# An organisation's reusable PA clip. Intro and outro selections share the existing clip library.
class BroadcastIntro
  include Mongoid::Document
  include Mongoid::Timestamps

  field :organization_key, type: String
  field :name, type: String
  field :media, type: Hash
  field :created_by, type: String
  field :removed_at, type: Time

  index({ organization_key: 1, name: 1 })

  validates :organization_key, :name, :media, presence: true
  validates :name, length: { maximum: 100 }

  scope :for_organization, ->(key) { where(organization_key: key) }
  scope :in_library, -> { where(removed_at: nil) }

  def in_use?
    references = BroadcastDelivery::PA_AUDIO_FIELDS.keys.map { |field_name| { field_name => id.to_s } }
    [BroadcastProgram, Broadcast].any? do |model|
      model.for_organization(organization_key).any_of(*references).exists?
    end
  end
end
