class MapLayerPreferencesController < ApplicationController
  def update
    key = params[:key].to_s
    unless key.match?(/\A(?:layer|dataset|incident-status|incident-source):[^:]{1,120}\z/)
      return head :unprocessable_entity
    end

    preference = MapLayerPreference.for(current_user)
    preference.layers = preference.layers.merge(key => ActiveModel::Type::Boolean.new.cast(params[:enabled]))
    preference.save!
    head :no_content
  end
end
