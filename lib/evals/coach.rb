require "active_support/testing/time_helpers"

module Evals
  # EV2 (coach Q&A eval), SPEC_COACH_QA §9 with D-036: asks the golden
  # questions (lib/evals/golden_coach.yml) through the real Coach::Conversation
  # and grades the answers with code (CoachGrading) against figures from the
  # services (CoachExpected).
  #
  # Setup, all at the frozen date (Demo::Generator's end date, noon UTC):
  #   - a separate synthetic user (eval.coach@example.com; never the demo
  #     account or a real login), wiped and loaded with the demo data through
  #     the real import pipeline (categorization calls Claude), then given the
  #     demo plan (demo:home_state[plan]: budgets, bills, goals incl. a debt);
  #   - that user's AI usage row for the frozen date is cleared first. The date
  #     is in the past, so only earlier EV2 runs wrote it; without this, runs
  #     would add up on one day and hit the daily cap. Real days are untouched.
  # Every Claude call goes through AnthropicClient, so the cap still applies.
  class Coach
    include ActiveSupport::Testing::TimeHelpers

    EMAIL = "eval.coach@example.com".freeze
    FROZEN_AT = Time.utc(Demo::Generator::DEFAULT_END_ON.year, Demo::Generator::DEFAULT_END_ON.month, Demo::Generator::DEFAULT_END_ON.day, 12)
    GOLDEN = Rails.root.join("lib/evals/golden_coach.yml")

    Row = Data.define(:golden, :reply, :sources, :calls, :grade, :tokens, :error)
    Result = Data.define(:rows, :expected, :model, :frozen_at, :ran_at, :seed_tokens)

    def self.golden = YAML.safe_load_file(GOLDEN)

    # client: the Claude client for the coach (tests pass a fake).
    # setup: loads the eval user's data (tests pass their own).
    def self.run(client: AnthropicClient.new, env: Rails.env, golden: self.golden, setup: nil, frozen_at: FROZEN_AT)
      new(client:, env:, golden:, setup:, frozen_at:).run
    end

    def initialize(client:, env:, golden:, setup:, frozen_at:)
      raise ArgumentError, "the eval runs only in development or test" unless %w[development test].include?(env.to_s)

      @client = client
      @golden = golden
      @setup = setup || method(:load_demo_data)
      @frozen_at = frozen_at
    end

    def run
      ran_at = Time.current
      travel_to(@frozen_at) do
        user = User.find_or_create_by!(email: EMAIL) { |u| u.assign_attributes(first_name: "Eval", last_name: "Coach") }
        AiUsage.where(user:, day: @frozen_at.to_date).delete_all
        @setup.call(user)
        seed_tokens = tokens(user)
        expected = CoachExpected.call(user)
        rows = @golden.map { |g| ask(user, g, expected) }
        Result.new(rows:, expected:, model: AnthropicClient.model_for(:assistant), frozen_at: @frozen_at, ran_at:, seed_tokens:)
      end
    ensure
      travel_back
    end

    private

    def ask(user, golden, expected)
      before = tokens(user, "assistant")
      conversation = ::Coach::Conversation.new(user, messages: [{ "role" => "user", "content" => golden["question"] }],
                                                     client: @client, now: Time.current, logger: Logger.new(nil))
      reply = conversation.call
      calls = conversation.calls || []
      grade = CoachGrading.grade(golden, reply: reply.reply, figure_check: reply.figure_check, calls:, expected:)
      Row.new(golden:, reply: reply.reply, sources: reply.sources, calls:, grade:, tokens: diff(tokens(user, "assistant"), before), error: nil)
    rescue AnthropicClient::Unavailable, AiBudget::Exceeded => e
      Row.new(golden:, reply: nil, sources: [], calls: [], grade: nil, tokens: [0, 0], error: e.class.name.demodulize)
    end

    def load_demo_data(user)
      Demo::Reset.call(env: "development", email: EMAIL)
      Demo::Seeder.call(user:)
      Demo::HomeState.call(state: "plan", email: EMAIL, env: "development", now: Time.current)
    end

    def tokens(user, feature = nil)
      scope = AiUsage.where(user:, day: Time.current.to_date)
      scope = scope.where(feature:) if feature
      [scope.sum(:input_tokens), scope.sum(:output_tokens)]
    end

    def diff(after, before) = [after[0] - before[0], after[1] - before[1]]
  end
end
