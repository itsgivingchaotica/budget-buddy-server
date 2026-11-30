module Demo
  # QA1 (simulator tests and walkthrough reports): the demo tasks that delete or
  # replace data (demo:reset, demo:seed, demo:home_state, demo:onboarding_state,
  # demo:sample_plan) run only in development and only on a demo account:
  #
  #   - a built-in synthetic account: the demo user (demo.user@example.com),
  #     EV1's eval user (eval.user@example.com) or EV2's (eval.coach@example.com), or
  #   - a test login whose address carries the "+bbtest" tag (plus addressing),
  #     like the simulator test user.
  #
  # So a real account (the owner's own login, anyone else's) is never reset, even
  # when named. The tag is checked, never a full address: the test user's email
  # lives only in bb-client/.env.local (E2E_USER_EMAIL), not in this repo.
  module Account
    TEST_TAG = "+bbtest".freeze
    BUILT_IN = [Reset::DEMO_EMAIL, "eval.user@example.com", "eval.coach@example.com"].freeze # + Evals::Categorization::EMAIL, Evals::Coach::EMAIL

    class Refused < StandardError; end

    module_function

    def demo?(email)
      address = email.to_s.strip.downcase
      return true if BUILT_IN.include?(address)

      local, domain = address.split("@", 2)
      domain.present? && !domain.include?("@") && local.to_s.include?(TEST_TAG)
    end

    # Raises `error` (the task's own Refused class) unless this is development
    # and a demo account.
    def check!(task, email:, env:, error: Refused)
      raise error, "demo:#{task} runs only in development (this is #{env})" unless env.to_s == "development"
      raise error, "demo:#{task} runs only on a demo account (the demo user, or a test login tagged #{TEST_TAG})" unless demo?(email)
    end

    # demo:seed's target: the demo user (created if needed), or a signed-in demo
    # account named by email.
    def seed_user!(email:, env:)
      named = email.to_s.strip.presence
      check!("seed", email: named || Reset::DEMO_EMAIL, env:)
      return User.find_or_create_by!(email: Reset::DEMO_EMAIL) { |u| u.assign_attributes(first_name: "Demo", last_name: "User") } unless named

      User.find_by_email_ci(named) || raise(Refused, "no user with that email; sign in once in the app first")
    end
  end
end
