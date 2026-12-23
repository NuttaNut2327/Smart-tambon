require "test_helper"
require_relative "../support/object_store_stub"

class CropPlotsFlowTest < ActionDispatch::IntegrationTest
  include ObjectStoreStub

  setup do
    LibraryImage.delete_all
    AgriculturalMarketPrice.delete_all
    stub_object_store
    @user = User.create!(username: "crop_flow_admin", email: "crop_flow_admin@example.test",
      password: "Password123!", role: :system_admin)
    sign_in @user
  end

  teardown do
    CropPlot.delete_all
    AgriculturalMarketPrice.delete_all
    MapLayerPreference.where(user_id: @user.id).delete_all if @user
    LibraryImage.delete_all
    restore_object_store
    @user&.destroy
  end

  test "crop type filter limits map boundaries to matching plant or animal plots" do
    geometry = { "type" => "Polygon", "coordinates" => [[[100, 13], [100.001, 13],
      [100.001, 13.001], [100, 13.001], [100, 13]]] }
    rice = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      geometry: geometry, farm_activities: [{ "id" => "rice", "category" => "ทำนา", "kind" => "ข้าว" }])
    cow = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      geometry: geometry, farm_activities: [{ "id" => "cow", "category" => "เลี้ยงสัตว์", "kind" => "กระบือ" }])

    get crop_plots_path(crop: "กระบือ")
    assert_response :success
    assert_select "label", text: /ชนิดพืชหรือสัตว์/
    assert_select "#crop-plots-data", text: /#{cow.id}/
    assert_select "#crop-plots-data", text: /#{rice.id}/, count: 0
  end

  test "cycle selection stores the matching quantity and price units" do
    period = Date.current.prev_month
    { "ข้าวเปลือกเจ้าหอมมะลิ ความชื้น 15" => "บาท/ตัน", "มะพร้าวแห้ง ใหญ่" => "บาท/ร้อยผล" }.each do |name, unit|
      AgriculturalMarketPrice.create!(year_th: period.year + 543, month: period.month,
        product_name: name, province_code: "TH00", value: 100, unit: unit)
    end
    polygon = { "type" => "Polygon", "coordinates" => [[[100, 13], [100.001, 13],
      [100.001, 13.001], [100, 13.001], [100, 13]]] }
    plot = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      name: "แปลงทดสอบหน่วย", geometry: polygon,
      farm_activities: [{ "id" => "rice", "category" => "ทำนา", "kind" => "ข้าว", "production_mode" => "seasonal" },
        { "id" => "coconut", "category" => "ทำสวน", "kind" => "มะพร้าว", "production_mode" => "seasonal" }])

    post crop_cycles_crop_plot_path(plot), params: { crop_cycle: {
      activity_id: "rice", crop_selection: "ข้าวเปลือกเจ้าหอมมะลิ ความชื้น 15", planted_on: "2026-11-01",
      expected_harvest_on: "2027-01-31", status: "growing",
      expected_yield: "0.8", reference_price: "15000", price_unit: "บาท/กก."
    } }

    assert_redirected_to crop_plots_path(plot_id: plot.id)
    cycle = plot.reload.crop_cycles.last
    assert_equal "ข้าวเปลือกเจ้าหอมมะลิ ความชื้น 15", cycle["crop"]
    assert_equal "rice", cycle["activity_id"]
    assert_equal "ข้าว", cycle["activity_kind"]
    assert_equal "ตัน/ไร่", cycle["yield_unit"]
    assert_equal "บาท/ตัน", cycle["price_unit"]
    assert_equal "0.8", cycle["expected_yield"]

    post crop_cycles_crop_plot_path(plot), params: { crop_cycle: {
      activity_id: "coconut", crop_selection: "มะพร้าวแห้ง ใหญ่", planted_on: "2027-02-01",
      expected_harvest_on: "2027-04-30", status: "growing",
      expected_yield: "12", reference_price: "900", price_unit: "บาท/ร้อยผล"
    } }
    assert_redirected_to crop_plots_path(plot_id: plot.id)
    assert_equal "มะพร้าวแห้ง ใหญ่", plot.reload.crop_cycles.last["crop"]
    assert_equal "ร้อยผล/ไร่", plot.crop_cycles.last["yield_unit"]

    assert_no_difference -> { plot.reload.crop_cycles.size } do
      post crop_cycles_crop_plot_path(plot), params: { crop_cycle: {
        activity_id: "rice", crop_selection: "กระบือ", planted_on: "2027-05-01",
        expected_harvest_on: "2027-10-01", status: "growing",
        expected_yield: "10", reference_price: "10000"
      } }
    end

    get new_crop_plot_path
    assert_select "[data-crop-selection] option[value='ข้าวเปลือกเจ้าหอมมะลิ ความชื้น 15']", count: 1
    assert_select "[data-crop-selection] option[value='other']", count: 0
    assert_select "[data-crop-selection] option[value='ไข่ไก่']", count: 0
    assert_select "[data-crop-activity-list] input[data-crop-activity-kind]", count: 1
  end

  test "cycle requires expected yield and reference price" do
    polygon = { "type" => "Polygon", "coordinates" => [[[100, 13], [100.001, 13],
      [100.001, 13.001], [100, 13.001], [100, 13]]] }
    plot = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      name: "แปลงตรวจช่องบังคับ", geometry: polygon,
      farm_activities: [{ "id" => "shrimp", "category" => "เพาะเลี้ยงสัตว์น้ำ", "kind" => "กุ้งขาว", "production_mode" => "batch" }])

    post crop_cycles_crop_plot_path(plot), params: { crop_cycle: {
      activity_id: "shrimp", crop_selection: "กุ้งขาว", planted_on: "2026-11-01",
      expected_harvest_on: "2027-01-31", status: "growing", expected_yield: "500"
    } }

    assert_empty plot.reload.crop_cycles
  end

  test "production cards follow activities and empty cards do not create cycles" do
    polygon = { type: "Polygon", coordinates: [[[100.0, 13.0], [100.001, 13.0],
      [100.001, 13.001], [100.0, 13.001], [100.0, 13.0]]] }
    get new_crop_plot_path
    assert_select "[data-crop-add-cycle]", count: 0
    assert_select "#crop-cycle-template [data-crop-cycle-row]", count: 1

    post crop_plots_path, params: { crop_plot: { geometry_json: polygon.to_json,
      farm_activities: {
        "0" => { id: "rice", category: "ทำนา", kind: "ข้าว", production_mode: "seasonal" },
        "1" => { id: "corn", category: "ทำไร่", kind: "ข้าวโพด", production_mode: "seasonal" }
      }, new_crop_cycles: {
        "0" => { activity_id: "rice", crop: "ข้าวเปลือก", planted_on: "2026-05-01",
          expected_harvest_on: "2026-10-01", expected_yield: "500", reference_price: "10", status: "growing" },
        "1" => { activity_id: "corn", crop_selection: "", planted_on: "", expected_harvest_on: "",
          expected_yield: "", reference_price: "", status: "planting" }
      } } }

    assert_response :redirect
    assert_equal 2, CropPlot.last.farm_activities.size
    assert_equal ["rice"], CropPlot.last.crop_cycles.map { |cycle| cycle["activity_id"] }
  end

  test "deleting an activity requires confirmation and removes only its linked production" do
    polygon = { "type" => "Polygon", "coordinates" => [[[100, 13], [100.001, 13],
      [100.001, 13.001], [100, 13.001], [100, 13]]] }
    rice = { "id" => "rice", "category" => "ทำนา", "kind" => "ข้าว", "production_mode" => "seasonal" }
    corn = { "id" => "corn", "category" => "ทำไร่", "kind" => "ข้าวโพด", "production_mode" => "seasonal" }
    cycles = [["rice-1", "rice"], ["rice-2", "rice"], ["corn-1", "corn"]].map do |id, activity_id|
      { "id" => id, "activity_id" => activity_id, "crop" => "ผลผลิต #{id}",
        "planted_on" => "2026-05-01", "expected_harvest_on" => "2026-10-01", "status" => "growing" }
    end
    plot = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      name: "แปลงกิจกรรมผสม", geometry: polygon, farm_activities: [rice, corn], crop_cycles: cycles)

    patch crop_plot_path(plot), params: { crop_plot: { farm_activities: { "0" => corn } } }
    assert_response :unprocessable_entity
    assert_match(/ยืนยันการลบกิจกรรม/, response.body)
    assert_equal 3, plot.reload.crop_cycles.size
    assert_equal 2, plot.farm_activities.size

    patch crop_plot_path(plot), params: { crop_plot: { farm_activities: { "0" => corn },
      deleted_activity_ids: ["rice"] } }
    assert_response :redirect
    assert_equal ["corn"], plot.reload.farm_activities.map { |activity| activity["id"] }
    assert_equal ["corn-1"], plot.crop_cycles.map { |cycle| cycle["id"] }
  end

  test "rejects dates that contradict saved production and survey records" do
    polygon = { "type" => "Polygon", "coordinates" => [[[100, 13], [100.001, 13],
      [100.001, 13.001], [100, 13.001], [100, 13]]] }
    activity = { "id" => "rice", "category" => "ทำนา", "kind" => "ข้าว", "production_mode" => "seasonal" }
    cycle = { "id" => "round-1", "activity_id" => "rice", "crop" => "ข้าวเปลือก",
      "planted_on" => "2026-05-01", "expected_harvest_on" => "2026-10-01", "status" => "growing" }
    plot = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      name: "แปลงตรวจวันที่", geometry: polygon, farm_activities: [activity], crop_cycles: [cycle])

    patch crop_plot_path(plot), params: { crop_plot: { parcel_id: "P-DATE",
      farm_activities: { "0" => activity.merge("ended_on" => "2026-09-01") } } }
    assert_response :unprocessable_entity
    assert_match(/วันที่เลิกทำกิจกรรม/, response.body)
    assert_nil plot.reload.farm_activities.first["ended_on"]

    post crop_cycles_crop_plot_path(plot), params: { crop_cycle: { activity_id: "rice",
      crop: "ข้าวเปลือก", planted_on: "2026-12-01", expected_harvest_on: "2026-11-01",
      status: "growing", expected_yield: "100", reference_price: "10" } }
    assert_redirected_to crop_plots_path(plot_id: plot.id)
    assert_equal 1, plot.reload.crop_cycles.size

    patch crop_cycle_crop_plot_path(plot, cycle_id: "round-1"), params: { crop_cycle: {
      activity_id: "rice", crop: "ข้าวเปลือก", planted_on: "2026-05-01",
      expected_harvest_on: "2026-04-01", status: "growing",
      expected_yield: "100", reference_price: "10" } }
    assert_equal "2026-10-01", plot.reload.crop_cycles.first["expected_harvest_on"]

    post crop_plots_path, params: { crop_plot: { parcel_id: "P-FUTURE", geometry_json: polygon.to_json,
      surveyed_on: Date.current.tomorrow.iso8601,
      buildings: { "0" => { kind: "ยุ้งฉาง", built_year: (Date.current.year + 544).to_s } } } }
    assert_response :unprocessable_entity
    assert_match(/วันที่ลงพื้นที่|ปีที่สร้าง/, response.body)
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
    assert_select "[data-crop-step-panel='2'] h2", text: "รอบผลิตและข้อมูลผลผลิต"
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
      farm_activities: { "0" => { id: "mixed", category: "ทำไร่", kind: "พืชผสม", production_mode: "seasonal" } },
      new_crop_cycles: { "0" => { activity_id: "mixed", crop: "ข้าว", season: "นาปี", planted_on: "2026-05-01",
        expected_harvest_on: "2026-10-01", status: "growing", expected_yield_kg_per_rai: "500",
        reference_price_baht_per_kg: "10" } } } }

    plot = CropPlot.last
    assert_redirected_to crop_plots_path(plot_id: plot.id)
    assert_equal ["ข้าว"], plot.crop_cycles.map { |cycle| cycle["crop"] }
    assert_equal "500", plot.crop_cycles.first["expected_yield_kg_per_rai"]
    assert_equal "10", plot.crop_cycles.first["reference_price_baht_per_kg"]
    assert plot.crop_cycles.first["id"].present?

    patch crop_plot_path(plot), params: { crop_plot: { parcel_id: "P-CYCLE",
      farm_activities: { "0" => { id: "mixed", category: "ทำไร่", kind: "พืชผสม", production_mode: "seasonal" } },
      new_crop_cycles: { "1" => { activity_id: "mixed", crop: "ถั่ว", planted_on: "2026-11-01",
        expected_harvest_on: "2027-02-01", status: "planting",
        expected_yield_kg_per_rai: "200", reference_price_baht_per_kg: "8" } } } }

    assert_redirected_to crop_plots_path(plot_id: plot.id)
    assert_equal ["ข้าว", "ถั่ว"], plot.reload.crop_cycles.map { |cycle| cycle["crop"] }

    first_cycle_id = plot.crop_cycles.first["id"]
    patch crop_cycle_crop_plot_path(plot, cycle_id: first_cycle_id), params: { crop_cycle: {
      activity_id: "mixed", crop: "ข้าวหอมมะลิ", season: "นาปี", planted_on: "2026-05-01",
      expected_harvest_on: "2026-10-01", status: "growing",
      expected_yield_kg_per_rai: "650", reference_price_baht_per_kg: "12" } }
    assert_redirected_to crop_plots_path(plot_id: plot.id)
    assert_equal 2, plot.reload.crop_cycles.size
    assert_equal "ข้าวหอมมะลิ", plot.crop_cycles.first["crop"]
    assert_equal "650", plot.crop_cycles.first["expected_yield_kg_per_rai"]
    assert_equal "12", plot.crop_cycles.first["reference_price_baht_per_kg"]
    assert_equal "ข้าว", plot.crop_cycles.first.dig("edit_history", 0, "before", "crop")

    get edit_crop_plot_path(plot)
    assert_response :success
    assert_select "[data-crop-existing-cycle] [data-crop-cycle-edit]", count: 2
    assert_select "[data-crop-existing-cycle] [data-crop-cycle-delete-open]", count: 2
    assert_select "[data-crop-cycle-delete-dialog]", count: 1
    assert_select "[data-crop-existing-editor][hidden]", count: 2
    assert_select "form#crop-cycle-edit-#{first_cycle_id}[action='#{crop_cycle_crop_plot_path(plot, cycle_id: first_cycle_id)}']", count: 1
    assert_select "[data-crop-existing-editor] input[form='crop-cycle-edit-#{first_cycle_id}'][name='crop_cycle[expected_yield]']", count: 1
    assert_select "[data-crop-cycle-dialog]", count: 0

    delete delete_crop_cycle_crop_plot_path(plot, cycle_id: first_cycle_id)
    assert_redirected_to edit_crop_plot_path(plot, step: 2)
    assert_equal 1, plot.reload.crop_cycles.size
    assert_equal "ถั่ว", plot.crop_cycles.first["crop"]
    get edit_crop_plot_path(plot, step: 2)
    assert_response :success
    assert_select "[data-crop-existing-cycle]", count: 1
    assert_select "[data-crop-existing-cycle] strong", text: "ถั่ว", count: 1
    assert_select "[data-crop-cycle-list]", count: 1

    delete delete_crop_cycle_crop_plot_path(plot, cycle_id: plot.crop_cycles.first["id"]), as: :json
    assert_response :success
    assert_equal 0, JSON.parse(response.body)["remaining_count"]
    assert_empty plot.reload.crop_cycles
  end

  test "planting cycles remain in history and are entered from the index modal" do
    plot = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      name: "แปลงรอบปลูก", geometry: { "type" => "Polygon", "coordinates" => [[[100, 13], [100.001, 13], [100.001, 13.001], [100, 13.001], [100, 13]]] },
      area_rai: 1, farm_activities: [{ "id" => "mixed", "category" => "ทำไร่", "kind" => "พืชทดสอบ", "production_mode" => "seasonal" }])

    get crop_plots_path(plot_id: plot.id)
    assert_response :success
    assert_select "[data-crop-cycle-dialog]"
    assert_select ".crop-map-stage > [data-crop-map]", count: 1
    assert_select ".crop-map-stage > .crop-detail-card[hidden]", count: 1
    assert_select ".crop-map-stage [data-crop-detail-close]", count: 1
    assert_select ".crop-detail-card [data-crop-plot-actions]", count: 1
    assert_select ".crop-list-card", count: 0
    assert_select ".crop-map-card [data-crop-detail-card]", count: 1
    assert_select ".crop-detail-card [data-crop-settings-trigger]", count: 0
    assert_select ".crop-detail-card [data-crop-plot-actions] [data-crop-edit-link]", count: 1
    assert_select "[data-crop-delete-dialog]", count: 1

    2.times do |number|
      post crop_cycles_crop_plot_path(plot), params: { crop_cycle: {
        activity_id: "mixed", crop: "ข้าวรอบ #{number + 1}", season: "ฝน", planted_on: "2026-01-01",
        expected_harvest_on: "2026-05-01", status: "growing",
        expected_yield_kg_per_rai: "500", reference_price_baht_per_kg: "10"
      } }
      assert_redirected_to crop_plots_path(plot_id: plot.id)
    end
    assert_equal ["ข้าวรอบ 1", "ข้าวรอบ 2"], plot.reload.crop_cycles.map { |cycle| cycle["crop"] }
    get crop_plots_path(plot_id: plot.id)
    assert_select ".crop-list-card", count: 0
    get edit_crop_plot_path(plot)
    assert_select ".crop-existing-cycles li", count: 2
    assert_select ".crop-existing-cycle-period span", text: /1 ม.ค. 2569 – 1 พ.ค. 2569/, count: 2
  end

  test "index delete form token remains valid for the selected plot" do
    plot = CropPlot.create!(organization_key: @user.organization_key, owner_user_id: @user.id,
      name: "แปลงลบทดสอบ", geometry: { "type" => "Polygon", "coordinates" =>
        [[[100, 13], [100.001, 13], [100.001, 13.001], [100, 13.001], [100, 13]]] })
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    get crop_plots_path(plot_id: plot.id)
    token = css_select("[data-crop-settings-delete-form] input[name='authenticity_token']").first["value"]
    assert token.present?

    delete crop_plot_path(plot), params: { authenticity_token: token }
    assert_redirected_to crop_plots_path
    assert_nil CropPlot.where(id: plot.id).first
  ensure
    ActionController::Base.allow_forgery_protection = previous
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
