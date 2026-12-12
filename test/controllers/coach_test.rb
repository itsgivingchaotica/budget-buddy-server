require "test_helper"
require "minitest/mock"

# AS1/AS2 (coach Q&A): SPEC_COACH_QA §7, §10 automated 4–5. No real Claude calls.
class CoachTest < ActionDispatch::IntegrationTest
  class FakeClient
    def initialize(error: nil) = @error = error

    def converse(**)
      raise @error if @error

      AnthropicClient::Turn.new(blocks: [{ type: "text", text: "You're doing fine this week." }], stop_reason: :end_turn,
                                model: "claude-haiku-5-5", input_tokens: 1, output_tokens: 1)
    end
  end

  setup { AiRateLimit.reset! }

  def ask(client = FakeClient.new, messages: [{ role: "user", content: "Am I on track this week?" }])
    AnthropicClient.stub(:new, client) { post api_v1_coach_messages_url, params: { messages: }, headers: auth_headers, as: :json }
  end

  test "200: the reply, its sources and the figure check (§7 shape)" do
    ask
    assert_response :ok
    assert_equal({ "reply" => "You're doing fine this week.", "sources" => [], "figure_check" => "passed", "actions" => [] }, response.parsed_body)
  end

  test "422 for an empty question, too many messages or a too-long question" do
    ask(messages: [])
    assert_response :unprocessable_entity
    ask(messages: [{ role: "user", content: "x" * 501 }])
    assert_equal ["your question can be at most 500 characters"], response.parsed_body["errors"]
  end

  test "429: 20 questions an hour, then rate_limited; the AI cap → ai_cap_reached; Claude down → 503" do
    20.times { ask }
    ask
    assert_response :too_many_requests
    assert_equal "rate_limited", response.parsed_body["error"]
    AiRateLimit.reset!
    ask(FakeClient.new(error: AiBudget::Exceeded.new("cap")))
    assert_equal [429, "ai_cap_reached"], [response.status, response.parsed_body["error"]]
    ask(FakeClient.new(error: AnthropicClient::Unavailable.new("down")))
    assert_equal [503, "coach_unavailable"], [response.status, response.parsed_body["error"]]
    assert response.parsed_body["message"].present?
  end

  # A Claude SDK that must never be reached.
  class NoCallSdk
    def messages = self
    def create(**) = raise("the global AI cap should have stopped this request")
  end

  test "DS1: the GLOBAL AI cap (other users' use) → the same 429 ai_cap_reached, with no request to Claude" do
    ENV["AI_GLOBAL_DAILY_TOKEN_CAP"] = "100"
    AiBudget.record!(users(:two), :assistant, input_tokens: 100, output_tokens: 0)
    ask(AnthropicClient.new(sdk: NoCallSdk.new, logger: Logger.new(nil)))
    assert_equal [429, "ai_cap_reached", Api::V1::CoachController::CAP_REACHED], [response.status, *response.parsed_body.values_at("error", "message")]
  ensure
    ENV.delete("AI_GLOBAL_DAILY_TOKEN_CAP")
  end

  test "the question never reaches the request log (filtered)" do
    log = StringIO.new
    old = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(log)
    ActionController::Base.logger = Rails.logger
    ask(messages: [{ role: "user", content: "SECRET-QUESTION-TEXT about HARBOR BEAN" }])
    assert_not_includes log.string, "SECRET-QUESTION-TEXT"
  ensure
    Rails.logger = old
    ActionController::Base.logger = old
  end
end
