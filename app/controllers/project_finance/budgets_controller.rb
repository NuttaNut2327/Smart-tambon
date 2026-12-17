module ProjectFinance
  # Entry page for one fiscal year: original budget, quarterly actuals, period workflow and amendments.
  class BudgetsController < BaseController
    def new
      redirect_to project_finance_edit_budget_path(fiscal_year)
    end

    def edit
      load_budget!(persist: true)
      prepare_entry_page
    end

    def update
      load_budget!
      return render_rejected(STALE_MESSAGE) if stale_version?

      skipped = workflow.update_values!(values_params)
      if skipped.any?
        labels = skipped.map { |key| FiscalYearBudgetWorkflow::PERIOD_LABELS.fetch(key, key) }.join(", ")
        redirect_to_entry(alert: "ช่วง #{labels} ล็อกหรือรออนุมัติ จึงไม่ได้บันทึก")
      else
        redirect_to_entry(notice: "บันทึกข้อมูลการเงินเรียบร้อยแล้ว")
      end
    rescue FiscalYearBudgetWorkflow::Denied => error
      render_rejected(error.message)
    end

    private

    def values_params
      categories = FiscalYearBudget::CATEGORIES.keys
      params.fetch(:values, {}).permit(FiscalYearBudget::PERIODS.index_with { categories }).to_h
    end

    # A redirect would reload the figures from the database and lose what the user typed, so the
    # page is rendered again with the submitted values in the inputs.
    def render_rejected(message)
      @submitted_values = values_params
      prepare_entry_page
      flash.now[:alert] = message
      render :edit, status: :unprocessable_entity
    end

    def prepare_entry_page
      @summary = FiscalYearBudgetSummary.new(@budget)
      user_ids = @budget.periods.flat_map { |period| [period.submitted_by_id, period.approved_by_id] }.compact.uniq
      @usernames = user_ids.any? ? User.where(id: user_ids).pluck(:id, :username).to_h : {}
    end
  end
end
