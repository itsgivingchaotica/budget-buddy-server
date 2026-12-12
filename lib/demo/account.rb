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

    # DS1 (demo and cost safety, D-047): the shared demo account, the only one
    # the demo tasks may touch outside development. It must be the user named
    # by DEMO_USER_ID AND be flagged `demo`, and no other user may carry the
    # flag. Anything else is refused, so a wrong ID can't wipe a real account.
    def designated!(demo_user_id:, error: Refused)
      id = demo_user_id.to_s.strip
      raise error, "DEMO_USER_ID isn't set" if id.empty?
      raise error, "DEMO_USER_ID must be a user id (digits only)" unless id.match?(/\A[1-9]\d{0,18}\z/)

      user = User.find_by(id:) or raise error, "DEMO_USER_ID names no user"
      raise error, "user ##{id} isn't flagged as the demo account; refusing" unless user.demo?
      raise error, "another user is also flagged as demo; refusing" if User.where(demo: true).where.not(id:).exists?

      user
    end

    # Which account demo:reset and demo:seed act on:
    #   - USER_EMAIL: a development-only demo account (refused anywhere else);
    #   - DEMO_USER_ID: the designated demo account (development or production);
    #   - neither: the built-in demo user, development only.
    # Returns [:designated, user] or [:email, email].
    def target!(task, env:, email:, demo_user_id:, error: Refused)
      if email.to_s.strip.present?
        check!(task, email:, env:, error:)
        return [:email, email.strip]
      end
      return [:designated, designated!(demo_user_id:, error:)] if demo_user_id.to_s.strip.present?

      check!(task, email: Reset::DEMO_EMAIL, env:, error:)
      [:email, Reset::DEMO_EMAIL]
    end

    # demo:provision (owner-run, production): creates the demo account's row for
    # a Kinde user who has never signed in, flagged `demo`. An existing row is
    # never flagged (it could be a real person's), except to confirm the demo
    # account itself.
    def provision!(kinde_id:)
      sub = kinde_id.to_s.strip
      raise Refused, "that isn't a Kinde user ID (kp_ followed by 32 letters and digits)" unless sub.match?(/\Akp_[0-9a-f]{32}\z/)

      user = User.find_by(kinde_id: sub)
      raise Refused, "that Kinde user already has an account that isn't the demo account; refusing" if user && !user.demo?
      raise Refused, "another user is already the demo account; refusing" if User.where(demo: true).where.not(kinde_id: sub).exists?

      user ||= User.create!(kinde_id: sub, first_name: "Demo", last_name: "Reviewer", demo: true)
      FinancialProfile.find_or_create_by!(user:)
      user
    end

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
