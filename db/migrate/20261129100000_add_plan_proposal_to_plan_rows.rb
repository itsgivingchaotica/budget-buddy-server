# PL2 (plan approval), SPEC_ONBOARDING_PLAN §7: the rows an approved plan
# creates link back to the plan_proposals row they came from (left for PL1 by
# DM-3, OB1 and G1). Nullable (rows made in the Plan tab have none);
# additive and reversible; the foreign keys don't cascade.
class AddPlanProposalToPlanRows < ActiveRecord::Migration[7.1]
  def change
    add_reference :category_budgets, :plan_proposal, foreign_key: true, null: true
    add_reference :obligations, :plan_proposal, foreign_key: true, null: true
    add_reference :goals, :plan_proposal, foreign_key: true, null: true
  end
end
