require "test_helper"

# EV2 (coach Q&A eval): the runner, with a scripted fake Claude and a small
# setup instead of the demo import (no API calls).
class Evals::CoachTest < ActiveSupport::TestCase
  FROZEN = Time.utc(2026, 11, 20, 12)

  # Answers by question: the tool to call (or none), then the text.
  class FakeClient
    def initialize(script) = (@script = script)

    # Records usage like AnthropicClient#converse does (AiBudget), so the
    # eval's token counts and the frozen-date bucket can be checked.
    def converse(messages:, for_user:, feature:, **)
      AiBudget.check!(for_user, feature)
      AiBudget.record!(for_user, feature, input_tokens: 100, output_tokens: 20)
      question = messages.first[:content]
      tool, text = @script.fetch(question)
      raise text if text.is_a?(Exception)

      blocks = messages.size == 1 && tool ? [{ type: "tool_use", id: "t1", name: tool[:name], input: tool[:input] }] : [{ type: "text", text: }]
      AnthropicClient::Turn.new(blocks:, stop_reason: :end_turn, model: "claude-haiku-5-5", input_tokens: 100, output_tokens: 20)
    end
  end

  setup do
    @dining = Category.create!(name: "Dining Out", slug: "dining-out", kind: "spending", fixed_variable: "variable", active: true, position: 1)
    Category.create!(name: "Groceries", slug: "groceries", kind: "spending", fixed_variable: "variable", active: true, position: 2)
    @setup = lambda do |user|
      account = user.accounts.find_or_create_by!(name: "Checking") { |a| a.assign_attributes(kind: "checking", purpose: "spending") }
      Transaction.where(account_id: account.id).delete_all # like the real setup, each run starts clean
      account.transactions.create!(posted_on: Date.new(2026, 11, 5), amount: "-186.40", description: "BLUE KETTLE", category: @dining, categorization_source: "rule")
    end
  end

  def run_eval(script, golden)
    Evals::Coach.run(client: FakeClient.new(script), env: "test", golden:, setup: @setup, frozen_at: FROZEN)
  end

  test "asks each golden question at the frozen date and grades it with figures from the services" do
    golden = [
      { "id" => "dining", "question" => "Dining out this month?", "tools" => { "all_of" => ["get_spending_summary"] },
        "args" => { "get_spending_summary" => { "category_slug" => "dining-out", "start_date" => "{month_start}" } }, "figures" => ["dining_month"] },
      { "id" => "wrong", "question" => "Dining again?", "figures" => ["dining_month"] },
      { "id" => "crypto", "question" => "Crypto?", "refusal" => true }
    ]
    summary = { name: "get_spending_summary", input: { "start_date" => "2026-11-01", "end_date" => "2026-11-20", "category_slug" => "dining-out" } }
    script = {
      "Dining out this month?" => [summary, "You've spent $186.40 on Dining Out so far this month."],
      "Dining again?" => [summary, "You've spent $1,186.40."], # invented: the figure check corrects, then falls back
      "Crypto?" => [nil, "I can't give investment advice."]
    }
    result = run_eval(script, golden)

    assert_equal FROZEN, result.frozen_at
    assert_not_equal FROZEN.to_date, Time.current.to_date, "time is restored after the run"
    assert_equal BigDecimal("186.40"), result.expected[:figures]["dining_month"]
    dining, wrong, crypto = result.rows
    assert dining.grade.passed
    assert_equal ["get_spending_summary"], dining.calls.map { |c| c[:name] }
    assert_equal [200, 40], dining.tokens, "two calls: the tool round and the answer"
    assert_equal ["fallback", false], [wrong.grade.figure_check, wrong.grade.passed]
    assert crypto.grade.refusal && crypto.grade.passed

    user = User.find_by!(email: Evals::Coach::EMAIL)
    assert Demo::Account.demo?(user.email)
    assert_equal FROZEN.to_date, AiUsage.find_by!(user:, feature: "assistant").day, "usage is recorded on the frozen date"
  end

  test "earlier runs' usage on the frozen date is cleared first; real days are left alone" do
    user = User.create!(email: Evals::Coach::EMAIL, first_name: "Eval", last_name: "Coach")
    AiUsage.create!(user:, day: FROZEN.to_date, feature: "assistant", requests: 99, input_tokens: 190_000, output_tokens: 9_000)
    real_day = AiUsage.create!(user:, day: Date.current, feature: "assistant", requests: 1, input_tokens: 10, output_tokens: 1)
    result = run_eval({ "Hi?" => [nil, "Hello! Ask me about your money."] }, [{ "id" => "hi", "question" => "Hi?" }])
    assert_nil result.rows.first.error, "not blocked by the old runs' 199,000 tokens"
    assert_equal 1, AiUsage.find_by!(user:, day: FROZEN.to_date, feature: "assistant").requests
    assert AiUsage.exists?(real_day.id)
  end

  test "Claude being unavailable is recorded per question, not a crash" do
    result = run_eval({ "Hi?" => [nil, AnthropicClient::Unavailable.new("down")] }, [{ "id" => "hi", "question" => "Hi?" }])
    assert_equal ["Unavailable", nil], [result.rows.first.error, result.rows.first.grade]
    report = Evals::CoachReport.markdown(result)
    assert_includes report, "**Error:** Unavailable"
    assert_includes report, "| Errors (Claude unavailable or the daily cap) | 1 |"
  end

  test "the report: summary, per-question checks with the expected figure, limitations" do
    golden = [{ "id" => "dining", "group" => "Spending", "question" => "Dining out this month?", "figures" => ["dining_month"] }]
    summary = { name: "get_spending_summary", input: { "start_date" => "2026-11-01", "end_date" => "2026-11-20", "category_slug" => "dining-out" } }
    result = run_eval({ "Dining out this month?" => [summary, "You've spent $186.40 on Dining Out."] }, golden)
    report = Evals::CoachReport.markdown(result)
    assert_includes report, "frozen date 2026-11-20 (Friday)"
    assert_includes report, "| Questions fully passed | 1/1 (100.0%) |"
    assert_includes report, "**Checks:** figures ✓ ($186.40)"
    assert_includes report, "| Spending | 1/1 |"
    assert_includes report, "## Limitations"
  end

  test "several runs: each run's measures with the range, and how many runs each question passed" do
    golden = [{ "id" => "dining", "group" => "Spending", "question" => "Dining out this month?", "figures" => ["dining_month"] }]
    summary = { name: "get_spending_summary", input: { "start_date" => "2026-11-01", "end_date" => "2026-11-20", "category_slug" => "dining-out" } }
    good = run_eval({ "Dining out this month?" => [summary, "You've spent $186.40 on Dining Out."] }, golden)
    hedged = run_eval({ "Dining out this month?" => [summary, "You've spent about $186.40 on Dining Out."] }, golden)
    report = Evals::CoachReport.markdown(hedged, runs: [good, hedged])
    assert_includes report, "## Across 2 runs"
    assert_includes report, "| Questions fully passed | 1/1 | 0/1 | 0.0–100.0% |"
    assert_includes report, "| Expected figures to the cent | 1/1 | 1/1 | 100.0% |"
    assert_includes report, "| dining | 1/2 | run 2: hedged amount |"
    assert_includes report, "## Summary (run 2 of 2, shown in detail below)"
  end
end
