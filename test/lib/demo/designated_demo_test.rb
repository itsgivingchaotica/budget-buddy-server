require "test_helper"
require "rake"

# DS1 (demo and cost safety, D-047): outside development, the demo tasks touch
# only the user named by DEMO_USER_ID and flagged demo, and never anyone else's
# rows. "Unchanged" is checked like the restore drill: per table, the row count
# and a checksum of every row not owned by the demo account.
class Demo::DesignatedDemoTest < ActiveSupport::TestCase
  # How to find the rows NOT owned by the demo account (:d), per table. Every
  # table must be listed, so a new table can't slip past this test.
  NOT_DEMO = {
    "users" => "t.id <> :d",
    "categories" => "TRUE",
    "imports" => "t.account_id NOT IN (SELECT id FROM accounts WHERE user_id = :d)",
    "transactions" => "t.account_id NOT IN (SELECT id FROM accounts WHERE user_id = :d)",
    "goal_contributions" => "t.goal_id NOT IN (SELECT id FROM goals WHERE user_id = :d)",
    "obligation_payments" => "t.obligation_id NOT IN (SELECT id FROM obligations WHERE user_id = :d)",
    "entries" => "t.budget_id NOT IN (SELECT id FROM budgets WHERE user_id = :d)"
  }.merge(%w[accounts ai_usage budgets category_budgets category_corrections entries_tags financial_profiles goals
             merchant_rules obligations plan_proposals tags transfer_links].index_with("t.user_id IS DISTINCT FROM :d")).freeze
  NOT_DATA = %w[schema_migrations ar_internal_metadata].freeze

  setup do
    Rails.application.load_seed
    @demo = Demo::Account.provision!(kinde_id: "kp_#{'d' * 32}")
    # Another user with a full set of imported data, plus plan and AI rows, so
    # "unchanged" covers more than the fixtures.
    Demo::Seeder.call(user: users(:two))
    users(:two).merchant_rules.create!(merchant_key: "ZQX", category: Category.active_list.first)
    AiBudget.record!(users(:one), :assistant, input_tokens: 10, output_tokens: 5)
  end

  def others
    conn = ActiveRecord::Base.connection
    assert_empty conn.tables - NOT_DEMO.keys - NOT_DATA, "add the new table to NOT_DEMO"
    NOT_DEMO.to_h do |table, where|
      sql = "SELECT count(*), md5(coalesce(string_agg(t::text, '|' ORDER BY t::text), '')) FROM #{conn.quote_table_name(table)} t WHERE #{where}"
      [table, conn.select_rows(ActiveRecord::Base.sanitize_sql([sql, { d: @demo.id }])).first]
    end
  end

  def demo_transactions = Transaction.where(account_id: @demo.accounts.select(:id)).count

  def run_task(name, env = {})
    Rails.application.load_tasks unless Rake::Task.task_defined?("demo:nightly")
    old = env.keys.to_h { |k| [k, ENV[k]] }
    env.each { |k, v| ENV[k] = v }
    capture_io { Rake::Task[name].execute }
  ensure
    old&.each { |k, v| ENV[k] = v }
  end

  test "the nightly reset replaces the demo account's data and leaves every other user's rows unchanged" do
    Demo::Nightly.call(demo_user_id: @demo.id.to_s, today: Date.new(2026, 12, 1))
    first = demo_transactions
    before = others
    assert_operator first, :>, 1_000
    assert_operator before["transactions"].first.to_i, :>, 1_000, "the other user has data to protect"

    result = Demo::Nightly.call(demo_user_id: @demo.id.to_s, today: Date.new(2026, 12, 12))
    assert_equal before, others
    assert_equal [first, first], [result[:deleted][:transactions], demo_transactions], "the old data went, the same amount came back"
    assert_equal Date.new(2026, 12, 12), Transaction.where(account_id: @demo.accounts.select(:id)).maximum(:posted_on), "data ends today"
  end

  test "demo:reset and demo:seed with DEMO_USER_ID act on the demo account only" do
    before = others
    out, = run_task("demo:seed", "DEMO_USER_ID" => @demo.id.to_s, "END_ON" => "2026-12-12")
    assert_match(/Demo data loaded for user ##{@demo.id}/, out)
    assert_operator demo_transactions, :>, 1_000
    out, = run_task("demo:reset", "DEMO_USER_ID" => @demo.id.to_s)
    assert_match(/Deleted for the demo account ##{@demo.id}/, out)
    assert_equal 0, demo_transactions
    assert_equal before, others
  end

  test "refused when DEMO_USER_ID and the demo flag disagree; nothing is deleted" do
    Demo::Nightly.call(demo_user_id: @demo.id.to_s, today: Date.new(2026, 12, 1))
    before = others
    demo_rows = demo_transactions
    {
      users(:two).id.to_s => /isn't flagged as the demo account/, # a real account named by mistake
      "" => /isn't set/, "abc" => /digits only/, "0" => /digits only/, "#{@demo.id} " => nil, "999999" => /names no user/
    }.each do |id, message|
      next assert_nothing_raised { Demo::Account.designated!(demo_user_id: id) } if message.nil?

      error = assert_raises(Demo::Account::Refused, id.inspect) { Demo::Nightly.call(demo_user_id: id) }
      assert_match message, error.message
    end
    users(:one).update_columns(demo: true) # two accounts flagged: refuse even the right ID
    assert_match(/another user is also flagged/, assert_raises(Demo::Account::Refused) { Demo::Nightly.call(demo_user_id: @demo.id.to_s) }.message)
    users(:one).update_columns(demo: false)
    @demo.update_columns(demo: false) # the ID is right but the flag is gone
    assert_raises(Demo::Account::Refused) { Demo::Nightly.call(demo_user_id: @demo.id.to_s) }
    assert_equal [before.except("users"), demo_rows], [others.except("users"), demo_transactions]
  end

  test "the rake tasks abort on a refusal and change nothing" do
    before = others
    %w[demo:nightly demo:reset demo:seed].each do |task|
      assert_raises(SystemExit, task) { run_task(task, "DEMO_USER_ID" => users(:two).id.to_s) }
    end
    assert_equal before, others
  end

  test "USER_EMAIL is refused in production, even for a demo-tagged login and with DEMO_USER_ID set" do
    %w[reset seed].each do |task|
      assert_raises(Demo::Account::Refused) do
        Demo::Account.target!(task, env: "production", email: "tester+bbtest@example.com", demo_user_id: @demo.id.to_s)
      end
      assert_raises(Demo::Account::Refused) { Demo::Account.target!(task, env: "production", email: nil, demo_user_id: nil) }
      assert_equal [:designated, @demo], Demo::Account.target!(task, env: "production", email: " ", demo_user_id: @demo.id.to_s)
      assert_equal [:email, "tester+bbtest@example.com"],
                   Demo::Account.target!(task, env: "development", email: "tester+bbtest@example.com", demo_user_id: @demo.id.to_s)
      assert_equal [:email, Demo::Reset::DEMO_EMAIL], Demo::Account.target!(task, env: "development", email: nil, demo_user_id: nil)
    end
  end

  test "demo:provision creates a flagged row once, and never flags an existing account" do
    assert @demo.demo?
    assert_equal ["Demo", "Reviewer", nil], [@demo.first_name, @demo.last_name, @demo.email]
    assert @demo.financial_profile
    assert_equal @demo, Demo::Account.provision!(kinde_id: " kp_#{'d' * 32}\n"), "running it again confirms the same account"
    users(:one).update_columns(kinde_id: "kp_#{'a' * 32}")
    assert_match(/isn't the demo account/, assert_raises(Demo::Account::Refused) { Demo::Account.provision!(kinde_id: "kp_#{'a' * 32}") }.message)
    assert_not users(:one).reload.demo?
    assert_match(/already the demo account/, assert_raises(Demo::Account::Refused) { Demo::Account.provision!(kinde_id: "kp_#{'b' * 32}") }.message)
    ["", "kp_short", "kp_#{'g' * 32}", "kp_#{'a' * 32}x", "email@example.com"].each do |bad|
      assert_raises(Demo::Account::Refused, bad.inspect) { Demo::Account.provision!(kinde_id: bad) }
    end
  end
end
