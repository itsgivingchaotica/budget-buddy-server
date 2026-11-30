# AS1 (coach Q&A), SPEC_COACH_QA §5.6 and D-036 (coach Q&A details): how
# often the coach's figures passed the figure check, needed one correction,
# or fell back to a fixed answer. Counts only, per user, day and feature.
# Additive and reversible.
class AddFigureCheckCountsToAiUsage < ActiveRecord::Migration[7.1]
  def change
    add_column :ai_usage, :figure_check_passed, :integer, null: false, default: 0
    add_column :ai_usage, :figure_check_corrected, :integer, null: false, default: 0
    add_column :ai_usage, :figure_check_fallback, :integer, null: false, default: 0
  end
end
