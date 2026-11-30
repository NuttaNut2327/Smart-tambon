# Shared plumbing for the finance pages: the signed-in user's organization, the fiscal year from the
# URL, the budget document and its workflow. Every rule about who may change what lives in
# FiscalYearBudgetWorkflow; these controllers only translate requests and redirects.
module ProjectFinance
  class BaseController < ApplicationController
    STALE_MESSAGE = "ข้อมูลถูกแก้โดยผู้อื่นระหว่างที่คุณกรอก กรุณาตรวจสอบแล้วบันทึกใหม่".freeze

    before_action :require_organization_member!
    before_action :require_valid_fiscal_year!

    rescue_from FiscalYearBudgetWorkflow::Denied do |error|
      redirect_to project_finance_edit_budget_path(fiscal_year), alert: error.message
    end

    helper_method :fiscal_year, :workflow

    private

    # A system_admin belongs to no อบต.; they switch accounts to work on one. The overview page
    # overrides this to render that hint itself instead of redirecting.
    def system_admin_hint_page? = false

    def require_organization_member!
      if current_user.system_admin?
        redirect_to project_finance_overview_path unless system_admin_hint_page?
      elsif organization_key.blank?
        redirect_to projects_path, alert: "บัญชีนี้ยังไม่ได้ผูกกับองค์กร จึงใช้ข้อมูลการเงินไม่ได้"
      end
    end

    def require_valid_fiscal_year!
      return if fiscal_year.between?(2500, 2700)

      redirect_to projects_path, alert: "ปีงบประมาณไม่ถูกต้อง"
    end

    def organization_key = current_user.organization_key

    def fiscal_year
      @fiscal_year ||= params[:fiscal_year].presence&.to_i || Project.current_fiscal_year
    end

    # Only the organization's real document, never demo data, so entries survive demo data being
    # switched off. A year with no document yet is built in memory and only saved when someone who
    # may enter figures opens the entry page (persist: true).
    def load_budget!(persist: false)
      @workflow = nil
      @budget = FiscalYearBudget.real_for(organization_key, fiscal_year) ||
                FiscalYearBudget.build_for(organization_key: organization_key, fiscal_year: fiscal_year, user: current_user)
      if persist && @budget.new_record? && workflow.can_edit?("plan")
        @budget = FiscalYearBudget.find_or_create_real_for!(organization_key: organization_key, fiscal_year: fiscal_year,
                                                            user: current_user)
        @workflow = nil
      end
      @budget
    end

    def workflow
      @workflow ||= FiscalYearBudgetWorkflow.new(@budget, current_user)
    end

    # Optimistic lock: every form that changes the budget carries the revision it was rendered from,
    # so nobody saves or approves figures they have not seen.
    def stale_version? = params[:version].to_i != @budget.revision

    def redirect_to_entry(**flash)
      redirect_to project_finance_edit_budget_path(fiscal_year), **flash
    end
  end
end
