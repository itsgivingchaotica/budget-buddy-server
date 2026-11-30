module Evals
  # EV2 (coach Q&A eval): what each golden question's answer must contain,
  # computed from the services (AN1, W1, G2) for the eval user at the frozen
  # date. Never from the model (D-027).
  #
  #   figures: name => BigDecimal rounded to cents, as the tools send it (the
  #            answer must state it to the cent)
  #   names:   name => [[alternative, ...], ...] (each group must appear once)
  #   tokens:  name => value for {braces} in the golden args
  module CoachExpected
    module_function

    def call(user)
      today = UserClock.today(user)
      month = today.beginning_of_month
      last_month = month.prev_month
      august = Date.new(today.month >= 8 ? today.year : today.year - 1, 8, 1)
      september = Date.new(today.month >= 9 ? today.year : today.year - 1, 9, 1)
      dining = Category.find_by!(slug: "dining-out")
      groceries = Category.find_by!(slug: "groceries")

      summary = ->(from, to, **opts) { SpendingAnalytics.summary(user, from:, to:, **opts) }
      this_month = summary.(month, today)
      budgets = SpendingAnalytics.budget_vs_actual(user, month:)
      outlook = WeeklyOutlook.call(user)
      car = goal(user, "Car fund")
      card = goal(user, "Pay off the card")
      payoff = card && Date.parse("#{card.dig(:payoff, :payoff_month)}-01")

      figures = {
        "dining_month" => summary.(month, today, category: dining)[:total_spent],
        "groceries_month" => summary.(month, today, category: groceries)[:total_spent],
        "lantern_since_september" => summary.(september, today, merchant_contains: "lantern")[:total_spent],
        "month_total" => this_month[:total_spent],
        "month_everyday" => this_month[:everyday_spent],
        "groceries_left" => budgets[:categories].find { |c| c[:category] == "groceries" }&.dig(:remaining),
        "week_left" => outlook.dig(:left_to_spend, :left),
        "car_fund_saved" => car&.dig(:saved),
        "car_fund_weekly" => car&.dig(:needed_per_week),
        "card_interest" => card&.dig(:interest_this_month),
        "change_amount" => this_month.dig(:change, :amount),
        "august_total" => summary.(august, august.end_of_month)[:total_spent],
        "last_month_total" => summary.(last_month, last_month.end_of_month)[:total_spent]
      }
      # Rounded to cents, as the tools send them (PlanFigures.jsonable): W1 keeps
      # the weekly share unrounded internally (e.g. 232.6333…).
      figures = figures.transform_values { |v| v && BigDecimal(v.to_s).round(2) }
      names = {
        "over_categories" => budgets[:categories].select { |c| c[:status] == "over" }.map { |c| [c[:name]] },
        "bills_due" => outlook.dig(:bills_due, :items).map { |b| [b[:name]] },
        "card_payoff_month" => payoff ? [[payoff.strftime("%B %Y"), payoff.strftime("%b %Y")]] : []
      }
      tokens = {
        "today" => today.iso8601, "month_start" => month.iso8601, "month_end" => month.end_of_month.iso8601,
        "this_month" => month.strftime("%Y-%m"), "september_1" => september.iso8601,
        "august_1" => august.iso8601, "august_31" => august.end_of_month.iso8601,
        "last_month_start" => last_month.iso8601, "last_month_end" => last_month.end_of_month.iso8601
      }
      { figures:, names:, tokens:, today: }
    end

    def goal(user, name)
      g = user.goals.find_by(name:, status: "active") or return nil
      GoalCalculator.for(g).call
    end
  end
end
