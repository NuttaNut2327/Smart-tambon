class MapLayerPreference
  include Mongoid::Document
  include Mongoid::Timestamps

  field :user_id, type: Integer
  field :layers, type: Hash, default: {}

  index({ user_id: 1 }, unique: true)

  validates :user_id, presence: true, uniqueness: true

  def self.for(user)
    find_or_create_by!(user_id: user.id)
  end
end
