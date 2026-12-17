module ProjectFinance
  # Optional e-LAAS report files per period. Only the signed-in user's own real budget is searched, so
  # another organization's attachment id is simply not found.
  class AttachmentsController < BaseController
    def create
      load_budget!(persist: true)
      period = params[:period].to_s
      return deny_period(period) unless workflow.can_edit?(period)

      FiscalYearBudgetAttachmentService.attach!(budget: @budget, period_key: period, upload: params[:file], user: current_user)
      redirect_to_entry(notice: "แนบไฟล์ #{helpers.finance_period_label(period)} เรียบร้อยแล้ว")
    rescue FiscalYearBudgetAttachmentService::InvalidUpload => error
      redirect_to_entry(alert: error.message)
    end

    def show
      load_budget!
      attachment = find_attachment
      return head :not_found unless attachment

      object = FiscalYearBudgetAttachmentService.download(attachment)
      send_data object.body.read, filename: attachment["filename"], type: attachment["content_type"].presence || object.content_type,
                                  disposition: "attachment"
    rescue FiscalYearBudgetAttachmentService::ObjectNotFound
      head :not_found
    end

    def destroy
      load_budget!
      period = @budget.periods.detect { |candidate| Array(candidate.attachments).any? { |item| item["id"] == params[:id].to_s } }
      return redirect_to_entry(alert: "ไม่พบไฟล์แนบ") unless period
      return deny_period(period.key) unless workflow.can_edit?(period.key)

      FiscalYearBudgetAttachmentService.remove!(budget: @budget, attachment_id: params[:id], user: current_user)
      redirect_to_entry(notice: "ลบไฟล์แนบเรียบร้อยแล้ว")
    end

    private

    def find_attachment
      @budget.periods.each do |period|
        found = Array(period.attachments).find { |item| item["id"] == params[:id].to_s }
        return found if found
      end
      nil
    end

    def deny_period(period)
      redirect_to_entry(alert: "#{helpers.finance_period_label(period)} แนบหรือลบไฟล์ไม่ได้ในสถานะปัจจุบัน")
    end
  end
end
