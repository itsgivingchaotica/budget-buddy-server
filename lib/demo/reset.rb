module Demo
  # DEMO-G (demo data generator): deletes one user's imported data so
  # demo:seed (or a re-import in the app) can load it again, e.g. after a
  # categorization change.
  #
  # Guards (Demo::Account): runs only in development and only on a demo
  # account: the demo user by default, or a test login tagged "+bbtest"
  # named by email (USER_EMAIL=...). A real account is refused.
  # Q1 (owner, 2026-12-01, option A): a true first run. Deletes the user's
  # goals and contributions, bills and payments, category budgets, plan
  # proposals, transfer links (TR1), category corrections (C2b),
  # transactions, imports, merchant rules and accounts, and clears the
  # onboarding answers. Keeps the user row (the Kinde link), the profile's time
  # zone and week start, and AI usage rows (today's AI spend still counts
  # toward the cap).
  module Reset
    DEMO_EMAIL = "demo.user@example.com".freeze

    class Refused < StandardError; end

    COUNTS = %i[goal_contributions goals obligation_payments obligations category_budgets plan_proposals transfer_links
                category_corrections transactions imports merchant_rules accounts onboarding_answers].freeze

    module_function

    def call(env: Rails.env, email: DEMO_EMAIL)
      Account.check!("reset", email:, env:, error: Refused) # development, demo accounts only (QA1)

      user = User.find_by_email_ci(email)
      if user.nil?
        raise Refused, "no user with that email" unless email == DEMO_EMAIL

        return COUNTS.index_with(0)
      end

      wipe!(user)
    end

    # The deletion itself, for one user already checked by the caller
    # (Account.check! above, or Account.designated! for the demo account).
    def wipe!(user)
      account_ids = user.accounts.select(:id)
      ActiveRecord::Base.transaction do
        counts = {
          # Plan data first (it points at proposals and accounts).
          goal_contributions: GoalContribution.where(goal_id: user.goals.select(:id)).delete_all,
          goals: Goal.where(user:).delete_all,
          obligation_payments: ObligationPayment.where(obligation_id: user.obligations.select(:id)).delete_all,
          obligations: Obligation.where(user:).delete_all,
          category_budgets: CategoryBudget.where(user:).delete_all,
          plan_proposals: PlanProposal.where(user:).delete_all,
          # Imported data, then the accounts themselves.
          transfer_links: TransferLink.where(user:).delete_all,
          category_corrections: CategoryCorrection.where(user:).delete_all,
          transactions: Transaction.where(account_id: account_ids).delete_all,
          imports: Import.where(account_id: account_ids).delete_all,
          merchant_rules: user.merchant_rules.delete_all,
          accounts: ::Account.where(user:).delete_all
        }
        counts.merge(onboarding_answers: clear_onboarding!(user))
      end
    end

    # Back to a profile that hasn't been through onboarding; time zone and week
    # start stay (the user's own settings, not interview answers).
    def clear_onboarding!(user)
      profile = user.financial_profile or return 0
      profile.update!(answers: {}, answers_version: nil, pay_frequency: nil, next_pay_on: nil, typical_pay_amount: nil,
                      change_appetite: nil, onboarding_completed_at: nil, coach_notes: {})
      1
    end
  end
end
