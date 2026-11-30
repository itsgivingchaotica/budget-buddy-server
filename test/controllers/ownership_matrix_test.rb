# frozen_string_literal: true

require "test_helper"

# S3: the shared ownership matrix. The caller is users(:one) (default test
# token); every row targets users(:two)'s data, or tries to inject it, and must
# get the expected status and change nothing.
#
# Every new resource (DM-2 accounts, T1/I2 transactions, OB1, G1, ...) adds
# its rows to ROWS.
class OwnershipMatrixTest < ActionDispatch::IntegrationTest
  # name => [http_method, path (instance_exec'd), params, expected_status]
  ROWS = {
    # --- users (S2) -----------------------------------------------------------
    "users#show other"           => [:get,    -> { api_v1_user_url(users(:two)) }, nil, :not_found],
    "users#update other"         => [:patch,  -> { api_v1_user_url(users(:two)) }, { user: { first_name: "X" } }, :not_found],
    "users#destroy other"        => [:delete, -> { api_v1_user_url(users(:two)) }, nil, :not_found],
    "users#show_by_email other"  => [:get,    -> { show_by_email_api_v1_users_url(email: users(:two).email) }, nil, :not_found],

    # --- budgets (S3-L) ---------------------------------------------------------
    "budgets#show other"         => [:get,    -> { api_v1_budget_url(budgets(:two)) }, nil, :not_found],
    "budgets#update other"       => [:patch,  -> { api_v1_budget_url(budgets(:two)) }, { budget: { name: "X" } }, :not_found],
    "budgets#destroy other"      => [:delete, -> { api_v1_budget_url(budgets(:two)) }, nil, :not_found],

    # --- entries (S3-L) ---------------------------------------------------------
    "entries#show other"         => [:get,    -> { api_v1_entry_url(entries(:two)) }, nil, :not_found],
    "entries#update other"       => [:patch,  -> { api_v1_entry_url(entries(:two)) }, { entry: { amount: 1 } }, :not_found],
    "entries#destroy other"      => [:delete, -> { api_v1_entry_url(entries(:two)) }, nil, :not_found],
    "entries#create in other's budget" =>
                                    [:post,   -> { api_v1_entries_url }, -> { { entry: { budget_id: budgets(:two).id, amount: 1 } } }, :not_found],
    "entries#update moving own entry into other's budget" =>
                                    [:patch,  -> { api_v1_entry_url(entries(:one)) }, -> { { entry: { budget_id: budgets(:two).id } } }, :not_found],
    "entries#create with other's tag" =>
                                    [:post,   -> { api_v1_entries_url }, -> { { entry: { budget_id: budgets(:one).id, amount: 1, tag_ids: [tags(:two).id] } } }, :unprocessable_entity],
    "entries#create with unknown category" =>
                                    [:post,   -> { api_v1_entries_url }, -> { { entry: { budget_id: budgets(:one).id, amount: 1, category_id: 0 } } }, :unprocessable_entity],
    "entries#by_budget for other's budget" =>
                                    [:get,    -> { entries_by_budget_with_default_categories_api_v1_entries_url(budget_id: budgets(:two).id, category_id: categories(:expense).id) }, nil, :not_found],

    # --- tags (S3-L) ----------------------------------------------------------
    "tags#show other"            => [:get,    -> { api_v1_tag_url(tags(:two)) }, nil, :not_found],
    "tags#update other"          => [:patch,  -> { api_v1_tag_url(tags(:two)) }, { tag: { name: "X" } }, :not_found],
    "tags#destroy other"         => [:delete, -> { api_v1_tag_url(tags(:two)) }, nil, :not_found],

    # --- accounts (DM-2) ---------------------------------------------------------
    "accounts#show other"        => [:get,    -> { api_v1_account_url(accounts(:two_checking)) }, nil, :not_found],
    "accounts#update other"      => [:patch,  -> { api_v1_account_url(accounts(:two_checking)) }, { account: { name: "X" } }, :not_found],
    "accounts#destroy other"     => [:delete, -> { api_v1_account_url(accounts(:two_checking)) }, nil, :not_found],

    # --- imports and transactions (I2) -------------------------------------------
    "imports#create into other's account" =>
                                    [:post,   -> { api_v1_account_imports_url(accounts(:two_checking)) }, nil, :not_found],
    "transactions#correction_preview for other's row" =>
                                    [:get,    -> { correction_preview_api_v1_transaction_url(transactions(:two_coffee), category: "groceries") }, nil, :not_found],
    "transactions#index by coach for other's account" =>
                                    [:get,    -> { api_v1_transactions_url(account_id: accounts(:two_checking).id, source: "ai") }, nil, :not_found],
    "transactions#index for other's account" =>
                                    [:get,    -> { api_v1_transactions_url(account_id: accounts(:two_checking).id) }, nil, :not_found],
    "transactions#index for other's import" =>
                                    [:get,    -> { api_v1_transactions_url(import_id: imports(:two_nov).id) }, nil, :not_found],
    "transactions#update other"  => [:patch,  -> { api_v1_transaction_url(transactions(:two_coffee)) }, { transaction: { category: nil } }, :not_found],
    "transactions#destroy other" => [:delete, -> { api_v1_transaction_url(transactions(:two_coffee)) }, nil, :not_found],
    "transactions#update with unknown category" =>
                                    [:patch,  -> { api_v1_transaction_url(transactions(:one_coffee)) }, { transaction: { category: "no-such-slug" } }, :unprocessable_entity],

    # --- category budgets (DM-3): no ids; budgets are always the caller's ---------
    "category_budgets#update unknown category" =>
                                    [:put,    -> { api_v1_category_budget_url("no-such-category") }, { amount: "1" }, :unprocessable_entity],

    # --- bills (OB1) ------------------------------------------------------------------
    "obligations#show other"     => [:get,    -> { api_v1_obligation_url(obligations(:two_rent)) }, nil, :not_found],
    "obligations#update other"   => [:patch,  -> { api_v1_obligation_url(obligations(:two_rent)) }, { amount: "1" }, :not_found],
    "obligations#archive other"  => [:post,   -> { archive_api_v1_obligation_url(obligations(:two_rent)) }, nil, :not_found],
    "obligations#pay other"      => [:post,   -> { payments_api_v1_obligation_url(obligations(:two_rent)) }, { due_on: "2026-02-01" }, :not_found],
    "obligations#unpay other"    => [:delete, -> { payment_api_v1_obligation_url(obligations(:two_rent), due_on: "2026-01-01") }, nil, :not_found],
    "obligations#create paid from other's account" =>
                                    [:post,   -> { api_v1_obligations_url }, -> { { name: "X", amount: "1", category: "legacy-expense", first_due_on: "2026-12-01", account_id: accounts(:two_checking).id } }, :not_found],
    "obligations#create unknown category" =>
                                    [:post,   -> { api_v1_obligations_url }, { name: "X", amount: "1", category: "no-such-category", first_due_on: "2026-12-01" }, :unprocessable_entity],

    # --- plan proposals (PL1) -------------------------------------------------------------
    "plan_proposals#update other" => [:patch, -> { api_v1_plan_proposal_url(plan_proposals(:two_draft)) }, { budgets: [] }, :not_found],
    "plan_proposals#approve other" => [:post, -> { approve_api_v1_plan_proposal_url(plan_proposals(:two_draft)) }, nil, :not_found],

    # --- coach (AS1): no ids in the request; tools run as the caller (no AI in tests → 503) ---
    "coach#messages with another user's id injected" =>
                                    [:post,   -> { api_v1_coach_messages_url }, -> { { user_id: users(:two).id, messages: [{ role: "user", content: "hi" }] } }, :service_unavailable],

    # --- goals (G1) ---------------------------------------------------------------------
    "goals#show other"           => [:get,    -> { api_v1_goal_url(goals(:two_trip)) }, nil, :not_found],
    "goals#update other"         => [:patch,  -> { api_v1_goal_url(goals(:two_trip)) }, { name: "X" }, :not_found],
    "goals#contribute to other"  => [:post,   -> { contributions_api_v1_goal_url(goals(:two_trip)) }, { amount: "1" }, :not_found],
    "goals#undo other's contribution" =>
                                    [:delete, -> { contribution_api_v1_goal_url(goals(:two_trip), contribution_id: goal_contributions(:two_trip_first).id) }, nil, :not_found],

    # --- analytics (AN2) and the budget context: no ids; always the caller's -------------
    "analytics#summary unknown category" =>
                                    [:get,    -> { api_v1_analytics_summary_url(from: "2026-11-01", to: "2026-11-02", category: "no-such-category") }, nil, :unprocessable_entity],
    "category_budgets#context unknown category" =>
                                    [:get,    -> { context_api_v1_category_budget_url("no-such-category") }, nil, :unprocessable_entity],

    # --- category corrections (C2b) ---------------------------------------------------
    "category_corrections#undo other" =>
                                    [:post,   -> { undo_api_v1_category_correction_url(category_corrections(:two_fix)) }, nil, :not_found],

    # --- transfer links (TR1) ------------------------------------------------------
    "transfer_links#confirm other" =>
                                    [:post,   -> { confirm_api_v1_transfer_link_url(transfer_links(:two_pair)) }, nil, :not_found],
    "transfer_links#reject other" =>
                                    [:post,   -> { reject_api_v1_transfer_link_url(transfer_links(:two_pair)) }, nil, :not_found],
    "transfer_links#destroy other" =>
                                    [:delete, -> { api_v1_transfer_link_url(transfer_links(:two_pair)) }, nil, :not_found],

    # --- categories: global, read-only (S3-L) -----------------------------------
    "categories#create"          => [:post,   -> { api_v1_categories_url }, { category: { name: "X" } }, :forbidden],
    "categories#update"          => [:patch,  -> { api_v1_category_url(categories(:expense)) }, { category: { name: "X" } }, :forbidden],
    "categories#destroy"         => [:delete, -> { api_v1_category_url(categories(:expense)) }, nil, :forbidden]
  }.freeze

  # A fingerprint of everything the rows could touch.
  def snapshot
    [User, Budget, Entry, Tag, Category, Account, Import, Transaction, MerchantRule, TransferLink, CategoryCorrection, CategoryBudget, Obligation, ObligationPayment, Goal, GoalContribution, PlanProposal].to_h do |model|
      [model.name, model.order(:id).map { |r| r.attributes.except("updated_at") }]
    end.merge("EntriesTags" => Entry.order(:id).map { |e| e.tag_ids.sort })
  end

  ROWS.each do |name, (verb, path, params, status)|
    test "#{name} -> #{status} and changes nothing" do
      before = snapshot
      body = params.respond_to?(:call) ? instance_exec(&params) : params
      public_send(verb, instance_exec(&path), params: body, headers: auth_headers, as: :json)

      assert_response status
      assert_equal before, snapshot
    end
  end

  # --- lists never include other users' records --------------------------------

  test "index endpoints list only the caller's records" do
    get api_v1_budgets_url, headers: auth_headers, as: :json
    assert_equal [budgets(:one).id], response.parsed_body.map { |b| b["id"] }

    get api_v1_entries_url, headers: auth_headers, as: :json
    assert_equal [entries(:one).id], response.parsed_body.map { |e| e["id"] }

    get api_v1_tags_url, headers: auth_headers, as: :json
    assert_not_includes response.parsed_body.map { |t| t["id"] }, tags(:two).id

    get api_v1_users_url, headers: auth_headers, as: :json
    assert_equal [users(:one).id], response.parsed_body.map { |u| u["id"] }

    get api_v1_accounts_url(include_archived: true), headers: auth_headers, as: :json
    assert_equal [accounts(:one_checking).id], response.parsed_body.map { |a| a["id"] }

    get api_v1_transactions_url, headers: auth_headers, as: :json
    assert_equal [transactions(:one_coffee).id], response.parsed_body["transactions"].map { |t| t["id"] }

    get api_v1_transfer_links_url(status: "suggested"), headers: auth_headers, as: :json
    assert_equal [], response.parsed_body["transfer_links"]

    get api_v1_obligations_url, headers: auth_headers, as: :json
    assert_equal [], response.parsed_body["obligations"]

    get due_api_v1_obligations_url(from: "2026-01-01", to: "2026-12-31"), headers: auth_headers, as: :json
    assert_equal [], response.parsed_body["items"]

    get api_v1_goals_url(status: "all"), headers: auth_headers, as: :json
    assert_equal [], response.parsed_body["goals"]

    get api_v1_plan_proposals_current_url, headers: auth_headers, as: :json
    assert_nil response.parsed_body["plan_proposal"], "another user's draft is never the caller's current plan"

    get review_groups_api_v1_transactions_url, headers: auth_headers, as: :json
    assert_not_includes response.parsed_body["groups"].flat_map { |g| g["accounts"].map { |a| a["id"] } }, accounts(:two_checking).id
  end

  # --- injected owner ids are ignored ---------------------------------------------

  test "an injected user_id on budget create is ignored" do
    post api_v1_budgets_url, params: { budget: { name: "Mine", user_id: users(:two).id } }, headers: auth_headers, as: :json

    assert_response :created
    assert_equal users(:one).id, Budget.find(response.parsed_body["id"]).user_id
  end

  test "the caller can still use their own budget, entries and tags" do
    post api_v1_entries_url,
         params: { entry: { budget_id: budgets(:one).id, amount: 5, tag_ids: [tags(:one).id, tags(:global).id] } },
         headers: auth_headers, as: :json
    assert_response :created
    assert_equal [tags(:one).id, tags(:global).id].sort, response.parsed_body["tags"].map { |t| t["id"] }.sort

    get entries_by_budget_with_default_categories_api_v1_entries_url(budget_id: budgets(:one).id, category_id: categories(:expense).id),
        headers: auth_headers, as: :json
    assert_response :success
    assert_equal 1, response.parsed_body.size
  end

  test "a valid token without a provisioned user gets 403 on every scoped resource" do
    headers = auth_headers("sub" => "kp_not_provisioned")
    [api_v1_budgets_url, api_v1_entries_url, api_v1_tags_url, api_v1_users_url, api_v1_accounts_url,
     api_v1_transactions_url, api_v1_transfer_links_url, api_v1_category_budgets_url, api_v1_obligations_url, api_v1_goals_url,
     api_v1_analytics_budget_vs_actual_url, context_api_v1_category_budget_url("groceries"), api_v1_outlook_week_url,
     api_v1_onboarding_url].each do |url|
      get url, headers: headers, as: :json
      assert_response :forbidden, url
    end
  end

  test "categories stay readable" do
    get api_v1_categories_url, headers: auth_headers, as: :json
    assert_response :success
    get default_api_v1_categories_url, headers: auth_headers, as: :json
    assert_equal [categories(:expense).id], response.parsed_body.map { |c| c["id"] }
  end
end
