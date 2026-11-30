class FiscalYearBudget
  class Period
    include Mongoid::Document

    STATUSES = %w[draft submitted locked].freeze

    embedded_in :fiscal_year_budget

    field :key, type: String
    field :status, type: String, default: "draft"
    field :submitted_by_id, type: Integer
    field :submitted_at, type: Time
    field :approved_by_id, type: Integer
    field :approved_at, type: Time
    field :last_edited_by_id, type: Integer
    field :unlock_reason, type: String
    # Each: id, filename, content_type, size, key, uploaded_by, uploaded_at
    field :attachments, type: Array, default: []

    validates :key, inclusion: { in: FiscalYearBudget::PERIODS }
    validates :status, inclusion: { in: STATUSES }
  end
end
