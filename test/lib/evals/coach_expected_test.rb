require "test_helper"

# EV2 (coach Q&A eval): expected figures come from the services, checked by
# hand on the AN1 scenario (test/support/spending_scenario.rb; today Thu
# 2026-11-26, data through Nov 20).
class Evals::CoachExpectedTest < ActiveSupport::TestCase
  include SpendingScenario

  setup do
    build_spending_scenario
    travel_to NOW
  end

  teardown { travel_back }

  def b(s) = BigDecimal(s)

  test "figures from AN1 / W1 / G2, names and date tokens" do
    e = Evals::CoachExpected.call(@user)
    f = e[:figures]
    # Nov 1-26: rent 1200 + 12, groceries 150 - 30, dining 40, personal care 25, uncategorized 18 = 1,415.
    assert_equal [b("40"), b("120"), b("1415")], f.values_at("dining_month", "groceries_month", "month_total")
    # Everyday = flexible (groceries 120, dining 40, personal care 25) + uncategorized 18 = 203; bills (rent) left out.
    assert_equal b("203"), f["month_everyday"]
    # Groceries budget 130 in November, spent 120 → 10 left.
    assert_equal b("10"), f["groceries_left"]
    # Change: Nov 1-20 (1,403) against Oct 1-20 (1,704.50), D-036.
    assert_equal b("-301.50"), f["change_amount"]
    # August: groceries 100 + 300, dining 50 = 450. October (all of it): rent 1200, dining 80, groceries 420, coffee 4.50 = 1,704.50.
    assert_equal [b("450"), b("1704.50")], f.values_at("august_total", "last_month_total")
    assert_equal b("0"), f["lantern_since_september"], "no Lantern Noodle House rows in this scenario"
    assert_nil f["car_fund_saved"], "no goals in this scenario"
    assert_not_nil f["week_left"]
    assert f.values.compact.all? { |v| v == v.round(2) }, "every figure in cents, as the tools send it"
    raw = WeeklyOutlook.call(@user).dig(:left_to_spend, :left)
    assert_equal BigDecimal(raw.to_s).round(2), f["week_left"], "W1's unrounded weekly share is rounded like the tool's"

    assert_equal [["Dining Out"]], e[:names]["over_categories"], "dining 40 against a 35 budget; groceries 120 of 130 is only near"
    assert_equal [], e[:names]["card_payoff_month"]
    assert_equal({ "today" => "2026-11-26", "month_start" => "2026-11-01", "month_end" => "2026-11-30", "this_month" => "2026-11",
                   "september_1" => "2026-09-01", "august_1" => "2026-08-01", "august_31" => "2026-08-31",
                   "last_month_start" => "2026-10-01", "last_month_end" => "2026-10-31" }, e[:tokens])
  end

  test "a weekly share that doesn't come out in cents is rounded like the tool's" do
    # November budgets 130 + 36 = 166 a month; the week's share is 166 × 7 ÷ 30 = 38.7333…
    @user.category_budgets.find_by!(category: @dining, effective_from: Date.new(2026, 11, 1)).update!(amount: "36")
    raw = BigDecimal(WeeklyOutlook.call(@user).dig(:left_to_spend, :left).to_s)
    assert_not_equal raw, raw.round(2), "the scenario really has a fraction of a cent"
    assert_equal raw.round(2), Evals::CoachExpected.call(@user)[:figures]["week_left"]
  end

  test "goals: the car fund from G2 (saved, and the weekly amount still needed)" do
    car = @user.goals.create!(name: "Car fund", goal_type: "purchase", target_amount: "3000", target_date: Date.new(2027, 5, 26), status: "active")
    car.contributions.create!(kind: "set_aside", amount: "1260", contributed_on: Date.new(2026, 11, 1))
    f = Evals::CoachExpected.call(@user)[:figures]
    expected = GoalCalculator.for(car).call
    assert_equal [b("1260"), expected[:needed_per_week]], f.values_at("car_fund_saved", "car_fund_weekly")
  end
end
