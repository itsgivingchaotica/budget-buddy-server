# PL2 (plan approval), SPEC_ONBOARDING_PLAN §7 as amended by D-032 (plan
# drafting and approval details): turns a draft into live plan rows, all in
# one database transaction (a failure anywhere saves nothing).
#
#   budgets  one per draft category, effective the 1st of this month (UserClock);
#            this month's budget is replaced only for those categories
#   bills    one monthly obligation per included bill, first due on its next day
#            (this month if still to come, else next month; day 29–31 → month end)
#   goals    one per included goal, from the interview's answer shape
#   kept     a bill or goal with the same name as an existing active one is
#            skipped and listed, so the app can say "You already had Rent; kept yours"
#
# Every created row links back to the proposal (plan_proposal_id). The
# proposal becomes approved (approved_at), and onboarding is marked complete.
module PlanApproval
  class AlreadyApproved < StandardError
    attr_reader :approved_at

    def initialize(approved_at)
      @approved_at = approved_at
      super("already approved")
    end
  end

  class NotADraft < StandardError; end
  class Stale < StandardError; end

  module_function

  def call(proposal, now: Time.current)
    raise AlreadyApproved, proposal.approved_at if proposal.status == "approved"
    raise NotADraft unless proposal.status == "draft"
    raise Stale if proposal.stale?(now:)

    user = proposal.user
    today = UserClock.today(user, now:)
    payload = proposal.payload
    created = { budgets: 0, bills: 0, goals: 0 }
    kept = []
    PlanProposal.transaction do
      proposal.lock!
      raise AlreadyApproved, proposal.approved_at if proposal.status == "approved"

      month = today.beginning_of_month
      categories = Category.where(slug: payload["categories"].map { |c| c["category"] }).index_by(&:slug)
      payload["categories"].each do |c|
        budget = user.category_budgets.find_or_initialize_by(category: categories.fetch(c["category"]), effective_from: month)
        budget.update!(amount: BigDecimal(c["amount"]), period: "month", source: "coach", plan_proposal_id: proposal.id)
        created[:budgets] += 1
      end

      bill_names = user.obligations.active.pluck(:name).map(&:downcase)
      payload["bills"].select { |b| b["included"] }.each do |b|
        next kept << { type: "bill", name: b["name"] } if bill_names.include?(b["name"].to_s.downcase)

        user.obligations.create!(name: b["name"], amount: BigDecimal(b["amount"]), category: Category.find_by!(slug: b["category"]),
                                 recurrence: "monthly", interval: 1, day_of_month: b["day"], first_due_on: next_due(b["day"], today),
                                 source: b["from_spending"] ? "coach" : "interview", plan_proposal_id: proposal.id)
        bill_names << b["name"].to_s.downcase
        created[:bills] += 1
      end

      goal_names = user.goals.where(status: "active").pluck(:name).map(&:downcase)
      payload["goals"].select { |g| g["included"] }.each do |g|
        attrs = Onboarding::Interview.goal_attributes(g["kind"], g)
        next kept << { type: "goal", name: attrs[:name] } if goal_names.include?(attrs[:name].to_s.downcase)

        user.goals.create!(attrs.merge(source: "interview", plan_proposal_id: proposal.id))
        goal_names << attrs[:name].to_s.downcase
        created[:goals] += 1
      end

      proposal.update!(status: "approved", approved_at: now)
      Onboarding::Interview.profile(user).update!(onboarding_completed_at: now)
    end
    { proposal:, created:, kept: }
  end

  # The bill's next due date on `day`: this month if still to come, else next
  # month; a day past the month's end falls on its last day.
  def next_due(day, today)
    this_month = on_day(today.beginning_of_month, day)
    this_month >= today ? this_month : on_day(today.beginning_of_month >> 1, day)
  end

  def on_day(month, day) = month.change(day: [day.to_i, month.end_of_month.day].min)
end
