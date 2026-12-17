class CropImpactsController < ApplicationController
  before_action :load_incident

  def show
    @area = @incident.assessment_area_geojson
    @boundary = current_user.access_area&.as_geojson || current_user.subdistrict&.as_geojson
    @plots = if @area.present?
      CropPlot.visible_to(current_user).to_a.filter_map do |plot|
        overlap = CropPlotGeometryService.overlap_rai(plot.geometry, @area)
        { plot: plot, overlap_rai: overlap } if overlap > 0.001
      end
    else
      []
    end
  end

  def update
    return redirect_to(disaster_crop_impact_path(@incident), alert: "ยังไม่มีขอบเขตผลกระทบ") if @incident.assessment_area_geojson.blank?

    plot = CropPlot.visible_to(current_user).find(params[:plot_id])
    if CropPlotGeometryService.overlap_rai(plot.geometry, @incident.assessment_area_geojson) <= 0.001
      return redirect_to disaster_crop_impact_path(@incident), alert: "แปลงนี้ไม่อยู่ในขอบเขตเหตุการณ์"
    end
    status = params[:status].to_s
    return redirect_to(disaster_crop_impact_path(@incident), alert: "สถานะไม่ถูกต้อง") unless CropPlot::IMPACT_STATUSES.key?(status)

    reviews = Array(plot.impact_reviews).reject { |item| item["incident_id"] == @incident.id.to_s }
    reviews << { "incident_id" => @incident.id.to_s, "status" => status,
      "notes" => params[:notes].to_s.strip.first(1000), "reviewed_by" => current_user.username,
      "reviewed_at" => Time.current.iso8601 }
    plot.update!(impact_reviews: reviews)
    redirect_to disaster_crop_impact_path(@incident), notice: "บันทึกผลตรวจแปลงแล้ว"
  end

  private

  def load_incident
    @incident = Incident.visible_to(current_user).where(category: "disaster").find(params[:incident_id])
  end
end
