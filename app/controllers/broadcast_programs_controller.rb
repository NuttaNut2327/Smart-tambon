# News programmes of one อบต.: prompt, data sources, schedule, voice and channels. Managed by the อบต. admin.
class BroadcastProgramsController < ApplicationController
  before_action :require_organization_member!
  before_action :require_program_manager!, except: :run
  before_action :set_program, only: %i[edit update destroy run]

  def new
    @program = BroadcastProgram.from_template(params[:template], organization_key: current_user.organization_key)
    @program.name ||= "ข่าวประจำวัน"
    load_options
  end

  def create
    @program = BroadcastProgram.new(organization_key: current_user.organization_key, subdistrict_id: current_user.subdistrict_id,
                                    created_by: current_user.username)
    assign_form
    return(load_options || render(:new, status: :unprocessable_entity)) unless @program.save

    redirect_to broadcasts_path, notice: "เพิ่มรายการข่าว #{@program.name} เรียบร้อยแล้ว"
  end

  def edit = load_options

  def update
    assign_form
    return(load_options || render(:edit, status: :unprocessable_entity)) unless @program.save

    redirect_to broadcasts_path, notice: "บันทึกรายการข่าว #{@program.name} เรียบร้อยแล้ว"
  end

  def destroy
    @program.destroy
    redirect_to broadcasts_path, notice: "ลบรายการข่าว #{@program.name} แล้ว (ข่าวที่สร้างไว้ยังอยู่)"
  end

  # "สร้างข่าวตอนนี้": queue a manual run; the worker summarises it within a few seconds.
  def run
    broadcast = Broadcasts::Runner.queue(@program, trigger: "manual", user: current_user)
    redirect_to broadcast_path(broadcast), notice: "กำลังสรุปข่าวจากข้อมูลล่าสุด…"
  end

  private

  def set_program
    @program = BroadcastProgram.for_organization(current_user.organization_key).find(params[:id])
  rescue Mongoid::Errors::DocumentNotFound
    redirect_to broadcasts_path, alert: "ไม่พบรายการข่าว"
  end

  def load_options
    @channels = NotificationChannel.for_organization(current_user.organization_key).order_by(kind: :asc, name: :asc).to_a
    @ai_providers = AiProvider.enabled.ordered.to_a
    @tts_providers = TtsProvider.available_to(current_user.organization_key).enabled.ordered.to_a
    @pa_clips = BroadcastIntro.for_organization(current_user.organization_key).in_library.asc(:name).to_a
    nil
  end

  def assign_form
    fields = params.require(:broadcast_program)
    attributes = program_params
    if fields.key?(:destination_ids)
      ids = fields.permit(destination_ids: []).fetch(:destination_ids, []).compact_blank
      attributes = attributes.merge(@program.delivery_attributes_for(ids, notify_staff: fields[:notify_staff] == "1"))
    end
    @program.assign_attributes(attributes.merge(updated_by: current_user.username))
    assign_schedule(fields)
  end

  def assign_schedule(fields)
    time_fields = fields.permit(:schedule_times_text, schedule_hours: [], schedule_minutes: [])
    unless time_fields.key?(:schedule_hours) || time_fields.key?(:schedule_minutes)
      @program.schedule_times_text = time_fields[:schedule_times_text]
      return
    end

    hours = time_fields.fetch(:schedule_hours, [])
    minutes = time_fields.fetch(:schedule_minutes, [])
    @schedule_slots = Array.new([hours.size, minutes.size].max) { |index| [hours[index], minutes[index]] }
    @program.schedule_times_text = @schedule_slots.filter_map { |hour, minute| "#{hour}:#{minute}" if hour.present? || minute.present? }.join(",")
  end

  def program_params
    params.require(:broadcast_program).permit(:name, :prompt, :lookahead_days, :max_words, :schedule_enabled, :auto_publish, :publish_to_public_web, :enabled, :alert_only, :history_years,
                                              :ai_provider_id, :tts_provider_id, :tts_voice, :pa_intro_id, :pa_outro_id,
                                              :internal_alert_level, :internal_alert_hours,
                                              data_sources: [], schedule_days: [], channel_ids: [], delivery_modes: [])
  end

  def require_organization_member!
    return if current_user.organization_key.present? && !system_admin?

    redirect_to broadcasts_path, alert: "รายการข่าวเป็นของแต่ละ อบต. — เข้าสู่ระบบด้วยบัญชีของ อบต. เพื่อจัดการ"
  end

  def require_program_manager!
    return if current_user.subdistrict_admin?

    redirect_to broadcasts_path, alert: "เฉพาะผู้ดูแลประจำ อบต. เท่านั้นที่ตั้งค่ารายการข่าวได้"
  end
end
