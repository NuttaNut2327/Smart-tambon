require "test_helper"

class CropPlotGeometryServiceTest < ActiveSupport::TestCase
  def polygon(west, south, east, north)
    { "type" => "Polygon", "coordinates" => [[[west, south], [east, south], [east, north], [west, north], [west, south]]] }
  end

  test "normalizes a plot inside the managed area and calculates its area" do
    boundary = Struct.new(:as_geojson).new({ geometry: polygon(99.99, 12.99, 100.01, 13.01) })
    result = CropPlotGeometryService.normalize(polygon(100.0, 13.0, 100.001, 13.001).to_json, boundary: boundary)

    assert_equal "Polygon", result[:geometry]["type"]
    assert_operator result[:area_rai], :>, 0
  end

  test "rejects a plot outside the managed area" do
    boundary = Struct.new(:as_geojson).new({ geometry: polygon(99.99, 12.99, 100.01, 13.01) })

    assert_nil CropPlotGeometryService.normalize(polygon(101.0, 13.0, 101.001, 13.001).to_json, boundary: boundary)
  end

  test "returns overlap only where a plot intersects the impact area" do
    plot = polygon(100.0, 13.0, 100.002, 13.002)
    impact = polygon(100.001, 13.001, 100.003, 13.003)

    assert_operator CropPlotGeometryService.overlap_rai(plot, impact), :>, 0
    assert_equal 0, CropPlotGeometryService.overlap_rai(plot, polygon(101.0, 13.0, 101.002, 13.002))
  end
end
