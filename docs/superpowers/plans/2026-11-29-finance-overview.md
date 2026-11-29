# ภาพรวมการเงิน อบต. Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** เพิ่มแท็บ "ภาพรวมการเงิน" ในหน้าโครงการ ให้ อบต. กรอกยอดตั้งต้นตามข้อบัญญัติ รายการโอนงบ/ข้อบัญญัติเพิ่มเติม และยอดจริงรายไตรมาส แล้วดูเป็นการ์ดสรุป Sankey และตาราง % เบิกจ่าย แยกรายปีและเทียบปีได้

**Architecture:** Mongoid document เดียวต่อ `organization_key × fiscal_year × simulated` (`FiscalYearBudget`) มี embedded lines / amendments / periods / change log ตัวเลขที่คำนวณทั้งหมดอยู่ใน `FiscalYearBudgetSummary` (PORO แบบ `ProjectBudgetSummary`) ขั้นตอนส่ง/อนุมัติ/ปลดล็อกอยู่ใน `FiscalYearBudgetWorkflow` Sankey คำนวณ layout ใน `FiscalYearBudgetSankey` แล้ววาดเป็น SVG ใน partial ฝั่ง server Controller อยู่ใต้ namespace `ProjectFinance::`

**Tech Stack:** Rails 7.2, Mongoid, Minitest (integration + unit), ERB server-rendered HTML/SVG, AWS S3 SDK → MinIO สำหรับไฟล์แนบ

**Spec:** `docs/superpowers/specs/2026-11-29-finance-overview-design.md`

**Execution:** Subagent-driven (ผู้ใช้เลือก 2026-11-29) — ใช้ superpowers:subagent-driven-development

## Global Constraints

- ปีงบ พ.ศ. เริ่ม 1 ต.ค.: ใช้ `Project.current_fiscal_year(date)`; Q1 = ต.ค.–ธ.ค., Q2 = ม.ค.–มี.ค., Q3 = เม.ย.–มิ.ย., Q4 = ก.ค.–ก.ย.
- คีย์หมวดคงที่ — รายรับ: `tax`, `fees`, `property_income`, `misc_income`, `shared_tax`, `general_grant`; รายจ่าย: `central`, `personnel`, `operations`, `investment`, `other_expense`, `subsidy`
- ป้ายไทย — รายรับ: ภาษีอากร · ค่าธรรมเนียม ค่าปรับ และใบอนุญาต · รายได้จากทรัพย์สิน · รายได้เบ็ดเตล็ด · ภาษีจัดสรร · เงินอุดหนุนทั่วไป; รายจ่าย: งบกลาง · งบบุคลากร · งบดำเนินงาน · งบลงทุน · งบรายจ่ายอื่น · งบเงินอุดหนุน
- "รายได้จัดเก็บเอง" ใน Sankey = `tax + fees + property_income + misc_income`
- เงินเป็นบาท ทศนิยม 2 ตำแหน่ง ห้ามติดลบ (รวมถึงงบหลังปรับของทุกหมวด)
- `actual_qN` คือยอด **ของไตรมาสนั้น** ไม่ใช่สะสม; `nil` = ยังไม่กรอก ต่างจาก `0`
- ข้อมูลของ อบต. หนึ่งต้องมองไม่เห็นจาก อบต. อื่น; `system_admin` ที่ไม่ได้สลับบัญชีเห็นแค่ข้อความแนะนำให้ "สลับบัญชี"
- เกณฑ์เตือน (ค่าคงที่ใน `FiscalYearBudgetSummary`): ปีปัจจุบันคาดหวัง 25% ต่อไตรมาสที่กรอกแล้ว เตือนเมื่อต่ำกว่าเป้า ≥ 10 จุด; ปีที่ปิดแล้วเตือนเมื่อ < 85%; ไตรมาสตามปฏิทินจบเกิน 45 วันแต่ยังไม่มีข้อมูล → ป้าย "ยังไม่ได้กรอก Qn"
- ขั้นตอนต้องเบา: ไฟล์แนบไม่บังคับ แต่ส่ง/อนุมัติต้องติ๊ก "ยอดตรงกับรายงาน e-LAAS"
- ไม่เพิ่มไลบรารี JS; ใช้ class CSS ของหน้าโครงการเดิม; อ่านได้ทั้งโหมดสว่างและมืด
- ทดสอบทั้งหมดด้วย `docker compose run --rm web bin/rails test`

## Review Focus

1. ผู้ใช้กรอกตัวเลขมีจุลภาค เช่น `1,500,000.50` → ต้องเก็บเป็น 1500000.5 ไม่ใช่ 1 หรือ error (Task 4)
2. หมวดที่งบหลังปรับเป็น 0 (ไม่ได้ตั้งงบ) → % เบิกจ่ายแสดง "-" ไม่หารศูนย์ ไม่เตือน (Task 2)
3. โอนงบออกจากหมวดมากกว่าที่มี → ปฏิเสธพร้อมข้อความ ไม่ปล่อยงบหลังปรับติดลบ (Task 1)
4. สองคนเปิดหน้ากรอกพร้อมกัน คนหลังกดบันทึกด้วยฟอร์มเก่า → ปฏิเสธ "ข้อมูลถูกแก้โดยผู้อื่น" ไม่เขียนทับเงียบๆ (Task 4)
5. ส่ง PATCH ปลอมมาแก้ช่องของไตรมาสที่ล็อกแล้ว หรือ `compare` เป็นปีที่ไม่มีข้อมูล/ปีเดียวกัน → ค่าที่ล็อกไม่เปลี่ยน; หน้าภาพรวมยังแสดงได้และไม่มีคอลัมน์เทียบ (Task 4, Task 5)

---

## File Structure

| ไฟล์ | หน้าที่ |
|---|---|
| `app/models/fiscal_year_budget.rb` | document หลัก, ค่าคงที่หมวด/ช่วง, validation, `for_organization` |
| `app/models/fiscal_year_budget/line.rb`, `amendment.rb`, `period.rb`, `change_entry.rb` | embedded documents |
| `app/models/fiscal_year_budget_summary.rb` | ตัวเลขคำนวณทั้งหมด + เตือน + เทียบปี |
| `app/services/fiscal_year_budget_workflow.rb` | สิทธิ์ต่อช่วง, บันทึกยอด, ส่ง/อนุมัติ/ปลดล็อก/ตีกลับ, ปรับงบ |
| `app/services/fiscal_year_budget_attachment_service.rb` | อัปโหลด/ดาวน์โหลด/ลบไฟล์แนบใน MinIO |
| `app/services/fiscal_year_budget_sankey.rb` | layout ของ Sankey (node/link geometry) |
| `app/controllers/project_finance/*.rb` | base, overviews, budgets, periods, amendments, attachments |
| `app/views/project_finance/...` , `app/views/projects/_tabs.html.erb` | หน้าภาพรวม, หน้ากรอก, แท็บ |
| `test/support/finance_fixtures.rb` | สร้าง province/subdistrict/users สำหรับทดสอบ |

---

### Task 1: Model `FiscalYearBudget` และ embedded documents

**Files:**
- Create: `app/models/fiscal_year_budget.rb`, `app/models/fiscal_year_budget/line.rb`, `app/models/fiscal_year_budget/amendment.rb`, `app/models/fiscal_year_budget/period.rb`, `app/models/fiscal_year_budget/change_entry.rb`
- Create: `test/support/finance_fixtures.rb`
- Modify: `app/models/demo_data.rb` (เพิ่ม kind `fiscal_year_budgets`)
- Test: `test/models/fiscal_year_budget_test.rb`

**Interfaces:**
- Produces:
  - `FiscalYearBudget::REVENUE_CATEGORIES`, `EXPENSE_CATEGORIES` — `Hash<String key, String label>` ตามลำดับใน Global Constraints; `OWN_REVENUE = %w[tax fees property_income misc_income]`; `CATEGORIES = REVENUE.merge(EXPENSE)`
  - `FiscalYearBudget::PERIODS = %w[plan q1 q2 q3 q4]`, `QUARTERS = %w[q1 q2 q3 q4]`
  - fields: `organization_key:String`, `fiscal_year:Integer`, `simulated:Boolean(false)`, `created_by_id`, `updated_by_id:Integer`; `embeds_many :lines, :amendments, :periods, :change_entries`
  - `Line`: `side` (`"revenue"|"expense"`), `category`, `planned:BigDecimal?`, `actual_q1..actual_q4:BigDecimal?`, `program:String?`; `#actual(quarter) -> BigDecimal?`
  - `Amendment`: `kind` (`transfer|supplementary|other`), `occurred_on:Date`, `from_category:String?`, `to_category:String`, `amount:BigDecimal`, `reference:String?`, `note:String?`, `created_by_id:Integer`, `created_by_name:String`
  - `Period`: `key`, `status` (`draft|submitted|locked`, default `draft`), `submitted_by_id/at`, `approved_by_id/at`, `last_edited_by_id`, `unlock_reason`, `attachments:Array<Hash>` (`id, filename, content_type, size, key, uploaded_by, uploaded_at`)
  - `ChangeEntry`: `at:Time`, `user_id`, `username`, `action:String`, `period:String?`, `category:String?`, `field:String?`, `from:BigDecimal?`, `to:BigDecimal?`, `note:String?`
  - `FiscalYearBudget.build_for(organization_key:, fiscal_year:, user:) -> FiscalYearBudget` — สร้างครบ 12 lines (planned/actual = nil) และ 5 periods สถานะ draft
  - `FiscalYearBudget.for_organization(organization_key, fiscal_year) -> FiscalYearBudget?` — ข้อมูลจริงก่อน ถ้าไม่มีและ `DemoData.visible?` จึงคืนข้อมูลตัวอย่าง
  - `FiscalYearBudget.years_for(organization_key) -> Array<Integer>` (desc, ผ่าน `DemoData.filter`)
  - `#line(category) -> Line`, `#period(key) -> Period`, `#amendment_delta(category) -> BigDecimal`
  - `FinanceFixtures#finance_org` คืน `{ admin:, staff:, other_admin:, system_admin: }` (admin+staff อยู่ subdistrict เดียวกัน, other_admin อยู่อีกตำบล) — ใช้วิธีสร้าง subdistrict แบบ `create_subdistrict` ใน `test/controllers/tts_providers_test.rb:152`

- [ ] **Step 1: เขียน test ที่ล้ม** ใน `test/models/fiscal_year_budget_test.rb`

```ruby
test "build_for creates every category line and period" do
  budget = FiscalYearBudget.build_for(organization_key: "subdistrict:1", fiscal_year: 2570, user: @users[:admin])
  assert_equal FiscalYearBudget::CATEGORIES.keys.sort, budget.lines.map(&:category).sort
  assert_equal %w[plan q1 q2 q3 q4], budget.periods.map(&:key)
  assert budget.periods.all? { _1.status == "draft" }
  assert_nil budget.line("tax").actual("q1")
end

test "rejects negative amounts and unknown categories" do
  budget = build_budget
  budget.line("tax").planned = -1
  refute budget.valid?
  budget.line("tax").planned = 10
  budget.lines.first.category = "bogus"
  refute budget.valid?
end

test "one real and one demo document may share an organization and year" do
  build_budget.save!
  assert build_budget(simulated: true).save
  refute build_budget.save   # duplicate real → uniqueness error
end

test "transfer larger than the source category's revised budget is invalid" do
  budget = build_budget
  budget.line("central").planned = 1_000
  budget.amendments.build(kind: "transfer", occurred_on: Date.new(2027, 1, 5), from_category: "central",
                          to_category: "investment", amount: 1_500, created_by_id: 1, created_by_name: "a")
  refute budget.valid?
  assert_includes budget.errors.full_messages.join, "งบกลาง"
end

test "supplementary amendment needs no source and adds to the target" do
  budget = build_budget
  budget.amendments.build(kind: "supplementary", occurred_on: Date.new(2027, 3, 1), to_category: "investment",
                          amount: 500, created_by_id: 1, created_by_name: "a")
  assert budget.valid?
  assert_equal 500, budget.amendment_delta("investment")
end

test "for_organization prefers real data and hides demo data when switched off" do
  demo = build_budget(simulated: true).tap(&:save!)
  DemoData.visible_flag = true
  assert_equal demo, FiscalYearBudget.for_organization("subdistrict:1", 2570)
  real = build_budget.tap(&:save!)
  assert_equal real, FiscalYearBudget.for_organization("subdistrict:1", 2570)
  real.destroy; DemoData.visible_flag = false
  assert_nil FiscalYearBudget.for_organization("subdistrict:1", 2570)
end
```

- [ ] **Step 2: รัน test ให้ล้ม**
Run: `docker compose run --rm web bin/rails test test/models/fiscal_year_budget_test.rb`
Expected: FAIL `uninitialized constant FiscalYearBudget`

- [ ] **Step 3: Implement model และ embedded documents ตาม Interfaces**
  - ใช้ `Mongoid::Timestamps`; unique index `{ organization_key: 1, fiscal_year: 1, simulated: 1 }` + `validates_uniqueness_of :fiscal_year, scope: %i[organization_key simulated]`
  - validation: ปี 2500–2700 (แบบ `Project`), ทุกเงิน ≥ 0, `category`/`from_category`/`to_category` อยู่ใน `CATEGORIES` และ `side` ตรงกับหมวด, transfer ต้องมี `from_category` ≠ `to_category` และ side เดียวกัน, amount > 0, งบหลังปรับ (`planned.to_d + amendment_delta`) ของทุกหมวดต้อง ≥ 0 — ข้อความ error ใช้ป้ายไทยของหมวด
  - `amendment_delta(c)` = Σ amount ที่ `to_category == c` − Σ amount ที่ transfer และ `from_category == c`
  - เพิ่ม `"fiscal_year_budgets" => { model: "FiscalYearBudget", label: "ภาพรวมการเงิน", task: nil }` ใน `DemoData::KINDS` (ถ้า view ของ KINDS ใช้ `task` ให้ซ่อนปุ่ม simulate เมื่อเป็น nil)
  - เพิ่ม `FiscalYearBudget` ใน `setup` ของ `test/test_helper.rb` delete_all list

- [ ] **Step 4: รัน test ให้ผ่าน** — คำสั่งเดียวกับ Step 2, Expected: PASS

- [ ] **Step 5: Commit**
```bash
git add app/models/fiscal_year_budget.rb app/models/fiscal_year_budget app/models/demo_data.rb test/models/fiscal_year_budget_test.rb test/support/finance_fixtures.rb test/test_helper.rb
git commit -m "Add FiscalYearBudget model for organization finance figures"
```

---

### Task 2: `FiscalYearBudgetSummary`

**Files:**
- Create: `app/models/fiscal_year_budget_summary.rb`
- Test: `test/models/fiscal_year_budget_summary_test.rb`

**Interfaces:**
- Consumes: `FiscalYearBudget` (Task 1)
- Produces:
  - `FiscalYearBudgetSummary.new(budget, today: Date.current, compare: nil)` (`compare` = `FiscalYearBudget?` อีกปี)
  - ค่าคงที่ `EXPECTED_PER_QUARTER = 25`, `SLOW_MARGIN = 10`, `CLOSED_YEAR_MIN = 85`, `MISSING_GRACE_DAYS = 45`
  - `Row = Struct(:category, :label, :side, :original, :adjustment, :revised, :actual, :percent, :warning, :compare_actual, :compare_revised, :delta)` — `percent` เป็น `Float?` (nil เมื่อ revised = 0), `warning` เป็น `nil | :slow`
  - `#rows(side) -> Array<Row>` ตามลำดับหมวด
  - `#totals(side) -> { original:, revised:, actual: }`; `#balance(mode) -> BigDecimal` (mode `:planned` ใช้ revised, `:actual` ใช้ actual; รายรับ − รายจ่าย ติดลบได้)
  - `#spend_percent -> Float?` (รายจ่ายจริงรวม / รายจ่ายหลังปรับรวม)
  - `#entered_quarters -> Array<String>` (ไตรมาสที่มี line ใดๆ ไม่ nil); `#latest_quarter -> String?`
  - `#missing_quarters -> Array<String>` (จบตามปฏิทินเกิน 45 วัน และไม่อยู่ใน entered)
  - `#unapproved_periods -> Array<String>` (สถานะ ≠ locked และมีข้อมูล)
  - `#change_percent(side) -> Float?` เทียบ actual รวมกับปี compare; `#compare? -> Boolean`
  - `FiscalYearBudgetSummary.quarter_end(fiscal_year, quarter) -> Date` — FY2570: q1 → 2026-12-31, q2 → 2027-03-31, q3 → 2027-06-30, q4 → 2027-09-30

- [ ] **Step 1: เขียน test ที่ล้ม**

```ruby
test "revised budget, cumulative actual and percent per row" do
  budget = budget_with(planned: { "investment" => 7_000_000, "central" => 15_500_000 },
                       actual: { q1: { "investment" => 300_000, "central" => 3_900_000 } })
  add_transfer(budget, from: "central", to: "investment", amount: 500_000)
  row = summary(budget, today: Date.new(2027, 1, 10)).rows(:expense).find { _1.category == "investment" }
  assert_equal [7_000_000, 500_000, 7_500_000, 300_000], [row.original, row.adjustment, row.revised, row.actual].map(&:to_i)
  assert_in_delta 4.0, row.percent, 0.01
end

test "zero revised budget yields nil percent and no warning" do
  row = summary(budget_with(actual: { q1: { "subsidy" => 100 } }), today: Date.new(2027, 1, 10)).rows(:expense).find { _1.category == "subsidy" }
  assert_nil row.percent
  assert_nil row.warning
end

test "slow warning counts entered quarters, not calendar quarters" do
  budget = budget_with(planned: { "investment" => 1_000, "central" => 1_000 },
                       actual: { q1: { "investment" => 140, "central" => 250 } })
  s = summary(budget, today: Date.new(2027, 5, 20))         # Q2 ended 50 days ago but not entered
  assert_equal :slow, s.rows(:expense).find { _1.category == "investment" }.warning   # 14% < 25-10
  assert_nil s.rows(:expense).find { _1.category == "central" }.warning
  assert_equal ["q2"], s.missing_quarters
  assert_equal "q1", s.latest_quarter
end

test "quarter ending less than 45 days ago is not missing" do
  assert_empty summary(budget_with(actual: { q1: { "central" => 1 } }), today: Date.new(2027, 4, 30)).missing_quarters
end

test "closed year warns below 85 percent" do
  budget = budget_with(year: 2569, planned: { "operations" => 100 }, actual: { q4: { "operations" => 84 } })
  assert_equal :slow, summary(budget, today: Date.new(2027, 1, 10)).rows(:expense).find { _1.category == "operations" }.warning
end

test "balance can be negative and compare columns appear only with a compare year" do
  budget = budget_with(actual: { q1: { "tax" => 100, "central" => 250 } })
  assert_equal(-150, summary(budget).balance(:actual).to_i)
  refute summary(budget).compare?
  prev = budget_with(year: 2569, actual: { q1: { "central" => 200 } })
  s = summary(budget, compare: prev)
  assert s.compare?
  assert_equal 50, s.rows(:expense).find { _1.category == "central" }.delta.to_i
end
```
(helper `budget_with(year: 2570, planned: {}, actual: {})` และ `add_transfer` สร้าง budget ในหน่วยความจำผ่าน `FiscalYearBudget.build_for`)

- [ ] **Step 2: รัน test ให้ล้ม** — `docker compose run --rm web bin/rails test test/models/fiscal_year_budget_summary_test.rb` → FAIL uninitialized constant

- [ ] **Step 3: Implement** ตาม Interfaces — warning ใช้เฉพาะ side `:expense`; ปีปัจจุบัน (`fiscal_year == Project.current_fiscal_year(today)`) เป้า = `25 × entered_quarters.size`, เตือนเมื่อ `percent < เป้า − 10` และ `entered_quarters` ไม่ว่าง; ปีที่ `< current` เตือนเมื่อ `percent < 85`; ปีอนาคตไม่เตือน `delta = actual − compare_actual`

- [ ] **Step 4: รันให้ผ่าน** → PASS

- [ ] **Step 5: Commit** `git commit -m "Add FiscalYearBudgetSummary for finance figures and warnings"`

---

### Task 3: `FiscalYearBudgetWorkflow` — สิทธิ์ ขั้นตอน การปรับงบ และประวัติ

**Files:**
- Create: `app/services/fiscal_year_budget_workflow.rb`
- Test: `test/services/fiscal_year_budget_workflow_test.rb`

**Interfaces:**
- Consumes: `FiscalYearBudget` (Task 1)
- Produces:
  - `FiscalYearBudgetWorkflow.new(budget, user)`; `class Denied < StandardError` (ข้อความไทย)
  - `#member? -> Boolean` (`!user.system_admin? && user.organization_key == budget.organization_key`)
  - `#can_edit?(period_key) -> Boolean`: draft → admin/staff ขององค์กร; submitted → admin เท่านั้น; locked → false
  - `#can_approve? -> Boolean` (`subdistrict_admin?` และ member)
  - `#update_values!(values) -> Array<String>` — `values` = `{ "plan" => { "tax" => "1,500,000.50", ... }, "q1" => {...} }` แปลงตัวเลขโดยตัด `,` และช่องว่าง; ค่าว่าง = `nil`; ข้ามช่วงที่ `can_edit?` เป็น false แล้วคืน key ของช่วงที่ข้าม; เขียน `ChangeEntry(action: "edit_value")` เฉพาะค่าที่เปลี่ยนจริง; ตั้ง `last_edited_by_id` ของช่วง; `budget.save!`
  - `#submit!(period_key, confirmed:)` — draft → submitted; ต้อง `confirmed == true` และมีข้อมูลในช่วงนั้น
  - `#approve!(period_key, confirmed:)` — draft หรือ submitted → locked โดย admin (อนุมัติยอดที่ตัวเองกรอกได้); บันทึก `approved_by_id/at`
  - `#unlock!(period_key, reason:)` — locked → draft โดย admin; `reason` ห้ามว่าง; เก็บใน `unlock_reason`
  - `#return_to_draft!(period_key)` — submitted → draft โดย admin
  - `#add_amendment!(attrs) -> Amendment` — member ที่เป็น admin/staff; ทำได้ทุกเวลา
  - `#remove_amendment!(id)` — ได้เฉพาะเมื่อช่วง `plan` ไม่ locked
  - ทุก method ที่เปลี่ยนสถานะเขียน `ChangeEntry` (`action`: `submit|approve|unlock|return|add_amendment|remove_amendment|attach|detach`) และ raise `Denied` เมื่อไม่มีสิทธิ์

- [ ] **Step 1: เขียน test ที่ล้ม**

```ruby
test "staff edits drafts but cannot approve" do
  wf = workflow(:staff)
  assert_empty wf.update_values!("plan" => { "tax" => "1,500,000.50" })
  assert_equal BigDecimal("1500000.5"), @budget.reload.line("tax").planned
  assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.approve!("plan", confirmed: true) }
end

test "admin may approve figures they entered themselves without submitting" do
  wf = workflow(:admin)
  wf.update_values!("q1" => { "central" => "100" })
  wf.approve!("q1", confirmed: true)
  period = @budget.reload.period("q1")
  assert_equal "locked", period.status
  assert_equal @users[:admin].id, period.approved_by_id
  assert_equal @users[:admin].id, period.last_edited_by_id
end

test "submit and approve require the e-LAAS confirmation but no attachment" do
  wf = workflow(:staff)
  wf.update_values!("q1" => { "central" => "100" })
  assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.submit!("q1", confirmed: false) }
  wf.submit!("q1", confirmed: true)
  assert_equal "submitted", @budget.reload.period("q1").status
end

test "locked period values are skipped and unchanged" do
  workflow(:admin).tap { _1.update_values!("q1" => { "central" => "100" }) }.approve!("q1", confirmed: true)
  skipped = workflow(:admin).update_values!("q1" => { "central" => "999" })
  assert_equal ["q1"], skipped
  assert_equal 100, @budget.reload.line("central").actual("q1").to_i
end

test "submitted period is editable only by admin" do
  workflow(:staff).tap { _1.update_values!("q1" => { "central" => "1" }) }.submit!("q1", confirmed: true)
  refute workflow(:staff).can_edit?("q1")
  assert workflow(:admin).can_edit?("q1")
end

test "unlock needs a reason" do
  wf = workflow(:admin)
  wf.update_values!("plan" => { "tax" => "1" }); wf.approve!("plan", confirmed: true)
  assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.unlock!("plan", reason: " ") }
  wf.unlock!("plan", reason: "แก้ยอดตามข้อบัญญัติ")
  assert_equal "draft", @budget.reload.period("plan").status
end

test "amendments can be added after the plan is locked but not removed" do
  wf = workflow(:admin)
  wf.update_values!("plan" => { "central" => "1000" }); wf.approve!("plan", confirmed: true)
  amendment = wf.add_amendment!(kind: "transfer", occurred_on: "2027-01-05", from_category: "central",
                                to_category: "investment", amount: "200", reference: "คำสั่ง 12/2570")
  assert_raises(FiscalYearBudgetWorkflow::Denied) { wf.remove_amendment!(amendment.id) }
end

test "other organizations and unswitched system admins are denied" do
  refute workflow(:other_admin).member?
  refute workflow(:system_admin).member?
  assert_raises(FiscalYearBudgetWorkflow::Denied) { workflow(:other_admin).update_values!("plan" => { "tax" => "1" }) }
end

test "every change is recorded in the change log" do
  workflow(:staff).update_values!("plan" => { "tax" => "5" })
  entry = @budget.reload.change_entries.last
  assert_equal ["edit_value", "plan", "tax", nil], [entry.action, entry.period, entry.category, entry.from]
  assert_equal 5, entry.to
end
```

- [ ] **Step 2: รันให้ล้ม** — `docker compose run --rm web bin/rails test test/services/fiscal_year_budget_workflow_test.rb` → FAIL

- [ ] **Step 3: Implement** ตาม Interfaces — ตัวเลขที่ parse ไม่ได้ (เช่น `"abc"`) ให้ raise `Denied` ข้อความ "ตัวเลขไม่ถูกต้อง: <ป้ายหมวด>"

- [ ] **Step 4: รันให้ผ่าน** → PASS

- [ ] **Step 5: Commit** `git commit -m "Add workflow for finance entry, approval and budget amendments"`

---

### Task 4: Routes, base controller และหน้ากรอก (budgets / periods / amendments)

**Files:**
- Modify: `config/routes.rb` (วางก่อน `resources :projects` บรรทัด 176)
- Create: `app/controllers/project_finance/base_controller.rb`, `budgets_controller.rb`, `periods_controller.rb`, `amendments_controller.rb`
- Create: `app/views/project_finance/budgets/edit.html.erb`, `app/views/projects/_tabs.html.erb`
- Modify: `app/views/projects/index.html.erb` (render `_tabs` ใต้ `city-heading`)
- Test: `test/controllers/project_finance_budgets_test.rb`

**Interfaces:**
- Consumes: Task 1 (`build_for`, `for_organization`), Task 3 (`FiscalYearBudgetWorkflow`)
- Produces (routes):

```ruby
scope "projects/finance", module: :project_finance, as: :project_finance do
  get "", to: "overviews#show", as: :overview                                   # project_finance_overview_path
  get ":fiscal_year/edit", to: "budgets#edit", as: :edit_budget                 # project_finance_edit_budget_path(2570)
  patch ":fiscal_year", to: "budgets#update", as: :budget
  post ":fiscal_year/periods/:period/:transition", to: "periods#create", as: :period_transition,
       constraints: { period: /plan|q[1-4]/, transition: /submit|approve|unlock|return/ }
  post ":fiscal_year/amendments", to: "amendments#create", as: :amendments
  delete ":fiscal_year/amendments/:id", to: "amendments#destroy", as: :amendment
  post ":fiscal_year/periods/:period/attachments", to: "attachments#create", as: :attachments, constraints: { period: /plan|q[1-4]/ }
  get ":fiscal_year/attachments/:id", to: "attachments#show", as: :attachment
  delete ":fiscal_year/attachments/:id", to: "attachments#destroy"
end
```
  (`fiscal_year` constraint `/\d{4}/`; route `attachments` ใช้ใน Task 6, `overview` ใน Task 5)
- `ProjectFinance::BaseController`:
  - `before_action :require_organization_member!` — `system_admin` → redirect ไป `project_finance_overview_path` (ยกเว้น overviews#show ซึ่ง render hint เอง)
  - `#organization_key`, `#fiscal_year` (จาก params; default `Project.current_fiscal_year`), `#load_budget!` (สร้างด้วย `build_for` แล้ว save เมื่อเปิดหน้ากรอกครั้งแรก), `#workflow`
  - `rescue_from FiscalYearBudgetWorkflow::Denied` → redirect กลับหน้ากรอกพร้อม `alert: error.message`
- `_tabs` partial: `render "projects/tabs", active: :projects | :finance` แสดง [โครงการ] [ภาพรวมการเงิน]

- [ ] **Step 1: เขียน integration test ที่ล้ม**

```ruby
test "staff saves figures with commas and sees them again" do
  sign_in @users[:staff]
  get project_finance_edit_budget_path(2570)
  assert_response :success
  version = css_select("input[name=version]").first["value"]
  patch project_finance_budget_path(2570), params: { version:, values: { plan: { tax: "1,500,000.50" } } }
  assert_redirected_to project_finance_edit_budget_path(2570)
  assert_equal BigDecimal("1500000.5"), FiscalYearBudget.for_organization(@users[:staff].organization_key, 2570).line("tax").planned
end

test "stale form is rejected instead of overwriting" do
  sign_in @users[:staff]
  get project_finance_edit_budget_path(2570)
  stale = css_select("input[name=version]").first["value"]
  patch project_finance_budget_path(2570), params: { version: stale, values: { plan: { tax: "1" } } }
  patch project_finance_budget_path(2570), params: { version: stale, values: { plan: { tax: "2" } } }
  assert_match "ข้อมูลถูกแก้โดยผู้อื่น", flash[:alert]
  assert_equal 1, FiscalYearBudget.last.line("tax").planned.to_i
end

test "crafted patch to a locked quarter leaves it unchanged" do
  budget = locked_q1_budget(central: 100)          # helper uses workflow as admin
  sign_in @users[:admin]
  patch project_finance_budget_path(2570), params: { version: budget.updated_at.to_f.to_s, values: { q1: { central: "999" } } }
  assert_equal 100, budget.reload.line("central").actual("q1").to_i
  assert_match "Q1", flash[:alert]
end

test "admin approves q1 via transition route" do
  sign_in @users[:admin]
  seed_q1(central: 100)
  post project_finance_period_transition_path(2570, "q1", "approve"), params: { confirmed: "1" }
  assert_equal "locked", FiscalYearBudget.last.period("q1").status
end

test "adding a transfer amendment" do
  sign_in @users[:staff]
  seed_plan(central: 1000)
  post project_finance_amendments_path(2570), params: { amendment: { kind: "transfer", occurred_on: "2027-01-05",
       from_category: "central", to_category: "investment", amount: "200", reference: "คำสั่ง 12/2570" } }
  assert_equal 1, FiscalYearBudget.last.amendments.size
end

test "other organization cannot open the entry page of this one" do
  seed_plan(central: 1000)
  sign_in @users[:other_admin]
  get project_finance_edit_budget_path(2570)
  assert_response :success                                             # opens its own (empty) year
  assert_no_match(/1,?000\.00/, response.body)
  assert_nil FiscalYearBudget.for_organization(@users[:other_admin].organization_key, 2570)&.line("central")&.planned
end
```

- [ ] **Step 2: รันให้ล้ม** — `docker compose run --rm web bin/rails test test/controllers/project_finance_budgets_test.rb` → FAIL (no route)

- [ ] **Step 3: Implement routes + controllers + edit view**
  - optimistic lock: hidden `version` = `budget.updated_at.to_f.to_s`; `update` เทียบกับค่าปัจจุบัน ไม่ตรง → redirect พร้อม `alert: "ข้อมูลถูกแก้โดยผู้อื่นระหว่างที่คุณกรอก กรุณาตรวจสอบแล้วบันทึกใหม่"`
  - ช่วงที่ workflow ข้าม → `alert: "ช่วง Q1 ล็อกหรือรออนุมัติ จึงไม่ได้บันทึก"` (ใช้ `QN`/`ข้อบัญญัติ` ตาม key)
  - หน้ากรอกตามผังใน spec 6.5: แถวหมวดแยกรายรับ/รายจ่าย; คอลัมน์ ตั้งต้น, ปรับระหว่างปี (±, อ่านอย่างเดียว), งบหลังปรับ, Q1–Q4, สะสม, % แผน (ใช้ `FiscalYearBudgetSummary`); input `type="text" inputmode="decimal"` ชื่อ `values[<period>][<category>]`; ช่องที่ `can_edit?` เป็น false ใส่ `readonly`; แถบสถานะช่วงด้านบนพร้อมปุ่มส่ง/อนุมัติ/ปลดล็อก (ฟอร์ม `reason`)/ตีกลับ และ checkbox `confirmed` "ยอดตรงกับรายงาน e-LAAS"; ส่วน "การโอนงบ / ข้อบัญญัติเพิ่มเติม" ใต้ตารางพร้อมฟอร์มเพิ่ม (kind, occurred_on, from, to, amount, reference, note) และปุ่มลบ
  - แท็บใน `projects/index.html.erb` และใน edit view

- [ ] **Step 4: รันให้ผ่าน** → PASS และรัน test ทั้งหมดของ projects ที่มีอยู่ไม่พัง: `docker compose run --rm web bin/rails test`

- [ ] **Step 5: Commit** `git commit -m "Add finance entry page with approval and budget amendments"`

---

### Task 5: หน้าภาพรวม (การ์ด ตาราง เทียบปี) — ยังไม่รวม Sankey

**Files:**
- Create: `app/controllers/project_finance/overviews_controller.rb`, `app/views/project_finance/overviews/show.html.erb`, `app/views/project_finance/overviews/_spend_table.html.erb`
- Test: `test/controllers/project_finance_overview_test.rb`

**Interfaces:**
- Consumes: Task 1 (`for_organization`, `years_for`), Task 2 (summary API), Task 4 (base controller, `_tabs`)
- Produces: `GET /projects/finance?fiscal_year=2570&compare=2569&mode=planned|actual` (default mode `planned`); instance vars `@budget`, `@summary`, `@years`, `@mode` สำหรับ Task 7

- [ ] **Step 1: เขียน test ที่ล้ม**

```ruby
test "overview shows cards, spend table and as-of note" do
  seed_year(2570, planned: { "central" => 1000 }, q1: { "central" => 250, "tax" => 400 })
  sign_in @users[:staff]
  get project_finance_overview_path(fiscal_year: 2570)
  assert_response :success
  assert_select ".finance-card", minimum: 4
  assert_select "td", text: "งบกลาง"
  assert_match "ข้อมูลจ่ายจริงถึง Q1", response.body
  assert_match "ยังไม่อนุมัติ", response.body
end

test "compare adds compare columns; missing or same compare year is ignored" do
  seed_year(2570, q1: { "central" => 250 }); seed_year(2569, q4: { "central" => 200 })
  sign_in @users[:staff]
  get project_finance_overview_path(fiscal_year: 2570, compare: 2569)
  assert_select "th", text: /2569/
  get project_finance_overview_path(fiscal_year: 2570, compare: 2560)
  assert_response :success
  assert_select "th", text: /2560/, count: 0
  get project_finance_overview_path(fiscal_year: 2570, compare: 2570)
  assert_select "th.compare-col", count: 0
end

test "empty year shows start button" do
  sign_in @users[:staff]
  get project_finance_overview_path(fiscal_year: 2571)
  assert_select "a[href=?]", project_finance_edit_budget_path(2571), text: /เริ่มกรอกปีงบ 2571/
end

test "investment row links to projects tab filtered by year" do
  seed_year(2570, planned: { "investment" => 10 })
  sign_in @users[:staff]
  get project_finance_overview_path(fiscal_year: 2570)
  assert_select "a[href=?]", projects_path(fiscal_year: 2570)
end

test "system admin without switching sees the switch hint only" do
  sign_in @users[:system_admin]
  get project_finance_overview_path
  assert_select "a[href=?]", admin_organizations_path
  assert_select ".finance-card", count: 0
end

test "another organization's figures are never shown" do
  seed_year(2570, planned: { "central" => 123_456 })
  sign_in @users[:other_admin]
  get project_finance_overview_path(fiscal_year: 2570)
  assert_no_match "123,456", response.body
end
```

- [ ] **Step 2: รันให้ล้ม** → FAIL

- [ ] **Step 3: Implement**
  - ปุ่มปี = `years_for(org) | [current_fiscal_year]` desc; select "เทียบกับปี…" จากปีที่มีข้อมูลยกเว้นปีที่เลือก; สลับ "ตามข้อบัญญัติ / จ่ายจริง"
  - การ์ด (`.finance-card`): รายรับ, รายจ่าย, คงเหลือ (ติดลบ = class แดง), % เบิกจ่าย, และ % เปลี่ยนแปลงเมื่อ `compare?`; มุมมองตามข้อบัญญัติใช้ revised พร้อมหมายเหตุ "ตั้งต้น X · ปรับ ±Y" เมื่อมี amendments
  - ตาราง: หมวด | ตั้งต้น | หลังปรับ | จ่ายจริง | % (หลอด) | ป้ายเตือน "เบิกจ่ายช้า" (+ คอลัมน์ `th.compare-col` ปีเทียบและส่วนต่าง); แถว `investment` มีลิงก์ `projects_path(fiscal_year:)`
  - ป้าย "ยังไม่ได้กรอก Qn" จาก `missing_quarters`, "ยังไม่อนุมัติ" จาก `unapproved_periods`
  - ไม่มี budget → empty state + ลิงก์เริ่มกรอก (สำหรับผู้ที่แก้ได้)

- [ ] **Step 4: รันให้ผ่าน** → PASS

- [ ] **Step 5: Commit** `git commit -m "Add yearly finance overview with year comparison"`

---

### Task 6: ไฟล์แนบรายงาน e-LAAS

**Files:**
- Create: `app/services/fiscal_year_budget_attachment_service.rb`, `app/controllers/project_finance/attachments_controller.rb`
- Modify: `test/support/object_store_stub.rb` (เพิ่ม service ใน `SERVICES`), `app/views/project_finance/budgets/edit.html.erb` (ช่องแนบ/รายการไฟล์ต่อช่วง), `app/views/project_finance/overviews/show.html.erb` (ป้าย "ไม่มีเอกสารอ้างอิง")
- Test: `test/services/fiscal_year_budget_attachment_service_test.rb`, เพิ่มใน `test/controllers/project_finance_budgets_test.rb`

**Interfaces:**
- Consumes: Task 3 (`workflow.can_edit?`, ChangeEntry actions `attach|detach`), Task 4 routes
- Produces:
  - `FiscalYearBudgetAttachmentService::ALLOWED_TYPES` = PDF, xlsx, xls, csv, png, jpeg; `MAX_FILE_SIZE = 20.megabytes`; `InvalidUpload < StandardError`
  - `.attach!(budget:, period_key:, upload:, user:) -> Hash` key S3 = `finance/<budget.id>/<period>/<uuid>-<filename>` ใน bucket/client แบบเดียวกับ `ProjectPhotoUploadService` (`client`, `bucket` ENV เดียวกัน)
  - `.download(attachment) -> Aws::S3::Types::GetObjectOutput` (raise `ObjectNotFound`), `.remove!(budget:, attachment_id:)`

- [ ] **Step 1: เขียน test ที่ล้ม**

```ruby
test "attaches a PDF to a draft period and records it" do
  stub_object_store
  att = FiscalYearBudgetAttachmentService.attach!(budget: @budget, period_key: "q1", upload: pdf_upload, user: @users[:staff])
  assert_equal "report.pdf", @budget.reload.period("q1").attachments.first["filename"]
  assert @stored_objects.key?(att["key"])
  assert_equal "attach", @budget.change_entries.last.action
ensure
  restore_object_store
end

test "rejects disallowed types and oversized files" do
  assert_raises(FiscalYearBudgetAttachmentService::InvalidUpload) { attach(upload: exe_upload) }
end
```
  และใน controller test: แนบไฟล์ไม่ได้กับช่วงที่ locked (alert), ผู้ใช้องค์กรอื่นดาวน์โหลด `project_finance_attachment_path` ไม่ได้ (404)

- [ ] **Step 2: รันให้ล้ม** → FAIL
- [ ] **Step 3: Implement** service + controller (`create` ใช้ `workflow.can_edit?` ก่อน; `show` ส่ง `send_data` disposition `attachment`; `destroy` เฉพาะช่วงที่แก้ได้)
- [ ] **Step 4: รันให้ผ่าน** → PASS
- [ ] **Step 5: Commit** `git commit -m "Add optional e-LAAS report attachments to finance periods"`

---

### Task 7: Sankey SVG

**Files:**
- Create: `app/services/fiscal_year_budget_sankey.rb`, `app/views/project_finance/overviews/_sankey.html.erb`
- Modify: `app/views/project_finance/overviews/show.html.erb` (render partial เหนือตาราง), stylesheet ของหน้าโครงการ (สีโหนดผ่าน CSS variables สว่าง/มืด)
- Test: `test/services/fiscal_year_budget_sankey_test.rb`

**Interfaces:**
- Consumes: Task 2 summary (`rows`, `totals`, `balance`)
- Produces:
  - `FiscalYearBudgetSankey.new(summary, mode: :planned|:actual, width: 760, height: 380)`
  - `Node = Struct(:key, :label, :amount, :column, :x, :y, :height)`; `Link = Struct(:from, :to, :amount, :path)` (`path` = SVG `d` string)
  - `#nodes`, `#links`, `#empty?` (รวมเป็น 0)
  - คอลัมน์ 0: `own` (รายได้จัดเก็บเอง), `shared_tax`, `general_grant`; คอลัมน์ 1: `total`; คอลัมน์ 2: 6 หมวดรายจ่าย + `balance` (เฉพาะเมื่อ balance > 0)
  - ข้ามโหนดที่ amount = 0

- [ ] **Step 1: เขียน test ที่ล้ม**

```ruby
test "flows conserve amounts and heights are proportional" do
  s = sankey(revenue: { "tax" => 30, "fees" => 10, "shared_tax" => 40, "general_grant" => 20 },
             expense: { "central" => 50, "investment" => 30 })
  assert_equal %w[own shared_tax general_grant], s.nodes.select { _1.column == 0 }.map(&:key)
  assert_equal 100, s.nodes.find { _1.key == "total" }.amount
  assert_equal 20, s.nodes.find { _1.key == "balance" }.amount
  assert_equal 100, s.links.select { _1.to == "total" }.sum(&:amount)
  own, shared = s.nodes.values_at(0, 1)
  assert_in_delta own.height / shared.height, 1.0, 0.01   # 40 vs 40
end

test "deficit hides balance node and total equals expense" do
  s = sankey(revenue: { "tax" => 50 }, expense: { "central" => 80 })
  assert_nil s.nodes.find { _1.key == "balance" }
  assert_equal 80, s.nodes.find { _1.key == "total" }.amount
end

test "empty figures report empty" do
  assert sankey(revenue: {}, expense: {}).empty?
end
```

- [ ] **Step 2: รันให้ล้ม** → FAIL
- [ ] **Step 3: Implement** — scale = `(height − gaps) / max(revenue_total, expense_total)`; gap 8px ระหว่างโหนดในคอลัมน์; link เป็นริบบิ้น cubic bezier ระหว่างขอบโหนด สะสม offset ทั้งฝั่งต้นทางและปลายทาง; partial วาด `<svg viewBox>` พร้อม `<title>` ต่อ link ให้ hover เห็นจำนวนเงิน, ป้ายชื่อแนวนอนเหนือโหนดกลาง ("รวม X ล้านบาท") และ padding ล่างพอไม่ให้ป้าย "คงเหลือ" ถูกตัด (ปัญหาที่เจอใน mockup)
- [ ] **Step 4: รันให้ผ่าน** และเปิดหน้าใน browser ที่ `http://localhost:3000/projects/finance` ทั้งโหมดสว่างและมืด แคปหน้าจอแนบ PR
- [ ] **Step 5: Commit** `git commit -m "Render finance Sankey as server-side SVG"`

---

### Task 8: ตรวจรวมทั้ง branch

- [ ] รัน `docker compose run --rm web bin/rails test` → ผ่านทั้งหมด
- [ ] ลองด้วยมือ: staff กรอกข้อบัญญัติ → admin อนุมัติเอง → เพิ่มโอนงบ → กรอก Q1 ส่ง → admin อนุมัติ → ดูภาพรวมเทียบปี; system_admin สลับบัญชีแล้วเห็นข้อมูล อบต. นั้น
- [ ] เตรียม PR ตาม AGENTS.md: ภาพหน้าจอภาพรวม/หน้ากรอก, ไม่มี migration (Mongoid index: `docker compose run --rm web bin/rails db:mongoid:create_indexes`)
