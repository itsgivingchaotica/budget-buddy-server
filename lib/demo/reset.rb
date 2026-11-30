module Demo
  # DEMO-G (demo data generator): deletes one user's imported data so
  # demo:seed (or a re-import in the app) can load it again, e.g. after a
  # categorization change.
  #
  # Guards (Demo::Account): runs only in development and only on a demo
  # account: the demo user by default, or a test login tagged "+bbtest"
  # named by email (USER_EMAIL=...). A real account is refused.
  # Deletes that user's transfer links (TR1), category corrections (C2b),
  # transactions, imports and merchant rules; keeps the user, accounts,
  # financial profile and AI usage rows (today's AI spend still counts
  # toward the cap).
  module Reset
    DEMO_EMAIL = "demo.user@example.com".freeze

    class Refused < StandardError; end

    module_function

    def call(env: Rails.env, email: DEMO_EMAIL)
      Account.check!("reset", email:, env:, error: Refused) # development, demo accounts only (QA1)

      user = User.find_by_email_ci(email)
      if user.nil?
        raise Refused, "no user with that email" unless email == DEMO_EMAIL

        return { transfer_links: 0, category_corrections: 0, transactions: 0, imports: 0, merchant_rules: 0 }
      end

      account_ids = user.accounts.select(:id)
      ActiveRecord::Base.transaction do
        {
          transfer_links: TransferLink.where(user:).delete_all,
          category_corrections: CategoryCorrection.where(user:).delete_all,
          transactions: Transaction.where(account_id: account_ids).delete_all,
          imports: Import.where(account_id: account_ids).delete_all,
          merchant_rules: user.merchant_rules.delete_all
        }
      end
    end
  end
end
