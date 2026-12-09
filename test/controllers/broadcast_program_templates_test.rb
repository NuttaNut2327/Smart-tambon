require "test_helper"

# Prevention news "agents": the programme form can start from a ready-made template.
class BroadcastProgramTemplatesTest < ActionDispatch::IntegrationTest
  setup do
    @province = Province.create!(code: "A96", name_th: "จังหวัดทดสอบแม่แบบ")
    @subdistrict = @province.subdistricts.create!(code: "A9601", name_th: "ทดสอบแม่แบบ")
    @admin = User.create!(username: "template_admin", password: "Password123!", role: :subdistrict_admin, subdistrict: @subdistrict)
    sign_in @admin
  end

  teardown do
    BroadcastProgram.where(organization_key: @admin&.organization_key).delete_all
    @admin&.destroy
    @subdistrict&.destroy
    @province&.destroy
  end

  test "new form prefills the forecast alert template and saves its settings" do
    get new_broadcast_program_path(template: "forecast_alert")
    assert_response :success
    assert_select ".broadcast-program-identity" do
      assert_select "input[name='broadcast_program[name]'][value='เตือนภัยล่วงหน้า 3 วัน']"
      assert_select "input#broadcast_program_enabled[role=switch][checked]", 1
    end
    assert_select ".broadcast-schedule input#broadcast_program_enabled", 0
    assert_select "input#source_disaster_history[checked]"
    assert_select "input#broadcast_program_schedule_enabled[role=switch][checked]"
    assert_select "[data-time-list] select[name='broadcast_program[schedule_hours][]'] option[value='06'][selected]"
    assert_select "[data-time-list] select[name='broadcast_program[schedule_minutes][]'] option[value='30'][selected]"
    assert_select ".broadcast-day", text: "วันพฤหัสบดี"
    assert_select "input[type=checkbox][name='broadcast_program[alert_only]'][checked]"
    assert_select ".broadcast-templates a", BroadcastProgram::TEMPLATES.size

    post broadcast_programs_path, params: { broadcast_program: { name: "เตือนภัยเช้า", prompt: "เตือนภัย", data_sources: %w[weather_forecast disaster_history],
                                                                  schedule_enabled: "1", schedule_hours: ["06", "17"], schedule_minutes: ["30", "05"], schedule_days: %w[1 4],
                                                                  alert_only: "1", history_years: "3" } }
    program = BroadcastProgram.find_by(organization_key: @admin.organization_key)
    assert program.alert_only?
    assert_equal 3, program.history_years
    assert_equal ["06:30", "17:05"], program.schedule_times
    assert_equal %w[1 4], program.schedule_days

    get edit_broadcast_program_path(program)
    assert_select "[data-time-list] [data-time-slot]", 2
    assert_select "[data-time-list] select[name='broadcast_program[schedule_minutes][]'] option[value='05'][selected]"
    assert_select ".broadcast-day input[checked]", 2

    patch broadcast_program_path(program), params: { broadcast_program: { schedule_enabled: "0", schedule_hours: ["06", "17"],
                                                                          schedule_minutes: ["30", "05"], schedule_days: %w[1 4] } }
    assert_redirected_to broadcasts_path
    refute program.reload.schedule_enabled?
    assert_equal ["06:30", "17:05"], program.schedule_times
    assert_equal %w[1 4], program.schedule_days
  end

  test "pausing a programme preserves its schedule and renders the two switches independently" do
    program = BroadcastProgram.create!(organization_key: @admin.organization_key, name: "ข่าวเช้า", schedule_times: ["08:15"])

    patch broadcast_program_path(program), params: { broadcast_program: { enabled: "0" } }
    assert_redirected_to broadcasts_path
    refute program.reload.enabled?
    assert program.schedule_enabled?
    assert_equal ["08:15"], program.schedule_times

    get edit_broadcast_program_path(program)
    assert_select ".broadcast-program-identity input#broadcast_program_enabled[role=switch]:not([checked])"
    assert_select ".broadcast-schedule input#broadcast_program_schedule_enabled[role=switch][checked]"
  end

  test "a partially selected time returns to the form without losing the chosen hour" do
    post broadcast_programs_path, params: { broadcast_program: { name: "ข่าวเช้า", prompt: "สรุปข่าว",
                                                                  schedule_hours: ["07"], schedule_minutes: [""] } }
    assert_response :unprocessable_entity
    assert_select ".form-errors", text: /รูปแบบเวลาไม่ถูกต้อง/
    assert_select "[data-time-list] select[name='broadcast_program[schedule_hours][]'] option[value='07'][selected]"
  end
end
