require "test_helper"

class CropImpactAssessmentServiceTest < ActiveSupport::TestCase
  setup do
    CropPlot.delete_all
    @user = User.create!(username: "crop_impact_service", email: "crop_impact_service@example.test",
      password: "Password123!", role: :system_admin)
    @polygon = { "type" => "Polygon", "coordinates" => [[[100, 13], [100.01, 13],
      [100.01, 13.01], [100, 13.01], [100, 13]]] }
    @half = { "type" => "Polygon", "coordinates" => [[[100, 13], [100.005, 13],
      [100.005, 13.01], [100, 13.01], [100, 13]]] }
    @area = CropPlotGeometryService.overlap_rai(@polygon, @polygon)
  end

  teardown do
    CropPlot.delete_all
    @user&.destroy
  end

  test "values each linked activity using its area share and matching product" do
    plot = create_plot(activities: [
      activity("rice", "ข้าว", "ทำนา", "seasonal", @area / 2),
      activity("corn", "ข้าวโพด", "ทำไร่", "seasonal", @area / 2)
    ], cycles: [
      cycle("rice", "สินค้าไม่มีราคา A", 1, 10_000, "บาท/ตัน"),
      cycle("corn", "สินค้าไม่มีราคา B", 100, 20, "บาท/กก.")
    ])

    result = CropImpactAssessmentService.new(user: @user, geometry: @half).call

    assert_equal 1, result[:plot_count]
    assert_equal 1, result[:valued_plot_count]
    assert_equal 2, result.dig(:plots, 0, :activities).size
    assert_in_delta result[:affected_area_rai] / 2 * (10_000 + 2_000),
      result[:estimated_full_loss_baht], 50
    assert_equal plot.id.to_s, result.dig(:plots, 0, :id)
  end

  test "continuous production remains available without an end date" do
    create_plot(activities: [activity("rubber", "ยางพารา", "ทำสวน", "continuous", @area)],
      cycles: [cycle("rubber", "สินค้าไม่มีราคา C", 300, 10, "บาท/กก.",
        start_date: Date.current.prev_year.iso8601, end_date: nil)])

    result = CropImpactAssessmentService.new(user: @user, geometry: @polygon).call

    assert_equal 1, result[:valued_plot_count]
    assert_in_delta @area * 300 * 10, result[:estimated_full_loss_baht], 50
  end

  test "recurring production uses the same seasonal window in a later year" do
    create_plot(activities: [activity("rice", "ข้าว", "ทำนา", "recurring", @area)],
      cycles: [cycle("rice", "สินค้าไม่มีราคา D", 400, 12, "บาท/กก.",
        start_date: "2025-05-01", end_date: "2025-10-01")])

    result = CropImpactAssessmentService.new(user: @user, geometry: @polygon, on: Date.new(2027, 6, 1)).call

    assert_equal 1, result[:valued_plot_count]
    assert_in_delta @area * 400 * 12, result[:estimated_full_loss_baht], 50
  end

  private

  def create_plot(activities:, cycles:)
    CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      name: "แปลงประเมินผลผลิต", geometry: @polygon, area_rai: @area,
      farm_activities: activities, crop_cycles: cycles)
  end

  def activity(id, kind, category, mode, area)
    { "id" => id, "kind" => kind, "category" => category,
      "production_mode" => mode, "area_rai" => area.to_s }
  end

  def cycle(activity_id, product, amount, price, price_unit, start_date: Date.current.yesterday.iso8601,
    end_date: Date.current.next_month.iso8601)
    { "activity_id" => activity_id, "crop" => product, "planted_on" => start_date,
      "expected_harvest_on" => end_date, "status" => "growing", "expected_yield" => amount.to_s,
      "reference_price" => price.to_s, "price_unit" => price_unit, "custom_product" => true }
  end
end
