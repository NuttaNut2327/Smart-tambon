module ProjectFinance
  # Period workflow transitions: submit, approve, unlock and return to draft.
  class PeriodsController < BaseController
    NOTICES = {
      "submit" => "ส่ง %s ให้ผู้ดูแลอนุมัติแล้ว",
      "approve" => "อนุมัติและล็อก %s แล้ว",
      "unlock" => "ปลดล็อก %s แล้ว",
      "return" => "ตีกลับ %s เป็นร่างแล้ว"
    }.freeze

    def create
      load_budget!
      return redirect_to_entry(alert: STALE_MESSAGE) if stale_version?

      period = params[:period]
      confirmed = params[:confirmed] == "1"
      case params[:transition]
      when "submit" then workflow.submit!(period, confirmed: confirmed)
      when "approve" then workflow.approve!(period, confirmed: confirmed)
      when "unlock" then workflow.unlock!(period, reason: params[:reason])
      when "return" then workflow.return_to_draft!(period)
      end
      label = FiscalYearBudgetWorkflow::PERIOD_LABELS.fetch(period, period)
      redirect_to_entry(notice: format(NOTICES.fetch(params[:transition]), label))
    end
  end
end
