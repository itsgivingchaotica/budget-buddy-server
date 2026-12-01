require "test_helper"

# DEMO-G: demo:reset only runs in development and only touches the demo user.
class Demo::ResetTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_seed
    @demo = User.create!(email: Demo::Reset::DEMO_EMAIL, first_name: "Demo", last_name: "User")
    Demo::Seeder.call(user: @demo)
    @demo.merchant_rules.create!(merchant_key: "ZQX", category: Category.active_list.first)
  end

  test "refuses to run outside development" do
    %w[test production staging].each do |env|
      assert_no_difference -> { Transaction.count } do
        assert_raises(Demo::Reset::Refused) { Demo::Reset.call(env:) }
      end
    end
    # The default is the current environment (test), so this refuses too.
    assert_raises(Demo::Reset::Refused) { Demo::Reset.call }
  end

  test "Q1 (owner option A): a true first run; everything the demo user had goes, except the user, time zone, week start and AI usage" do
    other = transactions(:one_coffee)
    groceries = Category.find_by!(slug: "groceries")
    rent = Category.find_by(slug: "rent") || Category.create!(name: "Rent", slug: "rent", kind: "spending", fixed_variable: "fixed", active: true, position: 50)
    proposal = @demo.plan_proposals.create!(status: "approved", source: "model", approved_at: Time.current, payload: {})
    @demo.category_budgets.create!(category: groceries, amount: "400", effective_from: Date.new(2026, 11, 1), plan_proposal: proposal)
    bill = @demo.obligations.create!(name: "Rent", amount: "1200", category: rent, first_due_on: Date.new(2026, 11, 1), recurrence: "monthly")
    bill.payments.create!(due_on: Date.new(2026, 11, 1), paid_on: Date.new(2026, 11, 1))
    goal = @demo.goals.create!(name: "Car fund", goal_type: "purchase", target_amount: "3000", target_date: Date.new(2027, 5, 1))
    goal.contributions.create!(kind: "set_aside", amount: "50", contributed_on: Date.new(2026, 11, 2))
    profile = @demo.financial_profile || @demo.create_financial_profile!
    profile.update!(answers: { "step" => "plan", "income" => "salary" }, answers_version: 1, pay_frequency: "biweekly", next_pay_on: Date.new(2026, 12, 4),
                    typical_pay_amount: "2400", change_appetite: "trim", onboarding_completed_at: Time.current, coach_notes: { "x" => 1 },
                    time_zone: "America/New_York", week_starts_on: 0)
    AiUsage.create!(user: @demo, day: Date.current, feature: "assistant", requests: 1, input_tokens: 10, output_tokens: 1)

    counts = Demo::Reset.call(env: "development")
    assert_operator counts[:transactions], :>, 1_000
    assert_equal [1, 1, 1, 1, 1, 1, 1], counts.values_at(:goal_contributions, :goals, :obligation_payments, :obligations, :category_budgets, :plan_proposals, :onboarding_answers)
    assert_operator counts[:accounts], :>=, 3
    @demo.reload
    [@demo.transactions, @demo.imports, @demo.merchant_rules, @demo.accounts, @demo.goals, @demo.obligations, @demo.category_budgets,
     @demo.plan_proposals, TransferLink.where(user: @demo), CategoryCorrection.where(user: @demo)].each { |scope| assert_equal 0, scope.count, scope.klass.name }
    assert_equal [{}, nil, nil, nil, nil, nil, nil, {}],
                 profile.reload.then { |p| [p.answers, p.answers_version, p.pay_frequency, p.next_pay_on, p.typical_pay_amount, p.change_appetite, p.onboarding_completed_at, p.coach_notes] }
    assert_equal ["America/New_York", 0], [profile.time_zone, profile.week_starts_on], "the user's own settings stay"
    assert User.exists?(@demo.id), "the user row (Kinde link) stays"
    assert_equal 1, AiUsage.where(user: @demo).count, "today's AI spend still counts toward the cap"
    assert Transaction.exists?(other.id), "other users' rows are untouched"
    assert users(:one).accounts.exists?, "other users' accounts are untouched"
  end

  test "the demo data loads again after a reset" do
    before = @demo.transactions.count
    Demo::Reset.call(env: "development")
    Demo::Seeder.call(user: @demo)
    assert_equal before, @demo.transactions.count
  end

  test "a real account is refused even when named; a test login tagged +bbtest is reset, its corrections and pairs too" do
    real = users(:two)
    assert_no_difference -> { Transaction.count } do
      error = assert_raises(Demo::Reset::Refused) { Demo::Reset.call(env: "development", email: real.email) }
      assert_includes error.message, "only on a demo account"
    end

    owner = users(:one)
    owner.update_columns(email: "one+bbtest@example.com")
    groceries = Category.find_by!(slug: "groceries")
    t = accounts(:one_checking).transactions.create!(posted_on: Date.new(2026, 11, 3), amount: "-4.00", description: "ZQX", needs_review: true)
    Categorization::Correction.apply(user: owner, transaction: t, category: groceries)
    demo_rows = @demo.transactions.count

    counts = Demo::Reset.call(env: "development", email: owner.email.upcase)
    assert_operator counts[:category_corrections], :>=, 1
    assert_equal 0, owner.transactions.count
    assert_equal 0, owner.merchant_rules.count
    assert_equal demo_rows, @demo.transactions.count, "the demo account is untouched"
  end

  test "an unknown email is refused" do
    assert_raises(Demo::Reset::Refused) { Demo::Reset.call(env: "development", email: "nobody+bbtest@example.com") }
  end

  test "the demo account resets even after corrections and confirmed transfers" do
    link = @demo.transfer_links.first
    link&.update!(status: "confirmed", confirmed_at: Time.current)
    t = @demo.transactions.where(needs_review: true).first
    Categorization::Correction.apply(user: @demo, transaction: t, category: Category.find_by!(slug: "groceries")) if t
    Demo::Reset.call(env: "development")
    assert_equal 0, @demo.transactions.count
  end
end
