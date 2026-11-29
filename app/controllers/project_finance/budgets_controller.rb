module ProjectFinance
  # Entry page for one fiscal year: original budget, quarterly actuals, period workflow and amendments.
  class BudgetsController < BaseController
    STALE_MESSAGE = "ข้อมูลถูกแก้โดยผู้อื่นระหว่างที่คุณกรอก กรุณาตรวจสอบแล้วบันทึกใหม่".freeze

    def edit
      load_budget!(persist: true)
      @summary = FiscalYearBudgetSummary.new(@budget)
    end

    def update
      load_budget!
      # Optimistic lock: the form carries the revision it was rendered from.
      return redirect_to_entry(alert: STALE_MESSAGE) unless params[:version].to_i == @budget.revision

      skipped = workflow.update_values!(values_params)
      if skipped.any?
        labels = skipped.map { |key| FiscalYearBudgetWorkflow::PERIOD_LABELS.fetch(key, key) }.join(", ")
        redirect_to_entry(alert: "ช่วง #{labels} ล็อกหรือรออนุมัติ จึงไม่ได้บันทึก")
      else
        redirect_to_entry(notice: "บันทึกข้อมูลการเงินเรียบร้อยแล้ว")
      end
    end

    private

    def values_params
      categories = FiscalYearBudget::CATEGORIES.keys
      params.fetch(:values, {}).permit(FiscalYearBudget::PERIODS.index_with { categories }).to_h
    end
  end
end
