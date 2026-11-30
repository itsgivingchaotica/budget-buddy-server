require "test_helper"

# QA1 (simulator tests and walkthrough reports): demo:reset and demo:seed (and
# the demo state tasks) run only in development and only on a demo account.
class Demo::AccountTest < ActiveSupport::TestCase
  test "a demo account is the demo user or a login tagged +bbtest; anything else is real" do
    assert_includes Demo::Account::BUILT_IN, Evals::Categorization::EMAIL, "EV1 resets its eval user"
    assert_includes Demo::Account::BUILT_IN, Evals::Coach::EMAIL, "EV2 resets its eval user"
    ["demo.user@example.com", " Demo.User@Example.com ", "eval.user@example.com", "sam+bbtest@example.com", "Sam+BBTest@Example.org"].each do |email|
      assert Demo::Account.demo?(email), email
    end
    ["one@example.com", "sam@example.com", "sam@bbtest.example.com", "sam@team+bbtest.example.com", "+bbtest", "sam+bbtest", "a@b+bbtest@example.com", "", nil].each do |email|
      assert_not Demo::Account.demo?(email), email.inspect
    end
  end

  test "demo:seed refuses outside development, for the demo user too" do
    %w[test production staging].each do |env|
      assert_no_difference -> { User.count } do
        error = assert_raises(Demo::Account::Refused) { Demo::Account.seed_user!(email: nil, env:) }
        assert_includes error.message, "only in development (this is #{env})"
      end
    end
  end

  test "demo:seed refuses an account that isn't a demo account, even when it exists" do
    error = assert_raises(Demo::Account::Refused) { Demo::Account.seed_user!(email: users(:one).email, env: "development") }
    assert_includes error.message, "only on a demo account"
  end

  test "demo:seed targets the demo user (created once) or a signed-in test login" do
    demo = assert_difference(-> { User.count }, 1) { Demo::Account.seed_user!(email: nil, env: "development") }
    assert_equal ["demo.user@example.com", "Demo"], [demo.email, demo.first_name]
    assert_no_difference(-> { User.count }) { assert_equal demo, Demo::Account.seed_user!(email: "", env: "development") }

    tester = users(:one)
    tester.update_columns(email: "one+bbtest@example.com")
    assert_equal tester, Demo::Account.seed_user!(email: "ONE+bbtest@example.com", env: "development")
    assert_raises(Demo::Account::Refused) { Demo::Account.seed_user!(email: "nobody+bbtest@example.com", env: "development") }
  end
end
