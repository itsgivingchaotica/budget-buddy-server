module Demo
  # Q1 support (#28), D-027 change 3: the figures audit. For one user, works out
  # the same figures the way Home (W1), Plan (AN2, G2, bills) and the coach's
  # tools do, and lists every difference. The screens' endpoints only turn these
  # services into JSON, so the audit compares the services they call, with
  # money rounded to cents as the API sends it.
  #
  #   bin/rails demo:figures_audit [USER_EMAIL=…]   (development; demo accounts only)
  module FiguresAudit
    # One figure: where it was read and what each place says.
    Check = Data.define(:name, :values) do
      def ok? = values.values.uniq.size <= 1
    end

    module_function

    def call(user, now: Time.current)
      today = UserClock.today(user, now:)
      tools = ::Coach::Tools.new(user, now:)
      outlook = WeeklyOutlook.call(user, now:)
      lts = outlook[:left_to_spend]
      month = today.beginning_of_month
      plan = SpendingAnalytics.budget_vs_actual(user, month:)
      coach_week = tools.run("get_week_outlook", {})
      coach_budgets = tools.run("get_budget_vs_actual", { "month" => month.strftime("%Y-%m") })
      coach_month = tools.run("get_spending_summary", { "start_date" => month.iso8601, "end_date" => today.iso8601 })

      checks = []
      checks << Check.new("Left to spend this week", { "Home (W1)" => cents(lts[:left]), "Coach: week outlook" => coach_week.dig("left_to_spend", "left") })

      # Home counts the week up to the earliest account's data (SPEC_LEFT_TO_SPEND §3.2).
      window_end = outlook[:data_through] && [today, outlook[:data_through]].min
      if window_end && window_end >= outlook[:week][:start]
        coach_week_spent = tools.run("get_spending_summary", { "start_date" => outlook[:week][:start].iso8601, "end_date" => window_end.iso8601 })
        checks << Check.new("Everyday spending this week (#{outlook[:week][:start].iso8601} to #{window_end.iso8601})",
                            { "Home (W1)" => cents(lts[:spent]), "Coach: spending summary" => coach_week_spent["everyday_spent"] })
      end

      checks << Check.new("Everyday spending this month",
                          { "Plan: budgets (AN2)" => cents(plan.dig(:totals, :everyday_spent)),
                            "Coach: spending summary" => coach_month["everyday_spent"],
                            "Coach: budget vs actual" => coach_budgets.dig("totals", "everyday_spent") })
      checks << Check.new("Total budget this month", { "Plan: budgets (AN2)" => cents(plan.dig(:totals, :budget)), "Coach: budget vs actual" => coach_budgets.dig("totals", "budget") })

      plan[:categories].each do |line|
        coach = tools.run("get_spending_summary", { "start_date" => month.iso8601, "end_date" => today.iso8601, "category_slug" => line[:category] })
        checks << Check.new("Spent on #{line[:name]} this month", { "Plan: budgets (AN2)" => cents(line[:spent]), "Coach: spending summary" => coach["total_spent"] })
      end

      coach_goals = tools.run("get_goal_status", {})["goals"].to_h { |g| [g["goal_id"], g] }
      user.goals.where(status: "active").order(:id).each do |goal|
        # What Plan → Goals shows: GoalsController#goal_json, with its default what-if.
        progress = GoalCalculator.for(goal, what_if_extra: GoalCalculator::DEFAULT_WHAT_IF, now:).call
        coach = coach_goals[goal.id] || {}
        if goal.debt?
          checks << Check.new("#{goal.name}: balance", { "Plan: goals (G2)" => cents(progress[:balance]), "Coach: goal status" => coach["balance"] })
          checks << Check.new("#{goal.name}: payoff month", { "Plan: goals (G2)" => progress.dig(:payoff, :payoff_month), "Coach: goal status" => coach.dig("payoff", "payoff_month") })
        else
          checks << Check.new("#{goal.name}: saved", { "Plan: goals (G2)" => cents(progress[:saved]), "Coach: goal status" => coach["saved"] })
          checks << Check.new("#{goal.name}: needed per week", { "Plan: goals (G2)" => cents(progress[:needed_per_week]), "Coach: goal status" => coach["needed_per_week"] })
        end
      end

      # Bills: Home's "next 7 days" against Plan → Bills, through the same path as
      # GET /obligations (ObligationsController#index): each bill's current
      # occurrence (Bills.current) and the "due in the next 7 days" count.
      window_end = today + (Bills::WINDOW_DAYS - 1)
      obligations = user.obligations.active.includes(:category, :payments).order(:name, :id).to_a
      plan_lines = obligations.filter_map do |ob|
        current = Bills.current(ob, today:)
        next unless current && (today..window_end).cover?(current[:due_on])

        "#{ob.name} #{cents(ob.amount)} #{current[:due_on].iso8601}#{' paid' if current[:status] == 'paid'}"
      end
      home_first = outlook[:bills_due][:items].uniq { |b| b[:obligation_id] } # Plan shows one occurrence per bill
      home_lines = home_first.map { |b| "#{b[:name]} #{cents(b[:amount])} #{b[:due_on].iso8601}#{' paid' if b[:paid]}" }
      checks << Check.new("Bills in the next 7 days", { "Home (W1)" => home_lines.sort.join("; "), "Plan: bills" => plan_lines.sort.join("; ") })
      plan_due_count = Bills.occurrences(obligations, from: today, to: window_end).count { |o| !o.paid? } # index's summary.due_in_next_7_days
      checks << Check.new("Bills still to pay in the next 7 days", { "Home (W1)" => outlook[:bills_due][:items].count { |b| !b[:paid] }.to_s,
                                                                      "Plan: bills" => plan_due_count.to_s })

      checks
    end

    def cents(value) = value.nil? ? nil : format("%.2f", BigDecimal(value.to_s).round(2))

    # The terminal report: every figure, then the differences.
    def report(checks)
      lines = checks.map { |c| "#{c.ok? ? 'ok  ' : 'DIFF'} #{c.name}: #{c.values.map { |k, v| "#{k} #{v.nil? ? '-' : v}" }.join(' | ')}" }
      bad = checks.reject(&:ok?)
      lines << (bad.empty? ? "All #{checks.size} figures agree." : "#{bad.size} of #{checks.size} figures differ.")
      lines.join("\n")
    end
  end
end
