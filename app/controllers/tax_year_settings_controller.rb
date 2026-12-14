class TaxYearSettingsController < ApplicationController
  def edit
    @setting = find_or_build_setting
    return head :not_found unless TaxYearSetting::TAX_TYPES.key?(@setting.tax_type)
  end

  def update
    return head :forbidden unless current_user.subdistrict_admin? || current_user.system_admin?

    @setting = find_or_build_setting
    return head :not_found unless TaxYearSetting::TAX_TYPES.key?(@setting.tax_type)

    if @setting.update(params.require(:tax_year_setting).permit(:filing_starts_on, :filing_ends_on,
      :assessment_starts_on, :assessment_ends_on, :payment_starts_on, :payment_ends_on, :extended_filing_ends_on,
      :extended_assessment_ends_on, :extended_payment_ends_on, :notes))
      redirect_to tax_records_path(year: @setting.tax_year), notice: "บันทึกกำหนดการภาษีแล้ว"
    else
      render :edit, status: :unprocessable_entity
    end
  end

  private

  def find_or_build_setting
    attributes = { organization_key: current_user.organization_key,
                   tax_year: params[:year].to_i, tax_type: params[:tax_type] }
    TaxYearSetting.where(attributes).first || TaxYearSetting.new(attributes)
  end
end
