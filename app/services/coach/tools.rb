module Coach
  # AS1 (coach Q&A), SPEC_COACH_QA §3 with D-036 (coach Q&A details): the
  # coach's four read-only tools. Each runs as the signed-in user (never a
  # user_id from the model), checks its inputs and returns `{ error:, message: }`
  # for the model to correct instead of raising, and returns the service's own
  # output (AN1, W1, G2), trimmed, with money as two-decimal strings and
  # `data_through`. The coach adds no maths: `change`, `remaining` and every
  # other figure come from these results.
  class Tools
    DATE = /\A\d{4}-\d{2}-\d{2}\z/
    MONTH = /\A\d{4}-\d{2}\z/
    MERCHANT = 2..40

    DEFINITIONS = [
      { name: "get_spending_summary",
        description: "Money spent and received between two dates (inclusive), by category, with the period before and the change. " \
                     "change compares only the days with data (change.from to change.to, spent) with the same days before (previous): a range from the 1st with the same days of the month before, " \
                     "a whole month with the month before, other ranges with the same length just before; change is null when the range has no data yet. " \
                     "total_spent is all spending, bills included; everyday_spent is everyday spending without bills (null for one category or merchant). " \
                     "Optionally for one category (slug) or one merchant (part of its name).",
        input_schema: { type: "object", additionalProperties: false, required: %w[start_date end_date],
                        properties: { start_date: { type: "string", description: "YYYY-MM-DD" }, end_date: { type: "string", description: "YYYY-MM-DD, at most 24 months after start_date" },
                                      category_slug: { type: "string" }, merchant_contains: { type: "string", description: "2-40 characters of the merchant's name" } } } },
      { name: "get_budget_vs_actual",
        description: "A month's everyday budgets against spending so far: per budgeted category budget, spent, remaining and status (under, near, over); " \
                     "categories with spending but no budget; totals, including everyday_spent; plan_exists is false when there are no budgets.",
        input_schema: { type: "object", additionalProperties: false, required: %w[month], properties: { month: { type: "string", description: "YYYY-MM" } } } },
      { name: "get_week_outlook",
        description: "This week's Left to spend (as on Home): allowance, spent and left in total and per category, bills due in the next 7 days, and this week's goal set-asides.",
        input_schema: { type: "object", additionalProperties: false, properties: {} } },
      { name: "get_goal_status",
        description: "Progress for the user's active goals, or one goal by id: target, saved or balance, remaining, the weekly amount needed, on track, the next milestone; " \
                     "debt goals add this month's interest, the payoff month and total interest at the current payment.",
        input_schema: { type: "object", additionalProperties: false, properties: { goal_id: { type: "integer" } } } }
    ].freeze
    NAMES = DEFINITIONS.map { |d| d[:name] }.freeze

    def initialize(user, now: Time.current)
      @user = user
      @now = now
    end

    # The tool's JSON-ready result (string keys), or an error hash.
    def run(name, input)
      input = input.is_a?(Hash) ? input.transform_keys(&:to_s) : {}
      case name
      when "get_spending_summary" then spending_summary(input)
      when "get_budget_vs_actual" then budget_vs_actual(input)
      when "get_week_outlook" then week_outlook
      when "get_goal_status" then goal_status(input)
      else error("unknown_tool", "There is no tool called #{name}.")
      end
    end

    def spending_summary(input)
      from = date(input["start_date"]) or return error("invalid_date", "start_date must be YYYY-MM-DD.")
      to = date(input["end_date"]) or return error("invalid_date", "end_date must be YYYY-MM-DD.")
      return error("invalid_range", "end_date is before start_date.") if to < from
      return error("invalid_range", "The range can be at most 24 months.") if (to - from).to_i >= SpendingAnalytics::MAX_SUMMARY_DAYS

      category = nil
      if input["category_slug"].present?
        category = Category.where(active: true, kind: %w[spending income]).find_by(slug: input["category_slug"].to_s)
        return error("unknown_category", "Use one of the category slugs in the system prompt.") unless category
      end
      merchant = input["merchant_contains"].to_s.strip.presence
      return error("invalid_merchant", "merchant_contains must be 2 to 40 characters.") if merchant && !MERCHANT.cover?(merchant.length)

      s = SpendingAnalytics.summary(@user, from:, to:, category:, merchant_contains: merchant)
      jsonable(s.slice(:from, :to, :total_spent, :everyday_spent, :total_income, :categories, :uncategorized, :transaction_count,
                       :previous, :change, :data_from, :data_through, :coverage_note).merge(category: category&.slug, merchant_contains: merchant))
    end

    def budget_vs_actual(input)
      month = input["month"].to_s
      return error("invalid_month", "month must be YYYY-MM.") unless month.match?(MONTH) && (d = date("#{month}-01"))

      jsonable(SpendingAnalytics.budget_vs_actual(@user, month: d))
    end

    def week_outlook
      jsonable(WeeklyOutlook.call(@user, now: @now).except(:assumptions))
    end

    def goal_status(input)
      goals = @user.goals.where(status: "active").includes(:contributions).order(:id)
      if input.key?("goal_id") && !input["goal_id"].nil?
        id = Integer(input["goal_id"].to_s, exception: false) or return error("invalid_goal_id", "goal_id must be a whole number.")
        goal = goals.find_by(id:) or return error("not_found", "No goal with that id.")
        goals = [goal]
      end
      list = goals.map do |g|
        r = GoalCalculator.for(g, now: @now).call
        base = { goal_id: g.id, name: g.name, type: g.goal_type, target_date: g.target_date }
        if g.debt?
          base.merge(monthly_payment: g.monthly_payment, apr: g.apr, **r.slice(:balance, :percent_paid, :interest_this_month, :payoff, :on_track),
                     next_milestone: next_milestone(r))
        else
          base.merge(**r.slice(:target, :saved, :remaining, :percent, :needed_per_week, :on_track, :past_target_date), next_milestone: next_milestone(r))
        end
      end
      jsonable(goals: list, data_through: SpendingAnalytics.coverage(@user)[:data_through])
    end

    # A short label of what a tool looked at, for the "based on" line (§5).
    def self.label(name, input, result, today:)
      through = result.is_a?(Hash) && result["data_through"] ? " · data through #{short(result['data_through'], today)}" : ""
      case name
      when "get_spending_summary"
        what = result["category"] ? "Spending on #{Category.find_by(slug: result['category'])&.name}" : (result["merchant_contains"] ? "Spending at “#{result['merchant_contains']}”" : "Spending")
        "#{what} · #{range(result['from'], result['to'], today)}#{through}"
      when "get_budget_vs_actual" then "Budgets · #{Date.parse("#{result['month']}-01").strftime('%B')}#{through}"
      when "get_week_outlook" then "This week · #{range(result.dig('week', 'start'), result.dig('week', 'end'), today)}#{through}"
      when "get_goal_status" then result["goals"]&.size == 1 ? "Goal · #{result['goals'].first['name']}" : "Goals"
      else name
      end
    end

    # "Nov 1–29" within one month (SPEC_COACH_QA §5's example), else "Oct 27–Nov 2".
    def self.range(from_iso, to_iso, today)
      from = Date.parse(from_iso.to_s)
      to = Date.parse(to_iso.to_s)
      return "#{short(from_iso, today)}–#{to.day}" if from.year == to.year && from.month == to.month

      "#{short(from_iso, today)}–#{short(to_iso, today)}"
    rescue Date::Error
      "#{short(from_iso, today)}–#{short(to_iso, today)}"
    end

    # The same formatter as the tool results' date labels (#61).
    def self.short(iso, today) = Dates.day(iso, today)

    private

    def next_milestone(r)
      Array(r[:milestones]).find { |m| !m[:reached] }&.slice(:percent, :amount, :projected_on)
    end

    def date(text)
      text.to_s.match?(DATE) ? Date.iso8601(text.to_s) : nil
    rescue Date::Error
      nil
    end

    def error(code, message) = { "error" => code, "message" => message }

    # Money as strings (PlanFigures.jsonable), then a Rails-made label next to every date (#61).
    def jsonable(value) = Dates.labelled(PlanFigures.jsonable(value), UserClock.today(@user, now: @now))
  end
end
