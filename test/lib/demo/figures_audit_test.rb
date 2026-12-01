require "test_helper"
require "minitest/mock"

# Q1 support (#28), D-027 change 3: Home, Plan and the coach agree on every figure.
class Demo::FiguresAuditTest < ActiveSupport::TestCase
  include SpendingScenario

  setup do
    build_spending_scenario
    travel_to NOW
    @user.goals.create!(name: "Car fund", goal_type: "purchase", target_amount: "3000", target_date: Date.new(2027, 5, 26))
         .contributions.create!(kind: "set_aside", amount: "1260", contributed_on: Date.new(2026, 11, 1))
    @user.goals.create!(name: "Card", goal_type: "debt_payoff", starting_balance: "2000", apr: "22.9", monthly_payment: "120")
    @user.obligations.create!(name: "Rent", amount: "1200", category: @rent, first_due_on: Date.new(2026, 12, 1), recurrence: "monthly")
  end

  teardown { travel_back }

  test "every figure agrees on the AN1 scenario (week, month, budgets, each category, goals, bills)" do
    checks = Demo::FiguresAudit.call(@user, now: NOW)
    assert checks.all?(&:ok?), Demo::FiguresAudit.report(checks)
    names = checks.map(&:name)
    ["Left to spend this week", "Everyday spending this month", "Total budget this month", "Spent on Groceries this month",
     "Car fund: saved", "Car fund: needed per week", "Card: balance", "Card: payoff month", "Bills in the next 7 days", "Bills still to pay in the next 7 days"].each { |n| assert_includes names, n }
    assert(names.none? { |n| n.start_with?("Everyday spending this week") }, "the week (from Mon Nov 23) has no data yet (through Nov 20): nothing to compare")
    # Hand-checked: November everyday = groceries 120 + dining 40 + personal care 25 + uncategorized 18 = 203.
    assert_equal({ "Plan: budgets (AN2)" => "203.00", "Coach: spending summary" => "203.00", "Coach: budget vs actual" => "203.00" },
                 checks.find { |c| c.name == "Everyday spending this month" }.values)
    assert_includes checks.find { |c| c.name == "Bills in the next 7 days" }.values["Home (W1)"], "Rent 1200.00 2026-12-01"
  end

  test "the week's everyday spending is compared when the week has data (Sat Nov 21: Nov 16–20)" do
    saturday = Time.utc(2026, 11, 21, 12)
    travel_to saturday
    checks = Demo::FiguresAudit.call(@user, now: saturday)
    week = checks.find { |c| c.name.start_with?("Everyday spending this week") }
    assert_equal "Everyday spending this week (2026-11-16 to 2026-11-20)", week.name
    assert week.ok?, Demo::FiguresAudit.report(checks)
    assert checks.all?(&:ok?), Demo::FiguresAudit.report(checks)
  end

  test "a difference is caught and listed" do
    real = Coach::Tools.new(@user, now: NOW)
    off = Object.new
    off.define_singleton_method(:run) do |name, input|
      result = real.run(name, input)
      name == "get_week_outlook" ? result.merge("left_to_spend" => result["left_to_spend"].merge("left" => "999.99")) : result
    end
    checks = Coach::Tools.stub(:new, off) { Demo::FiguresAudit.call(@user, now: NOW) }
    bad = checks.reject(&:ok?)
    assert_equal ["Left to spend this week"], bad.map(&:name)
    report = Demo::FiguresAudit.report(checks)
    assert_match(/^DIFF Left to spend this week: Home \(W1\) [\d.]+ \| Coach: week outlook 999\.99$/, report)
    assert report.end_with?("1 of #{checks.size} figures differ.")
  end

  test "the report: ok lines and the total when everything agrees" do
    checks = [Demo::FiguresAudit::Check.new("A", { "x" => "1.00", "y" => "1.00" }), Demo::FiguresAudit::Check.new("B", { "x" => nil, "y" => nil })]
    assert_equal "ok   A: x 1.00 | y 1.00\nok   B: x - | y -\nAll 2 figures agree.", Demo::FiguresAudit.report(checks)
  end
end
