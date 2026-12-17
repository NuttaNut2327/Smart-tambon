module Api
  class CropPlotsController < ApplicationController
    def index
      plots = CropPlot.visible_to(current_user).where(:geometry.ne => nil)
      render json: { type: "FeatureCollection", features: plots.map { |plot| feature(plot) } }
    end

    private

    def feature(plot)
      {
        type: "Feature",
        geometry: plot.geometry,
        properties: {
          id: plot.id.to_s,
          code: plot.display_code,
          area_rai: plot.area_rai,
          village: plot.village,
          crop: plot.current_cycle&.dig("crop")
        }
      }
    end
  end
end
