module ProjectFinance
  # Budget transfers and supplementary budgets recorded during the year.
  class AmendmentsController < BaseController
    def create
      load_budget!
      workflow.add_amendment!(params.require(:amendment).permit(:kind, :occurred_on, :from_category, :to_category,
                                                                :amount, :reference, :note).to_h)
      redirect_to_entry(notice: "เพิ่มรายการปรับงบเรียบร้อยแล้ว")
    end

    def destroy
      load_budget!
      workflow.remove_amendment!(params[:id])
      redirect_to_entry(notice: "ลบรายการปรับงบเรียบร้อยแล้ว")
    end
  end
end
