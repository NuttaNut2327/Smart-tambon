class FiscalYearBudget
  class ChangeEntry
    include Mongoid::Document

    embedded_in :fiscal_year_budget

    field :at, type: Time, default: -> { Time.current }
    field :user_id, type: Integer
    field :username, type: String
    field :action, type: String
    field :period, type: String
    field :category, type: String
    field :field, type: String
    field :from, type: BigDecimal
    field :to, type: BigDecimal
    field :note, type: String
  end
end
