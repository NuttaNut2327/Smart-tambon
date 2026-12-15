module CropPlotsHelper
  def crop_cycle_date(value)
    return "—" if value.blank?

    thai_short_date(Date.iso8601(value.to_s))
  rescue Date::Error
    "—"
  end
end
