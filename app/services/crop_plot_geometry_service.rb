class CropPlotGeometryService
  def self.normalize(raw, boundary: nil)
    return if raw.blank? || raw.bytesize > 500.kilobytes

    geometry = JSON.parse(raw)
    return unless geometry.is_a?(Hash) && %w[Polygon MultiPolygon].include?(geometry["type"])

    boundary_json = boundary&.as_geojson&.dig(:geometry) || boundary&.as_geojson&.dig("geometry")
    sql = ActiveRecord::Base.sanitize_sql_array([<<~SQL.squish, geometry.to_json, boundary_json&.to_json, boundary_json&.to_json])
      WITH input AS (
        SELECT ST_CollectionExtract(ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON(?), 4326)), 3) AS shape,
               CASE WHEN ? IS NULL THEN NULL ELSE ST_SetSRID(ST_GeomFromGeoJSON(?), 4326) END AS boundary
      )
      SELECT ST_AsGeoJSON(shape, 6) AS geometry, ST_Area(shape::geography) / 1600 AS area_rai
      FROM input WHERE NOT ST_IsEmpty(shape) AND (boundary IS NULL OR ST_CoveredBy(shape, boundary))
    SQL
    result = ActiveRecord::Base.connection.select_one(sql)
    result && { geometry: JSON.parse(result["geometry"]), area_rai: result["area_rai"].to_f }
  rescue JSON::ParserError, ActiveRecord::StatementInvalid
    nil
  end

  def self.overlap_rai(plot_geometry, impact_geometry)
    overlap(plot_geometry, impact_geometry)&.fetch(:area_rai) || 0.0
  end

  def self.overlap(plot_geometry, impact_geometry)
    sql = ActiveRecord::Base.sanitize_sql_array([<<~SQL.squish, plot_geometry.to_json, impact_geometry.to_json])
      WITH shapes AS (
        SELECT ST_CollectionExtract(ST_Intersection(
          ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON(?), 4326)),
          ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON(?), 4326))
        ), 3) AS shape
      )
      SELECT ST_Area(shape::geography) / 1600 AS area_rai,
             ST_AsGeoJSON(shape, 6) AS geometry
      FROM shapes WHERE NOT ST_IsEmpty(shape)
    SQL
    row = ActiveRecord::Base.connection.select_one(sql)
    row && { area_rai: row["area_rai"].to_f, geometry: JSON.parse(row["geometry"]) }
  rescue ActiveRecord::StatementInvalid
    nil
  end
end
