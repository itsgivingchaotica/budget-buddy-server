require "test_helper"

# AS1 (coach Q&A): SPEC_COACH_QA §5 with D-036 (coach Q&A details).
class Coach::FigureCheckTest < ActiveSupport::TestCase
  RESULTS = [{ "total_spent" => "1686.40", "everyday_spent" => "186.40", "transaction_count" => 5, "goal_id" => 7,
               "change" => { "amount" => "-42.10", "percent" => "-12.4" },
               "left_to_spend" => { "left" => "63.73" }, "goals" => [{ "apr" => "22.90", "percent" => 40 }] }].freeze

  def bad(text) = Coach::FigureCheck.unmatched(text, RESULTS)

  test "money with cents must equal a tool value to the cent; signs don't matter; commas are fine" do
    assert_empty bad("You spent $1,686.40 in total, bills included, and $186.40 on everyday spending.")
    assert_empty bad("That's $42.10 less than last time."), "-42.10 stated as a size"
    assert_equal ["$186.41"], bad("You spent $186.41.")
  end

  test "whole dollars pass rounded down or up (D-036): $63 and $64 for 63.73, not $62" do
    assert_empty bad("You have $63 left this week.")
    assert_empty bad("About $64 left.")
    assert_equal ["$62"], bad("You have $62 left.")
  end

  test "percentages: one decimal must match; whole percent rounded down or up (D-036); APR counts as a percent" do
    assert_empty bad("That's 12.4% less.")
    assert_equal ["12.5%"], bad("That's 12.5% less.")
    assert_empty bad("About 12% less, or 13% if you like.")
    assert_equal ["11%"], bad("11% less.")
    assert_empty bad("Your card is at 22.9% APR and you're 40% of the way.")
  end

  test "ids and counts are never money: an invented $5 or $7 fails" do
    assert_equal ["$5", "$7"], bad("You made $5 purchases for goal $7.")
  end

  test "amounts with cents but no $ are still checked (found by the C4 simulator run)" do
    assert_empty bad("Everyday spending is at 186.40 so far, 1,686.40 in total.")
    assert_equal ["941.62", "1,234.56"], bad("Everyday spending is at 941.62, or 1,234.56 with bills.")
    assert_equal ["$186.41"], bad("You spent $186.41."), "a $ amount is checked once, not twice"
    assert_equal ["$ 186.41"], bad("You spent $ 186.41.")
    assert_empty bad("That's 12.40% less, on 2026-11-29, version 1.2.3, 5 transactions."), "percentages, dates and counts aren't money"
  end

  test "an answer with no figures passes; an invented figure is caught" do
    assert_empty bad("You're doing well this week.")
    assert_equal ["$500.00", "30%"], bad("You could save $500.00, about 30% more.")
  end
end
