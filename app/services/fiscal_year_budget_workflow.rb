# Every rule about who may change what in a FiscalYearBudget: entry, submit/approve/unlock, budget
# amendments and the change log. Controllers stay thin wrappers around this class.
#
# All persistence goes through budget.save! on the parent document so that `revision`
# (the optimistic-lock token) is bumped on every change.
class FiscalYearBudgetWorkflow
  class Denied < StandardError; end

  PERIOD_LABELS = { "plan" => "ข้อบัญญัติ", "q1" => "Q1", "q2" => "Q2", "q3" => "Q3", "q4" => "Q4" }.freeze
  AMENDMENT_LABELS = {
    kind: "ประเภท", occurred_on: "วันที่", from_category: "หมวดต้นทาง", to_category: "หมวดปลายทาง", amount: "จำนวนเงิน"
  }.freeze
  NUMBER_FORMAT = /\A\d+(\.\d+)?\z/

  attr_reader :budget, :user

  def initialize(budget, user)
    @budget = budget
    @user = user
  end

  def member?
    !user.system_admin? && user.organization_key.present? && user.organization_key == budget.organization_key
  end

  def can_edit?(period_key)
    period = budget.period(period_key)
    return false unless period && entry_role?

    case period.status
    when "draft" then true
    when "submitted" then user.subdistrict_admin?
    else false
    end
  end

  def can_approve?
    user.subdistrict_admin? && member?
  end

  # values: { "plan" => { "tax" => "1,500,000.50" }, "q1" => { ... } }. Returns the period keys skipped
  # because they are not editable by this user. Input is fully validated before anything is applied.
  def update_values!(values)
    require_entry_role!
    parsed = parse_values(values)
    skipped = []
    changed = false
    parsed.each do |period_key, amounts|
      unless can_edit?(period_key)
        skipped << period_key
        next
      end
      changed |= apply_amounts(period_key, amounts)
    end
    # A no-op must not save: saving bumps revision and would cause false optimistic-lock conflicts.
    persist! if changed
    skipped
  end

  def submit!(period_key, confirmed:)
    period = fetch_period(period_key)
    require_entry_role!
    raise Denied, "#{label(period_key)} ส่งตรวจแล้วหรือถูกล็อกแล้ว ส่งซ้ำไม่ได้" unless period.status == "draft"
    raise Denied, "ต้องยืนยันว่าบันทึกข้อมูลใน e-LAAS แล้วก่อนส่งตรวจ" unless confirmed == true
    raise Denied, "#{label(period_key)} ยังไม่มีข้อมูลให้ส่งตรวจ" unless budget.period_has_data?(period_key)

    period.assign_attributes(status: "submitted", submitted_by_id: user.id, submitted_at: Time.current)
    log("submit", period: period_key)
    persist!
  end

  def approve!(period_key, confirmed:)
    period = fetch_period(period_key)
    require_approver!
    raise Denied, "#{label(period_key)} ถูกล็อกแล้ว อนุมัติซ้ำไม่ได้" if period.status == "locked"
    raise Denied, "ต้องยืนยันว่าตรวจสอบกับ e-LAAS แล้วก่อนอนุมัติ" unless confirmed == true
    raise Denied, "#{label(period_key)} ยังไม่มีข้อมูลให้อนุมัติ" unless budget.period_has_data?(period_key)

    period.assign_attributes(status: "locked", approved_by_id: user.id, approved_at: Time.current, unlock_reason: nil)
    log("approve", period: period_key)
    persist!
  end

  def unlock!(period_key, reason:)
    period = fetch_period(period_key)
    require_approver!
    raise Denied, "#{label(period_key)} ยังไม่ถูกล็อก ปลดล็อกไม่ได้" unless period.status == "locked"
    raise Denied, "ต้องระบุเหตุผลในการปลดล็อก" if reason.to_s.strip.empty?

    period.assign_attributes(status: "draft", unlock_reason: reason.to_s.strip, approved_by_id: nil, approved_at: nil)
    log("unlock", period: period_key, note: reason.to_s.strip)
    persist!
  end

  def return_to_draft!(period_key)
    period = fetch_period(period_key)
    require_approver!
    raise Denied, "#{label(period_key)} ไม่ได้อยู่ในสถานะส่งตรวจ ส่งกลับแก้ไขไม่ได้" unless period.status == "submitted"

    period.assign_attributes(status: "draft", submitted_by_id: nil, submitted_at: nil)
    log("return", period: period_key)
    persist!
  end

  # attrs may come straight from a form: strings for amount and date.
  def add_amendment!(attrs)
    require_entry_role!
    attrs = attrs.to_h.symbolize_keys
    kind = attrs[:kind].to_s
    raise Denied, "ประเภทการปรับงบไม่ถูกต้อง" unless FiscalYearBudget::Amendment::KINDS.include?(kind)

    amendment = budget.amendments.build(
      kind: kind,
      occurred_on: parse_date(attrs[:occurred_on]),
      from_category: attrs[:from_category].presence,
      to_category: attrs[:to_category].to_s,
      amount: parse_amount(attrs[:amount], "จำนวนเงิน"),
      reference: attrs[:reference],
      note: attrs[:note],
      created_by_id: user.id,
      created_by_name: user.username
    )
    log("add_amendment", category: amendment.to_category, field: "amount", to: amendment.amount,
                         note: [kind, amendment.from_category, amendment.reference].compact_blank.join(" "))
    persist!
    amendment
  end

  def remove_amendment!(id)
    require_entry_role!
    raise Denied, "ลบรายการปรับงบไม่ได้เมื่อข้อบัญญัติถูกล็อกแล้ว" if budget.period("plan")&.status == "locked"

    amendment = budget.amendments.detect { |candidate| candidate.id.to_s == id.to_s }
    raise Denied, "ไม่พบรายการปรับงบ" unless amendment

    ensure_removal_keeps_budgets_valid!(amendment)
    log("remove_amendment", category: amendment.to_category, field: "amount", from: amendment.amount,
                            note: [amendment.kind, amendment.from_category, amendment.reference].compact_blank.join(" "))
    # Embedded delete/replace on a persisted parent would write immediately, outside save!. Writing the
    # attribute array instead is deferred, so the single save! below removes it, logs it and bumps revision.
    budget[:amendments] = budget.attributes["amendments"].reject { |attributes| attributes["_id"] == amendment.id }
    persist!
    budget.reload
  end

  private

  def entry_role?
    member? && (user.subdistrict_admin? || user.subdistrict_user?)
  end

  def require_entry_role!
    raise Denied, "ไม่มีสิทธิ์แก้ไขข้อมูลการเงินขององค์กรนี้" unless entry_role?
  end

  def require_approver!
    raise Denied, "เฉพาะผู้ดูแลขององค์กรเท่านั้นที่ดำเนินการนี้ได้" unless can_approve?
  end

  def fetch_period(period_key)
    budget.period(period_key) || raise(Denied, "ช่วงเวลาไม่ถูกต้อง: #{period_key}")
  end

  def label(period_key) = PERIOD_LABELS.fetch(period_key.to_s, period_key.to_s)

  def money_field(period_key) = period_key.to_s == "plan" ? :planned : :"actual_#{period_key}"

  def parse_values(values)
    values.to_h.each_with_object({}) do |(period_key, amounts), parsed|
      period_key = period_key.to_s
      raise Denied, "ช่วงเวลาไม่ถูกต้อง: #{period_key}" unless FiscalYearBudget::PERIODS.include?(period_key)

      parsed[period_key] = amounts.to_h.each_with_object({}) do |(category, raw), result|
        category = category.to_s
        raise Denied, "หมวดไม่ถูกต้อง: #{category}" unless FiscalYearBudget::CATEGORIES.key?(category)

        result[category] = parse_amount(raw, FiscalYearBudget::CATEGORIES[category])
      end
    end
  end

  # Blank means "not entered" (nil). Commas and spaces are stripped.
  def parse_amount(raw, name)
    return parse_numeric(raw, name) if raw.is_a?(Numeric)

    text = raw.to_s.gsub(/[,\s]/, "")
    return nil if text.empty?
    raise Denied, "ตัวเลขไม่ถูกต้อง: #{name}" unless NUMBER_FORMAT.match?(text)

    BigDecimal(text)
  end

  def parse_numeric(raw, name)
    raise Denied, "ตัวเลขไม่ถูกต้อง: #{name}" unless raw.is_a?(Integer) || raw.to_d.finite?

    raw.is_a?(Integer) ? BigDecimal(raw) : BigDecimal(raw.to_s)
  rescue ArgumentError, TypeError, FloatDomainError
    raise Denied, "ตัวเลขไม่ถูกต้อง: #{name}"
  end

  def parse_date(raw)
    return raw if raw.is_a?(Date)
    raise Denied, "ต้องระบุวันที่" if raw.to_s.strip.empty?

    Date.iso8601(raw.to_s.strip)
  rescue Date::Error
    raise Denied, "วันที่ไม่ถูกต้อง"
  end

  def apply_amounts(period_key, amounts)
    field = money_field(period_key)
    changed = false
    amounts.each do |category, value|
      line = budget.line(category)
      next if line[field] == value

      log("edit_value", period: period_key, category: category, field: field.to_s, from: line[field], to: value)
      line[field] = value
      changed = true
    end
    budget.period(period_key).last_edited_by_id = user.id if changed
    changed
  end

  def log(action, period: nil, category: nil, field: nil, from: nil, to: nil, note: nil)
    budget.change_entries.build(user_id: user.id, username: user.username, action: action, period: period,
                                category: category, field: field, from: from, to: to, note: note)
  end

  # Checks revised budgets without the amendment, leaving the association untouched.
  def ensure_removal_keeps_budgets_valid!(amendment)
    remaining = budget.amendments.reject { |candidate| candidate.equal?(amendment) }
    messages = budget.lines.filter_map do |line|
      next unless FiscalYearBudget::CATEGORIES.key?(line.category)
      next if line.planned.to_d + delta_for(remaining, line.category) >= 0

      "งบหลังปรับของ#{FiscalYearBudget::CATEGORIES[line.category]}ติดลบไม่ได้"
    end
    raise Denied, messages.join(", ") if messages.any?
  end

  # Mirrors FiscalYearBudget#amendment_delta for an arbitrary amendment list.
  def delta_for(amendments, category)
    amendments.sum(BigDecimal("0")) do |amendment|
      delta = amendment.to_category == category ? amendment.amount.to_d : BigDecimal("0")
      delta -= amendment.amount.to_d if amendment.kind == "transfer" && amendment.from_category == category
      delta
    end
  end

  def persist!
    budget.updated_by_id = user.id
    budget.save!
    true
  rescue Mongoid::Errors::Validations
    messages = error_messages
    budget.reload if budget.persisted?
    raise Denied, messages.join(", ")
  end

  def error_messages
    messages = budget.errors[:base].to_a
    budget.lines.each do |line|
      line.errors.each { |error| messages << [FiscalYearBudget::CATEGORIES[line.category], error.message].compact.join(" ") }
    end
    budget.amendments.each do |amendment|
      amendment.errors.each { |error| messages << [AMENDMENT_LABELS[error.attribute], error.message].compact.join(" ") }
    end
    messages.presence || ["ข้อมูลไม่ถูกต้อง"]
  end
end
