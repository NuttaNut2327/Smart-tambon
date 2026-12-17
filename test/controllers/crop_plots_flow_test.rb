require "test_helper"
require_relative "../support/object_store_stub"

class CropPlotsFlowTest < ActionDispatch::IntegrationTest
  include ObjectStoreStub

  setup do
    LibraryImage.delete_all
    stub_object_store
    @user = User.create!(username: "crop_flow_admin", email: "crop_flow_admin@example.test",
      password: "Password123!", role: :system_admin)
    sign_in @user
  end

  teardown do
    CropPlot.delete_all
    MapLayerPreference.where(user_id: @user.id).delete_all if @user
    LibraryImage.delete_all
    restore_object_store
    @user&.destroy
  end

  test "city map layer choice is saved for the signed-in user" do
    patch map_layer_preference_path, params: { key: "layer:crop-plots", enabled: true }
    assert_response :no_content

    get situation_assessment_path
    assert_response :success
    assert_select "[data-map-layer-preferences]", text: /layer:crop-plots/
    assert_equal true, MapLayerPreference.for(@user).layers["layer:crop-plots"]

    patch map_layer_preference_path, params: { key: "layer:crop-plots", enabled: false }
    assert_response :no_content
    assert_equal false, MapLayerPreference.for(@user).reload.layers["layer:crop-plots"]
  end

  test "city map exposes crop plots as a toggleable layer" do
    plot = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      name: "แปลงทดสอบ", geometry: { "type" => "Polygon", "coordinates" =>
        [[[100, 13], [100.001, 13], [100.001, 13.001], [100, 13.001], [100, 13]]] },
      area_rai: 1.5, village: "หมู่ 1")

    get root_path
    assert_response :success
    assert_select "[data-crop-plot-layer-toggle]", count: 1

    get situation_assessment_path
    assert_response :success
    assert_select '[data-layer-toggle="crop-plots"]', count: 1

    get api_crop_plots_path
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "FeatureCollection", body["type"]
    assert_equal [plot.id.to_s], body["features"].map { |feature| feature.dig("properties", "id") }
    assert_equal "Polygon", body["features"].first.dig("geometry", "type")
  end

  test "new plot page renders the satellite map form and saves structured plot data" do
    get new_crop_plot_path
    assert_response :success
    assert_select "[data-crop-editor-map]"
    assert_select "input[name='crop_plot[name]']", count: 0
    assert_select "[data-crop-activity-list]"
    assert_select "[data-crop-step-panel]", count: 4
    assert_select "[data-crop-review]", count: 1
    assert_select "[data-crop-step-panel='0'] h2", text: "ข้อมูลเอกสารสิทธิ์"
    assert_select "[data-crop-step-panel='0'] h2", text: "ผู้ถือครองและผู้ทำประโยชน์"
    assert_select "[data-crop-step-panel='1'] h2", text: "กิจกรรมทางการเกษตร"
    assert_select "[data-crop-step-panel='1'] h2", text: "โรงเรือนและสิ่งปลูกสร้าง"
    assert_select "[data-crop-step-panel='2'] h2", text: "รอบเพาะปลูก"
    assert_select "[data-crop-step-panel='3'] h2", text: "หลักฐานการสำรวจ"
    assert_select "input[name='crop_plot[parcel_id]']", count: 1
    assert_select "input[name='crop_plot[tax_map_number]']", count: 0

    polygon = { type: "Polygon", coordinates: [[[100.0, 13.0], [100.001, 13.0],
      [100.001, 13.001], [100.0, 13.001], [100.0, 13.0]]] }
    assert_difference -> { CropPlot.count }, 1 do
      post crop_plots_path, params: { crop_plot: {
        name: "แปลงทดสอบ", parcel_id: "P-001", owner_name: "เจ้าของทดสอบ",
        right_document_type: "โฉนด", right_document_number: "12345", land_number: "99",
        survey_page_number: "12", map_sheet_number: "5432 IV",
        geometry_json: polygon.to_json, latitude: "13.0005", longitude: "100.0005",
        document_area: { rai: "1", ngan: "2", wah: "5" },
        agricultural_area: { rai: "1", ngan: "0", wah: "0" },
        unused_area: { rai: "0", ngan: "1", wah: "0" },
        water_road_area: { rai: "0", ngan: "1", wah: "0" },
        farm_activities: { "0" => { category: "ทำนา", kind: "ข้าวหอมมะลิ", area_rai: "1" } },
        buildings: { "0" => { kind: "ยุ้งฉาง", width_m: "4", length_m: "5" } }
      } }
    end

    plot = CropPlot.last
    assert_redirected_to crop_plots_path(plot_id: plot.id)
    assert_equal "P-001", plot.parcel_id
    assert_equal "12345", plot.right_document_number
    assert_equal "99", plot.land_number
    assert_equal "12", plot.survey_page_number
    assert_equal "5432 IV", plot.map_sheet_number
    assert_equal 605, plot.document_area_sqw
    assert_equal "ข้าวหอมมะลิ", plot.farm_activities.first["kind"]
    assert_equal "ยุ้งฉาง", plot.buildings.first["kind"]
    get edit_crop_plot_path(plot)
    assert_response :success
    assert_select "input[name='crop_plot[parcel_id]'][value='P-001']"
  end

  test "plot can be created with an optional cycle and edit appends another cycle" do
    polygon = { type: "Polygon", coordinates: [[[100.0, 13.0], [100.001, 13.0],
      [100.001, 13.001], [100.0, 13.001], [100.0, 13.0]]] }
    post crop_plots_path, params: { crop_plot: { parcel_id: "P-CYCLE", geometry_json: polygon.to_json,
      new_crop_cycles: { "0" => { crop: "ข้าว", season: "นาปี", planted_on: "2026-05-01",
        expected_harvest_on: "2026-10-01", status: "growing" } } } }

    plot = CropPlot.last
    assert_redirected_to crop_plots_path(plot_id: plot.id)
    assert_equal ["ข้าว"], plot.crop_cycles.map { |cycle| cycle["crop"] }
    assert plot.crop_cycles.first["id"].present?

    patch crop_plot_path(plot), params: { crop_plot: { parcel_id: "P-CYCLE",
      new_crop_cycles: { "1" => { crop: "ถั่ว", planted_on: "2026-11-01",
        expected_harvest_on: "2027-02-01", status: "planting" } } } }

    assert_redirected_to crop_plots_path(plot_id: plot.id)
    assert_equal ["ข้าว", "ถั่ว"], plot.reload.crop_cycles.map { |cycle| cycle["crop"] }
  end

  test "planting cycles remain in history and are entered from the index modal" do
    plot = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      name: "แปลงรอบปลูก", geometry: { "type" => "Polygon", "coordinates" => [[[100, 13], [100.001, 13], [100.001, 13.001], [100, 13.001], [100, 13]]] },
      area_rai: 1)

    get crop_plots_path(plot_id: plot.id)
    assert_response :success
    assert_select "[data-crop-cycle-dialog]"
    assert_select ".crop-map-stage > [data-crop-map]", count: 1
    assert_select ".crop-map-stage > .crop-detail-card[hidden]", count: 1
    assert_select ".crop-map-stage [data-crop-detail-close]", count: 1
    assert_select ".crop-detail-card [data-crop-plot-actions]", count: 1
    assert_select ".crop-list-card th", text: "รหัสแปลง"
    assert_select ".crop-list-card .crop-row-link", text: plot.display_code
    assert_select ".crop-list-card .crop-table-actions a[href='#{edit_crop_plot_path(plot)}']", count: 1
    assert_select ".crop-list-card .crop-table-actions form[action='#{crop_plot_path(plot)}'] button.crop-table-icon.delete", count: 1
    assert_select ".crop-detail-card [data-crop-settings-trigger]", count: 1
    assert_select ".crop-detail-card [data-crop-settings-options] [data-crop-edit-link]", count: 1
    assert_select ".crop-detail-card [data-crop-plot-actions] [data-crop-edit-link]", count: 0

    2.times do |number|
      post crop_cycles_crop_plot_path(plot), params: { crop_cycle: {
        crop: "ข้าวรอบ #{number + 1}", season: "ฝน", planted_on: "2026-01-01",
        expected_harvest_on: "2026-05-01", status: "growing"
      } }
      assert_redirected_to crop_plots_path(plot_id: plot.id)
    end
    assert_equal ["ข้าวรอบ 1", "ข้าวรอบ 2"], plot.reload.crop_cycles.map { |cycle| cycle["crop"] }
    get crop_plots_path(plot_id: plot.id)
    assert_select ".crop-list-card td", text: /1 ม.ค. 2569 – 1 พ.ค. 2569/
    get edit_crop_plot_path(plot)
    assert_select ".crop-existing-cycles li", count: 2
    assert_select ".crop-existing-cycle-period span", text: /1 ม.ค. 2569 – 1 พ.ค. 2569/, count: 2
  end

  test "plot name is optional when a parcel identifier is provided" do
    polygon = { type: "Polygon", coordinates: [[[100.0, 13.0], [100.001, 13.0],
      [100.001, 13.001], [100.0, 13.001], [100.0, 13.0]]] }

    post crop_plots_path, params: { crop_plot: { parcel_id: "P-002", geometry_json: polygon.to_json } }

    assert_redirected_to crop_plots_path(plot_id: CropPlot.last.id)
    assert_equal "แปลง P-002", CropPlot.last.name
  end

  test "village choices come from the current population dataset" do
    dataset = ImportedDataset.create!(user: @user, name: "ประชากรหมู่บ้าน", data_type: "population",
      geometry_type: "none", schema_definition: ImportedDataset.schema_for("population"))
    DatasetVersionImportService.new(dataset: dataset, user: @user, manual_records: [
      { subdistrict: "ตำบลทดสอบ", village_number: 3, village_name: "บ้านทดสอบ",
        population_male: 2, population_female: 3, population_total: 5, household_count: 2 }
    ]).import!

    get new_crop_plot_path
    assert_response :success
    assert_select "select[name='crop_plot[village]'] option[value='3']", text: "หมู่ที่ 3 · บ้านทดสอบ"

    get crop_plots_path
    assert_response :success
    assert_select "select[name='village'] option[value='3']", text: "หมู่ที่ 3 · บ้านทดสอบ"
  ensure
    dataset&.destroy
  end

  test "plot photos and survey signatures are saved and served only through a scoped record" do
    polygon = { type: "Polygon", coordinates: [[[100.0, 13.0], [100.001, 13.0],
      [100.001, 13.001], [100.0, 13.001], [100.0, 13.0]]] }
    signature = Base64.strict_encode64(png_upload("signature.png", width: 600, height: 170).read)

    post crop_plots_path, params: { crop_plot: {
      name: "แปลงพร้อมภาพ", geometry_json: polygon.to_json,
      photos: [png_upload("field.png")], owner_signature_data: "data:image/png;base64,#{signature}"
    } }

    plot = CropPlot.last
    assert_redirected_to crop_plots_path(plot_id: plot.id)
    assert_equal 1, plot.photos.size
    assert plot.owner_signature.present?
    assert_equal 1, LibraryImage.where(source: "crop_signature").count
    assert_equal 0, LibraryImage.visible_to(@user).where(source: "crop_signature").count
    get photo_crop_plot_path(plot, plot.photos.first["id"], variant: "thumb")
    assert_response :success
    assert_equal "image/webp", response.media_type
  end
end
