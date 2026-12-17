class TaxYearSettingsController < ApplicationController
  def edit
    @setting = find_or_build_setting
    return head :not_found unless TaxYearSetting::TAX_TYPES.key?(@setting.tax_type)

    redirect_to tax_records_path(year: @setting.tax_year, tax_type: @setting.tax_type, schedule: "edit")
  end

  def update
    return head :forbidden unless current_user.subdistrict_admin? || current_user.system_admin?

    @setting = find_or_build_setting
    return head :not_found unless TaxYearSetting::TAX_TYPES.key?(@setting.tax_type)

    permitted = params.require(:tax_year_setting).permit(:filing_starts_on, :filing_ends_on,
      :assessment_starts_on, :assessment_ends_on, :payment_starts_on, :payment_ends_on)
    reason = params.dig(:tax_year_setting, :change_reason).to_s.strip
    was_configured = @setting.schedule_configured?
    previous_dates = schedule_dates(@setting)
    @setting.assign_attributes(permitted)
    @setting.assign_attributes(extended_filing_ends_on: nil, extended_assessment_ends_on: nil,
      extended_payment_ends_on: nil)
    current_dates = schedule_dates(@setting)
    changed_fields = TaxYearSetting::SCHEDULE_FIELDS.filter_map do |field|
      next if previous_dates[field] == current_dates[field]

      [field, [previous_dates[field], current_dates[field]]]
    end.to_h
    @setting.errors.add(:base, "กรุณาระบุเหตุผลในการแก้ไข") if was_configured && changed_fields.any? && reason.blank?
    @setting.errors.add(:base, "ไม่มีการเปลี่ยนแปลงกำหนดการ") if changed_fields.empty?
    if changed_fields.any?
      @setting.revision_history = Array(@setting.revision_history) + [{
        "changed_at" => Time.current,
        "changed_by_user_id" => current_user.id,
        "action" => was_configured ? "updated" : "created",
        "reason" => reason,
        "changes" => changed_fields
      }]
    end

    if @setting.errors.empty? && @setting.save
      redirect_to tax_records_path(year: @setting.tax_year, tax_type: @setting.tax_type), notice: "บันทึกกำหนดการภาษีแล้ว"
    else
      flash[:tax_schedule_values] = permitted.to_h
      flash[:tax_schedule_reason] = reason
      flash[:tax_schedule_errors] = @setting.errors.full_messages
      redirect_to tax_records_path(year: @setting.tax_year, tax_type: @setting.tax_type, schedule: "edit")
    end
  end

  private

  def find_or_build_setting
    attributes = { organization_key: current_user.organization_key,
                   tax_year: params[:year].to_i, tax_type: params[:tax_type] }
    TaxYearSetting.where(attributes).first || TaxYearSetting.new(attributes)
  end

  def schedule_dates(setting)
    TaxYearSetting::SCHEDULE_FIELDS.index_with do |field|
      case field
      when "filing_ends_on" then setting.effective_filing_ends_on
      when "assessment_ends_on" then setting.effective_assessment_ends_on
      when "payment_ends_on" then setting.effective_payment_due_on
      else setting.public_send(field)
      end
    end
  end
end
