module ProjectFinanceHelper
  PERIOD_STATUS_LABELS = { "draft" => "ร่าง", "submitted" => "รออนุมัติ", "locked" => "ล็อกแล้ว" }.freeze
  AMENDMENT_KIND_LABELS = { "transfer" => "โอนงบ", "supplementary" => "ข้อบัญญัติเพิ่มเติม", "other" => "อื่นๆ" }.freeze
  CHANGE_ACTION_LABELS = {
    "edit_value" => "แก้ไขตัวเลข", "submit" => "ส่งอนุมัติ", "approve" => "อนุมัติ", "unlock" => "ปลดล็อก",
    "return" => "ตีกลับเป็นร่าง", "add_amendment" => "เพิ่มรายการปรับงบ", "remove_amendment" => "ลบรายการปรับงบ",
    "attach" => "แนบไฟล์", "detach" => "ลบไฟล์แนบ"
  }.freeze

  # Plain value for an input so it round-trips through the parser: 1500000.50, blank when not entered.
  def finance_input_value(amount)
    amount.nil? ? "" : number_with_precision(amount, precision: 2, delimiter: "")
  end

  # The value the user typed when a rejected save re-renders the page, otherwise the stored amount.
  def finance_entry_value(amount, submitted)
    submitted.nil? ? finance_input_value(amount) : submitted
  end

  def finance_time(time) = time&.in_time_zone&.strftime("%Y-%m-%d %H:%M")

  def finance_change_amounts(entry)
    return "-" if entry.from.nil? && entry.to.nil?

    [entry.from, entry.to].map { |amount| amount.nil? ? "-" : finance_amount(amount) }.join(" → ")
  end

  def finance_amount(amount)
    number_with_delimiter(number_with_precision(amount.to_d, precision: 2))
  end

  def finance_signed_amount(amount)
    return "-" if amount.to_d.zero?

    "#{amount.positive? ? '+' : '−'}#{finance_amount(amount.abs)}"
  end

  # Short chart amount: millions to 1 decimal ("15.5 ล้าน"), plain baht under a million ("850,000 บาท").
  def finance_short_amount(amount, million_unit: "ล้าน")
    amount = amount.to_d
    return "#{number_with_precision(amount / 1_000_000, precision: 1, delimiter: ",")} #{million_unit}" if amount.abs >= 1_000_000

    "#{number_with_delimiter(amount.round)} บาท"
  end

  def finance_percent(percent)
    percent.nil? ? "-" : "#{number_with_precision(percent, precision: 1)}%"
  end

  def finance_period_label(key) = FiscalYearBudgetWorkflow::PERIOD_LABELS.fetch(key.to_s, key.to_s)
  def finance_period_status_label(status) = PERIOD_STATUS_LABELS.fetch(status.to_s, status.to_s)
  def finance_change_action_label(action) = CHANGE_ACTION_LABELS.fetch(action.to_s, action.to_s)
  def finance_amendment_kind_label(kind) = AMENDMENT_KIND_LABELS.fetch(kind.to_s, kind.to_s)
  def finance_category_label(key) = key.present? ? FiscalYearBudget::CATEGORIES.fetch(key, key) : "-"
end
