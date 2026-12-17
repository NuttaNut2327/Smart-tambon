module ProjectFinance
  # Read-only yearly overview: cards, spend table and optional year comparison. Uses
  # FiscalYearBudget.for_organization so demo data can be displayed; entry pages never do.
  class OverviewsController < BaseController
    MODES = %w[planned actual].freeze

    helper_method :system_admin_hint?

    def show
      return if system_admin_hint?

      @mode = MODES.include?(params[:mode]) ? params[:mode] : "planned"
      @years = (FiscalYearBudget.years_for(organization_key) | [Project.current_fiscal_year, fiscal_year]).sort.reverse
      @can_start = can_start_year?
      @budget = FiscalYearBudget.for_organization(organization_key, fiscal_year)
      if @budget
        @compare_years = FiscalYearBudget.years_for(organization_key) - [fiscal_year]
        compare_budget = compare_year && FiscalYearBudget.for_organization(organization_key, compare_year)
        @summary = FiscalYearBudgetSummary.new(@budget, compare: compare_budget)
      else
        @compare_years = []
      end
    end

    private

    def system_admin_hint_page? = true

    def system_admin_hint? = current_user.system_admin?

    # An invalid or missing year means "this year" for the overview, instead of the base redirect.
    def fiscal_year
      @fiscal_year ||= begin
        year = params[:fiscal_year].presence&.to_i
        year&.between?(2500, 2700) ? year : Project.current_fiscal_year
      end
    end

    def compare_year
      year = params[:compare].presence&.to_i
      year if year && year != fiscal_year
    end

    def can_start_year?
      blank = FiscalYearBudget.build_for(organization_key: organization_key, fiscal_year: fiscal_year, user: current_user)
      FiscalYearBudgetWorkflow.new(blank, current_user).can_edit?("plan")
    end
  end
end
