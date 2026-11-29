# PL1 (plan drafting): a coach draft plan (SPEC_ONBOARDING_PLAN §6.4, D-032).
# Nothing in `payload` is live until PL2 (plan approval) creates the rows.
class PlanProposal < ApplicationRecord
  STATUSES = %w[draft approved superseded].freeze
  SOURCES = %w[model fallback].freeze
  STALE_AFTER = 7.days

  belongs_to :user

  validates :status, inclusion: { in: STATUSES }
  validates :source, inclusion: { in: SOURCES }

  scope :drafts, -> { where(status: "draft") }

  # Worked out on read (D-032): older than 7 days, or created before a newer
  # import, so its figures may no longer match the data; or (K-4, redraft
  # after answers change) created before the onboarding answers last changed,
  # so it doesn't reflect them. The app then asks the coach for a new draft.
  def stale?(now: Time.current)
    return false unless status == "draft"

    created_at < now - STALE_AFTER || user.imports.where("imports.created_at > ?", created_at).exists? || answers_changed_since?
  end

  private

  def answers_changed_since?
    profile = user.financial_profile
    profile.present? && profile.updated_at > created_at
  end
end
