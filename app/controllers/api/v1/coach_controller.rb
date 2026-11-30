# AS1/AS2 (coach Q&A), SPEC_COACH_QA §7 with D-036 (coach Q&A details):
#
#   POST /coach/messages  { messages: [{ role, content }, …] }  (the last is the question)
#   200 { reply, sources: [{ tool, label }], figure_check: passed | corrected | fallback, actions: [] | ["make_plan"] }
#   422 invalid (empty or too-long question, too many messages)
#   429 rate_limited (20 an hour) or ai_cap_reached, with a friendly message
#   503 coach_unavailable (Claude error or timeout); everything else keeps working
#
# Stateless: the app sends the recent messages; nothing is stored but counts.
# The caller's own data only: every tool runs as current_user.
class Api::V1::CoachController < ApplicationController
  before_action :require_current_user!

  RATE_LIMITED = "You've asked a lot of questions this hour. Try again in a little while."
  CAP_REACHED = "I've reached today's limit for answers. Everything else in the app still works; try me again tomorrow."
  UNAVAILABLE = "I can't answer right now. Try again in a moment; everything else in the app still works."

  def messages
    AiRateLimit.hit!(current_user, :coach)
    reply = Coach::Conversation.call(current_user, messages: params.permit!.to_h["messages"])
    render json: { reply: reply.reply, sources: reply.sources, figure_check: reply.figure_check, actions: reply.actions }
  rescue Coach::Conversation::Invalid => e
    render json: { error: "invalid", errors: e.errors }, status: :unprocessable_entity
  rescue AiRateLimit::Limited => e
    response.set_header("Retry-After", e.retry_after.to_s)
    render json: { error: "rate_limited", message: RATE_LIMITED, retry_after: e.retry_after }, status: :too_many_requests
  rescue AiBudget::Exceeded
    render json: { error: "ai_cap_reached", message: CAP_REACHED }, status: :too_many_requests
  rescue AnthropicClient::Error
    render json: { error: "coach_unavailable", message: UNAVAILABLE }, status: :service_unavailable
  end
end
