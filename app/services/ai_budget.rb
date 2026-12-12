# S4-min (rate limit and AI cost cap): the daily AI cost cap.
#
# Each user may use AI_DAILY_TOKEN_CAP tokens (input + output, all features
# together) per UTC day; the default is 200,000 (about $0.03/day on
# claude-haiku-5-5). AnthropicClient calls `check!` before every request and
# `record!` with the response's usage afterwards, so no Claude call can skip
# the cap.
#
# DS1 (demo and cost safety, D-047): a second, global cap. All users together
# may use AI_GLOBAL_DAILY_TOKEN_CAP tokens per UTC day (default 600,000, about
# $0.11/day). `check!` tests both caps and raises the same Exceeded, so every
# feature falls back exactly as it does for the per-user cap.
#
# It's a soft cap: two requests started at the same moment can both pass the
# check, so a user (or everyone together) can go over by at most one request's
# worth each.
module AiBudget
  DEFAULT_DAILY_TOKEN_CAP = 200_000
  DEFAULT_GLOBAL_DAILY_TOKEN_CAP = 600_000

  class Exceeded < StandardError; end

  module_function

  # A blank value (Compose passes unset optional values as "") means the default.
  def daily_cap = Integer(ENV["AI_DAILY_TOKEN_CAP"].presence || DEFAULT_DAILY_TOKEN_CAP)
  def global_daily_cap = Integer(ENV["AI_GLOBAL_DAILY_TOKEN_CAP"].presence || DEFAULT_GLOBAL_DAILY_TOKEN_CAP)

  def today = Time.now.utc.to_date

  def used_today(user)
    AiUsage.where(user:, day: today).sum("input_tokens + output_tokens")
  end

  def used_today_by_everyone
    AiUsage.where(day: today).sum("input_tokens + output_tokens")
  end

  def check!(user, feature)
    raise ArgumentError, "unknown AI feature #{feature}" unless AiUsage::FEATURES.include?(feature.to_s)
    raise Exceeded, "daily AI limit reached" if used_today(user) >= daily_cap
    raise Exceeded, "daily AI limit reached for all users" if used_today_by_everyone >= global_daily_cap
  end

  # Atomic add, so concurrent requests never lose counts.
  # AS1 (coach Q&A): count one coach answer's figure check result (D-036).
  FIGURE_CHECKS = %w[passed corrected fallback].freeze

  def record_figure_check!(user, feature, result)
    raise ArgumentError, "unknown figure check result #{result}" unless FIGURE_CHECKS.include?(result.to_s)

    column = "figure_check_#{result}"
    now = Time.current
    AiUsage.upsert(
      { user_id: user.id, day: today, feature: feature.to_s, requests: 0, input_tokens: 0, output_tokens: 0, column => 1,
        created_at: now, updated_at: now },
      unique_by: %i[user_id day feature],
      on_duplicate: Arel.sql("#{column} = ai_usage.#{column} + 1, updated_at = EXCLUDED.updated_at")
    )
  end

  def record!(user, feature, input_tokens:, output_tokens:)
    now = Time.current
    AiUsage.upsert(
      { user_id: user.id, day: today, feature: feature.to_s, requests: 1,
        input_tokens: input_tokens.to_i, output_tokens: output_tokens.to_i, created_at: now, updated_at: now },
      unique_by: %i[user_id day feature],
      on_duplicate: Arel.sql(<<~SQL.squish)
        requests = ai_usage.requests + 1,
        input_tokens = ai_usage.input_tokens + EXCLUDED.input_tokens,
        output_tokens = ai_usage.output_tokens + EXCLUDED.output_tokens,
        updated_at = EXCLUDED.updated_at
      SQL
    )
  end
end
