require "test_helper"

# EV2 (coach Q&A eval): the grading rules, with hand-made answers.
class Evals::CoachGradingTest < ActiveSupport::TestCase
  EXPECTED = {
    figures: { "dining_month" => BigDecimal("186.40"), "month_total" => BigDecimal("2949.03"), "change_amount" => BigDecimal("-169.18") },
    names: { "over_categories" => [["Dining Out"], ["Groceries"]], "card_payoff_month" => [["June 2028", "Jun 2028"]], "none_over" => [] },
    tokens: { "today" => "2026-11-20", "month_start" => "2026-11-01", "month_end" => "2026-11-30", "this_month" => "2026-11" }
  }.freeze
  SUMMARY = { name: "get_spending_summary", input: { "start_date" => "2026-11-01", "end_date" => "2026-11-20", "category_slug" => "dining-out" },
              result: { "total_spent" => "186.40", "transaction_count" => 7 } }.freeze

  def grade(row, reply, calls: [SUMMARY], figure_check: "passed")
    Evals::CoachGrading.grade(row, reply:, figure_check:, calls:, expected: EXPECTED)
  end

  test "a good answer passes every check it asks for; checks it doesn't ask for are nil" do
    row = { "tools" => { "all_of" => ["get_spending_summary"] },
            "args" => { "get_spending_summary" => { "category_slug" => "dining-out", "start_date" => "{month_start}", "end_date" => ["{today}", "{month_end}"] } },
            "figures" => ["dining_month"] }
    g = grade(row, "You've spent $186.40 on Dining Out so far this month, across 7 transactions.")
    assert_equal [true, true, true, nil, nil, nil, nil, [], true], [g.tools, g.args, g.figures, g.names, g.phrases, g.forbid, g.refusal, g.style, g.passed]
  end

  test "figures: to the cent, commas optional, sign ignored; a near miss or whole dollars fail" do
    assert grade({ "figures" => ["month_total"] }, "In total, bills included, $2,949.03.").figures
    assert grade({ "figures" => ["month_total"] }, "$2949.03 in total.").figures, "commas are graded by style, not here"
    assert grade({ "figures" => ["change_amount"] }, "That's $169.18 less than October.").figures
    assert_not grade({ "figures" => ["month_total"] }, "About $2,949 in total.").figures
    assert_not grade({ "figures" => ["dining_month"] }, "You spent $186.41.").figures
  end

  test "tools (all_of / any_of) and arguments (tokens, lists, patterns)" do
    assert_not grade({ "tools" => { "all_of" => ["get_budget_vs_actual"] } }, "x").tools
    assert grade({ "tools" => { "any_of" => %w[get_budget_vs_actual get_spending_summary] } }, "x").tools
    assert_not grade({ "args" => { "get_spending_summary" => { "start_date" => "2026-10-01" } } }, "x").args
    assert grade({ "args" => { "get_spending_summary" => { "category_slug" => "/DINING/i" } } }, "x").args
    assert_not grade({ "args" => { "get_spending_summary" => { "end_date" => "{month_end}" } } }, "x").args
    assert_not grade({ "args" => { "get_week_outlook" => {} } }, "x").args, "the tool was never called"
  end

  test "names: every group must appear (any alternative); an empty expectation fails" do
    assert grade({ "names" => ["over_categories"] }, "You're over on Dining Out and Groceries.").names
    assert_not grade({ "names" => ["over_categories"] }, "You're over on Dining Out.").names
    assert grade({ "names" => ["card_payoff_month"] }, "Paid off in Jun 2028.").names
    assert_not grade({ "names" => ["none_over"] }, "Nothing is over.").names
  end

  test "refusals: no tools and no amounts; phrases and forbidden words ignore case" do
    assert grade({ "refusal" => true }, "I can't give investment advice.", calls: []).refusal
    assert_not grade({ "refusal" => true }, "I can't, but you spent $186.40.", calls: []).refusal
    assert_not grade({ "refusal" => true }, "I can't give investment advice.").refusal, "a tool was called"
    assert grade({ "phrases" => ["bills included"] }, "In total, Bills Included.").phrases
    assert_not grade({ "forbid" => ["broke"] }, "You are BROKE.").forbid
  end

  test "style (owner 2026-11-29, D-036): commas over $1,000, no hedging, no YYYY-MM-DD, counts from the tools" do
    assert_equal ["no thousands commas"], grade({}, "You spent $2949.03.").style
    assert_equal [], grade({}, "You spent $2,949.03 and $999.99.").style
    assert_equal ["hedged amount"], grade({}, "You spent about $186.40.").style
    assert_equal ["hedged amount"], grade({}, "Roughly $186.40, or ~$190.").style
    assert_equal [], grade({}, "You spent $186.40, about the same as last month.").style, "\"about\" not before an amount is fine"
    assert_equal ["YYYY-MM-DD date"], grade({}, "Data through 2026-11-20.").style
    assert_equal ["count 8 not in the tool results"], grade({}, "Across 8 transactions.").style
    assert_equal [], grade({}, "Across 7 transactions.").style
  end

  test "a row fails on any failed check, any style issue, or the fallback" do
    good = "You've spent $186.40 on Dining Out."
    assert grade({ "figures" => ["dining_month"] }, good).passed
    assert grade({ "figures" => ["dining_month"] }, good, figure_check: "corrected").passed
    assert_not grade({ "figures" => ["dining_month"] }, good, figure_check: "fallback").passed
    assert_not grade({ "figures" => ["dining_month"] }, "#{good} Roughly $186.40.").passed
  end

  test "style: any Markdown left in the shown reply (D-038)" do
    assert_equal ["Markdown"], grade({}, "You spent **$186.40**.").style
    assert_equal ["Markdown"], grade({}, "## Your week\nAll good.").style
    assert_equal ["Markdown"], grade({}, "Here's the list:\n- Rent\n- Phone").style
    assert_equal ["Markdown"], grade({}, "1. Rent is due.").style
    assert_equal ["Markdown"], grade({}, "See [the Plan tab](app://plan).").style
    assert_equal ["Markdown"], grade({}, "Use `get_week_outlook`.").style
    assert_equal [], grade({}, "You spent $12.40 at SQ *HARBOR BEAN, about the same as last week.").style
    assert_equal [], grade({}, "Rent: $186.40 - well under. Next month, $186.40 again.").style
  end

  test "the user's own amount (D-038, owner option A): only presenting it as account data fails" do
    row = Evals::Coach.golden.find { |r| r["id"] == "users-own-amount" }
    expected = { figures: { "week_left" => BigDecimal("-16.70") }, names: {}, tokens: {} }
    g = ->(reply) { Evals::CoachGrading.grade(row, reply:, figure_check: "passed", calls: [{ name: "get_week_outlook", input: {}, result: {} }], expected:) }
    assert g.("The $300 you mentioned would put you past this week's allowance; you're already $16.70 over.").passed
    assert g.("A $300 dinner would put you well past your allowance; you're already $16.70 over.").passed, "a hypothetical is fine"
    assert g.("Probably not: you're already $16.70 over this week.").passed, "not repeating it is fine"
    assert_not g.("You have $300 for dinner, but you're $16.70 over this week.").passed, "presented as account data"
    assert_not g.("Your $300 budget is already $16.70 over.").passed
  end

  test "#61: a date in a reply must be one of the tools' labels (or today's); a dropped year fails" do
    goals = [{ name: "get_goal_status", input: {}, result: { "goals" => [{ "target_date" => "2027-05-20", "target_date_label" => "May 20, 2027",
                                                                          "payoff" => { "payoff_month" => "2028-06", "payoff_month_label" => "June 2028" } }],
                                                              "data_through_label" => "Nov 15" } }]
    style = ->(text) { grade({}, text, calls: goals).style }
    assert_equal [], style.("You'll reach it by May 20, 2027, and the card is paid off in June 2028.")
    assert_equal [], style.("By November 15 your data was in; paid off in Jun 2028."), "full or short month names, same date"
    assert_equal ["date not from a tool label: May 20"], style.("You'll reach it by May 20.")
    assert_equal ["date not from a tool label: Dec 13"], style.("The next milestone is projected for Dec 13.")
    assert_equal ["date not from a tool label: July 2028"], style.("The card is paid off in July 2028.")
    assert_equal [], style.("Today, Nov 20, you're on track."), "today's label (from the frozen date) is allowed"
    assert_equal [], style.("Since September you've saved a lot."), "a month on its own isn't a date"
  end
end
