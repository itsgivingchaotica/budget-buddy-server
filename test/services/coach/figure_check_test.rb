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

  test "D-038: thousands commas added to $ amounts only; every digit kept" do
    fmt = ->(t) { Coach::FigureCheck.with_commas(t) }
    assert_equal "Rent of $1,200.00 is due.", fmt.("Rent of $1200.00 is due.")
    assert_equal "-$12,345 and $ 2,949.03", fmt.("-$12345 and $ 2949.03")
    assert_equal "$1,234,567.80", fmt.("$1234567.80")
    unchanged = "In 2026, 1500 transactions: $999.99, $1,234.56 and 2949.03."
    assert_equal unchanged, fmt.(unchanged), "years, counts, small and already-commaed amounts, and bare amounts stay as written"
  end

  test "owner option A: amounts from the user's latest question may be repeated back" do
    assert_equal ["$300"], bad("I can't change your budget to $300; try the Plan tab.")
    assert_empty Coach::FigureCheck.unmatched("I can't change your budget to $300; try the Plan tab.", RESULTS, question: "Change my dining budget to $300?")
    assert_empty Coach::FigureCheck.unmatched("Setting it to $300.00 isn't something I can do.", RESULTS, question: "Change it to $300?")
    assert_equal ["$301"], Coach::FigureCheck.unmatched("I can't set $301.", RESULTS, question: "Change it to $300?"), "only the user's own amounts, exactly"
  end

  test "D-038: paired **…** and __…__ are removed, keeping the words; a lone * or _ is never touched" do
    fmt = ->(t) { Coach::FigureCheck.format_reply(t) }
    assert_equal "You spent $4,231.76 in total.", fmt.("You spent **$4231.76** in total."), "bold removed, then commas"
    assert_equal "Dining Out is over.", fmt.("__Dining Out__ is over.")
    assert_equal "You spent $12.40 at SQ *HARBOR BEAN.", fmt.("You spent $12.40 at SQ *HARBOR BEAN.")
    assert_equal "SQ *HARBOR BEAN and SQ *BLUE KETTLE", fmt.("SQ *HARBOR BEAN and SQ *BLUE KETTLE"), "two lone stars aren't a pair"
    assert_equal "file_name and snake_case_word", fmt.("file_name and snake_case_word")
    assert_equal "** not bold ** and __ nor this __", fmt.("** not bold ** and __ nor this __"), "markers must hug the words"
    assert_equal "Spent **", fmt.("Spent **")
  end
end
