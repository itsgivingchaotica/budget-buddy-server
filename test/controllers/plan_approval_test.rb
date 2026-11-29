require "test_helper"
require "minitest/mock"

# PL2 (plan approval): SPEC_ONBOARDING_PLAN §7 as amended by D-032, §9
# automated 6. "Today" is Thu 2026-11-26 (UTC). No real Claude calls.
class PlanApprovalTest < ActionDispatch::IntegrationTest
  NOW = Time.utc(2026, 11, 26, 12)

  class FakeClient
    def structured(**)
      data = { "intro" => "A gentle start.", "budgets" => [{ "category_slug" => "dining-out", "option" => "trim", "reason" => "A little less eating out." }], "goal_order" => [] }
      AnthropicClient::Result.new(data:, model: "claude-haiku-5-5", input_tokens: 1, output_tokens: 1, duration_ms: 1)
    end
  end

  setup do
    AiRateLimit.reset!
    @user = users(:one)
    @dining = Category.create!(name: "Dining Out", slug: "dining-out", kind: "spending", fixed_variable: "variable", active: true, position: 1)
    @groceries = Category.create!(name: "Groceries", slug: "groceries", kind: "spending", fixed_variable: "variable", active: true, position: 2)
    @rent = Category.create!(name: "Rent", slug: "rent", kind: "spending", fixed_variable: "fixed", active: true, position: 10)
    income = Category.create!(name: "Income", slug: "income", kind: "income", active: true, position: 20)
    checking = accounts(:one_checking)
    # Dining 290 a month Jul–Oct (keep 290, trim 260); income 2000 a month.
    %w[07 08 09 10].each_with_index do |m, i|
      checking.transactions.create!(posted_on: Date.parse("2026-#{m}-10"), amount: -290, description: "CAFE #{i}", category: @dining, categorization_source: "rule")
      checking.transactions.create!(posted_on: Date.parse("2026-#{m}-15"), amount: 2000, description: "PAY #{i}", category: income, categorization_source: "rule")
    end
    checking.transactions.create!(posted_on: Date.parse("2026-07-01"), amount: -1, description: "START", category: @dining, categorization_source: "rule")
    checking.transactions.create!(posted_on: Date.parse("2026-11-20"), amount: -1, description: "END", category: @dining, categorization_source: "rule")
    FinancialProfile.find_or_create_by!(user: @user).update!(answers: {
      "pay" => { "frequency" => "monthly" }, "side_income" => "no", "change_appetite" => "trim",
      "bills" => [{ "name" => "Rent", "amount" => "1500.00", "day" => 1, "category" => "rent" },
                  { "name" => "Gym", "amount" => "30.00", "day" => 31, "category" => "rent" }],
      "goals" => [{ "kind" => "purchase", "name" => "Bike", "amount" => "400.00", "date" => nil }]
    })
    Import.update_all(created_at: NOW - 1.day)
    FinancialProfile.update_all(updated_at: NOW - 1.day) # answers saved before the drafts below (K-4)
    travel_to NOW
  end

  teardown { travel_back }

  def draft_id
    AnthropicClient.stub(:new, FakeClient.new) { post api_v1_plan_proposals_url, headers: auth_headers, as: :json }
    response.parsed_body["plan_proposal"]["id"]
  end

  def approve(id) = post(approve_api_v1_plan_proposal_url(id), headers: auth_headers, as: :json)

  test "approve creates the budgets, bills and goals, linked to the proposal, and completes onboarding" do
    id = draft_id
    approve(id)
    assert_response :ok
    body = response.parsed_body
    assert_equal [{ "budgets" => 1, "bills" => 2, "goals" => 1 }, []], body.values_at("created", "kept")
    assert_equal %w[approved], [body["plan_proposal"]["status"]]

    budget = @user.category_budgets.sole
    assert_equal [@dining, BigDecimal("260"), Date.new(2026, 11, 1), "coach", id], [budget.category, budget.amount, budget.effective_from, budget.source, budget.plan_proposal_id]
    # Rent on day 1: Nov 1 has passed (today Nov 26) → first due Dec 1. Gym on day 31: Nov 30 (month end) is still to come.
    bills = @user.obligations.order(:name).map { |o| [o.name, o.amount, o.first_due_on, o.day_of_month, o.source, o.plan_proposal_id] }
    assert_equal [["Gym", BigDecimal("30"), Date.new(2026, 11, 30), 31, "interview", id], ["Rent", BigDecimal("1500"), Date.new(2026, 12, 1), 1, "interview", id]], bills
    goal = @user.goals.sole
    assert_equal ["Bike", "purchase", BigDecimal("400"), "interview", id], [goal.name, goal.goal_type, goal.target_amount, goal.source, goal.plan_proposal_id]
    assert_equal NOW, @user.financial_profile.reload.onboarding_completed_at
    assert_equal NOW, PlanProposal.find(id).approved_at

    get api_v1_plan_proposals_current_url, headers: auth_headers, as: :json
    assert_equal NOW, Time.zone.parse(response.parsed_body["approved_at"]), "the Plan header's approval date"
  end

  test "a bill or goal switched off on the draft isn't created" do
    id = draft_id
    patch api_v1_plan_proposal_url(id), params: { bills: [{ key: "bill_1", included: false }], goals: [{ key: "goal_0", included: false }] },
                                        headers: auth_headers, as: :json
    approve(id)
    assert_equal({ "budgets" => 1, "bills" => 1, "goals" => 0 }, response.parsed_body["created"])
    assert_equal ["Rent"], @user.obligations.pluck(:name)
  end

  test "a second approve → 409 already_approved with approved_at; nothing created twice" do
    id = draft_id
    approve(id)
    approve(id)
    assert_response :conflict
    assert_equal "already_approved", response.parsed_body["error"]
    assert_equal NOW, Time.zone.parse(response.parsed_body["approved_at"])
    assert_equal [1, 2, 1], [CategoryBudget.count, @user.obligations.count, @user.goals.count]
  end

  test "existing rows (D-032): this month's budget replaced only for draft categories; same-named bills and goals kept and listed" do
    @user.category_budgets.create!(category: @dining, amount: 300, effective_from: Date.new(2026, 11, 1), period: "month", source: "user")
    groceries = @user.category_budgets.create!(category: @groceries, amount: 400, effective_from: Date.new(2026, 11, 1), period: "month", source: "user")
    @user.obligations.create!(name: "rent", amount: 1450, category: @rent, recurrence: "monthly", interval: 1, first_due_on: Date.new(2026, 12, 1), source: "user")
    @user.goals.create!(goal_type: "purchase", name: "BIKE", target_amount: 500, starting_balance: 0, source: "user")
    approve(draft_id)
    assert_response :ok
    assert_equal [{ "type" => "bill", "name" => "Rent" }, { "type" => "goal", "name" => "Bike" }], response.parsed_body["kept"]
    assert_equal BigDecimal("260"), @user.category_budgets.find_by(category: @dining).amount, "dining replaced"
    assert_equal BigDecimal("400"), groceries.reload.amount, "groceries (not in the draft) untouched"
    assert_equal %w[Gym rent], @user.obligations.order(:name).pluck(:name)
    assert_equal ["BIKE"], @user.goals.pluck(:name)
  end

  test "one transaction (§9 automated 6): a failure midway saves nothing" do
    id = draft_id
    proposal = PlanProposal.find(id)
    proposal.update!(payload: proposal.payload.merge("goals" => [proposal.payload["goals"].first.merge("amount" => "0.00")])) # an invalid goal, last
    approve(id)
    assert_response :unprocessable_entity
    assert_equal "invalid", response.parsed_body["error"]
    assert_equal [0, 0, 0, "draft"], [CategoryBudget.count, @user.obligations.count, @user.goals.count, proposal.reload.status]
    assert_nil @user.financial_profile.reload.onboarding_completed_at
  end

  test "a stale or superseded draft is refused" do
    first = draft_id
    second = draft_id
    approve(first)
    assert_response :conflict
    assert_equal "not_a_draft", response.parsed_body["error"]

    travel_to NOW + 8.days
    approve(second)
    assert_response :unprocessable_entity
    assert_equal "stale", response.parsed_body["error"]
    assert_equal 0, CategoryBudget.count
  end

  test "K-4: approving a draft made before the answers changed is refused as stale" do
    id = draft_id
    travel_to NOW + 1.hour
    FinancialProfile.find_by!(user: @user).update!(answers: FinancialProfile.find_by!(user: @user).answers.merge("change_appetite" => "keep"))
    approve(id)
    assert_response :unprocessable_entity
    assert_equal "stale", response.parsed_body["error"]
    assert_equal 0, CategoryBudget.count
  end

  test "next due date: this month if still to come, else next month; day 29–31 → the month's last day" do
    today = Date.new(2026, 11, 26)
    assert_equal Date.new(2026, 11, 26), PlanApproval.next_due(26, today), "today counts"
    assert_equal Date.new(2026, 12, 25), PlanApproval.next_due(25, today)
    assert_equal Date.new(2026, 11, 30), PlanApproval.next_due(31, today)
    assert_equal Date.new(2027, 2, 28), PlanApproval.next_due(31, Date.new(2027, 2, 3))
  end
end
