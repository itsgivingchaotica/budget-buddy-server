require "test_helper"
require "zip"
require "rake"
require "minitest/mock"

# PRIV1 (privacy basics): export holds exactly one user's rows; delete removes
# all of them and leaves every other user's rows unchanged. Synthetic users only.
class UserDataTest < ActiveSupport::TestCase
  self.use_transactional_tests = true

  setup do
    Rails.application.load_seed
    # Both users get imported data, plan data and AI rows, on top of the fixtures.
    [users(:one), users(:two)].each do |u|
      Demo::Seeder.call(user: u)
      Demo::SamplePlan.call(user: u, env: "development")
      u.merchant_rules.create!(merchant_key: "ZQX#{u.id}", category: Category.active_list.first)
      AiBudget.record!(u, :assistant, input_tokens: 10, output_tokens: 5)
    end
    @user = users(:one)
    @other = users(:two)
    @other.accounts.first.update!(name: "Other Person's Checking")
    # A legacy tag link with no user_id: it belongs to @user only through the entry's budget.
    entry = Entry.joins(:budget).where(budgets: { user_id: @user.id }).first
    conn.execute("INSERT INTO entries_tags (entry_id, tag_id, user_id, budget_id) VALUES (#{entry.id}, #{Tag.first.id}, NULL, NULL)")
  end

  def conn = ActiveRecord::Base.connection

  # Count and checksum of every row NOT belonging to @user, per table.
  def everyone_else
    UserData::OWNED.to_h do |table, where|
      sql = "SELECT count(*), md5(coalesce(string_agg(t::text, '|' ORDER BY t::text), '')) " \
            "FROM #{conn.quote_table_name(table)} t WHERE NOT coalesce((#{where}), false)"
      [table, conn.select_rows(UserData.sanitize(sql, @user)).first]
    end.merge("categories" => conn.select_value("SELECT md5(string_agg(t::text, '|' ORDER BY t::text)) FROM categories t"))
  end

  def run_task(name, *args, env: {})
    Rails.application.load_tasks unless Rake::Task.task_defined?("user:export")
    old = env.keys.to_h { |k| [k, ENV[k]] }
    env.each { |k, v| ENV[k] = v }
    Rake::Task[name].reenable
    capture_io { Rake::Task[name].invoke(*args) }
  ensure
    old&.each { |k, v| ENV[k] = v }
  end

  test "every table is either owned (with its rows' rule) or shared" do
    assert_empty conn.tables - UserData::OWNED.keys - UserData::SHARED, "add the new table to UserData::OWNED or SHARED"
    assert_empty UserData::OWNED.keys & UserData::SHARED
  end

  test "the user has rows in nearly every table, so the tests below mean something" do
    counts = UserData.counts(@user)
    assert_empty %w[users accounts imports transactions goals obligations category_budgets merchant_rules ai_usage
                    financial_profiles budgets entries].select { |t| counts[t].zero? }
    assert_operator counts["transactions"], :>, 1_000
  end

  test "export: exactly that user's rows, in JSON and CSV, and nobody else's" do
    path = Rails.root.join("tmp/user_data_test.zip").to_s
    counts = UserData.export!(@user, path, now: Time.utc(2026, 12, 13, 9))
    assert_equal UserData.counts(@user), counts.slice(*UserData::OWNED.keys).merge(counts)
    assert_equal "600", format("%o", File.stat(path).mode & 0o777), "only the owner can read the file"

    Zip::File.open(path) do |zip|
      assert_equal (["README.txt", "data.json"] + UserData::OWNED.keys.sort.map { |t| "csv/#{t}.csv" }).sort, zip.entries.map(&:name).sort
      json = JSON.parse(zip.read("data.json"))
      assert_equal [@user.id, "2026-12-13T09:00:00Z"], json.values_at("user_id", "exported_at")
      UserData::OWNED.each_key do |table|
        assert_equal counts[table], json["tables"][table].size, "#{table}: JSON rows"
        assert_equal counts[table], CSV.parse(zip.read("csv/#{table}.csv"), headers: true).size, "#{table}: CSV rows"
      end
      assert_equal [@user.id], json["tables"]["users"].map { |r| r["id"] }
      assert_equal @user.accounts.pluck(:id).sort, json["tables"]["accounts"].map { |r| r["id"] }.sort
      assert_equal Transaction.where(account: @user.accounts).pluck(:id).sort, json["tables"]["transactions"].map { |r| r["id"] }.sort
      everything = zip.entries.map { |e| zip.read(e.name) }.join
      assert_not_includes everything, "Other Person's Checking"
      assert_not_includes everything, @other.email
      assert_not_includes everything, "ZQX#{@other.id}"
    end
  ensure
    FileUtils.rm_f(path)
  end

  test "delete: all of the user's rows go in one transaction; everyone else's are unchanged" do
    before = everyone_else
    entry_ids = Entry.joins(:budget).where(budgets: { user_id: @user.id }).pluck(:id)
    assert_operator entry_ids.size, :>, 0
    deleted = UserData.delete!(@user)
    assert_equal 0, conn.select_value("SELECT count(*) FROM entries_tags WHERE entry_id IN (#{entry_ids.join(',')})").to_i,
                 "no tag link left pointing at the user's entries (independent of UserData's own rules)"
    assert_operator deleted["transactions"], :>, 1_000
    assert_equal({}, UserData.counts(@user).select { |_, n| n.positive? })
    assert_not User.exists?(@user.id)
    assert_equal before, everyone_else
  end

  test "delete refuses the demo account, and rolls back if anything is left" do
    @user.update!(demo: true)
    assert_raises(UserData::Refused) { UserData.delete!(@user) }
    @user.update!(demo: false)

    before = UserData.counts(@user)
    UserData.stub(:counts, ->(_) { { "goals" => 1 } }) do
      err = assert_raises(UserData::Refused) { UserData.delete!(@user) }
      assert_match(/rows left after delete in goals; nothing deleted/, err.message)
    end
    assert_equal before, UserData.counts(@user), "the transaction rolled back"
  end

  test "user ids: digits only, and the user must exist" do
    ["", "abc", "0", "1 OR 1=1", "-1", "#{@user.id}abc", "#{@user.id}.0"].each do |id|
      err = assert_raises(UserData::Refused, id) { UserData.user!(id) }
      assert_equal "give a user id (digits only)", err.message, id
    end
    assert_raises(UserData::Refused) { UserData.user!("999999") }
    assert_equal @user, UserData.user!(" #{@user.id} ")
  end

  test "user:delete is a dry run unless CONFIRM is the same id; output has counts, never data" do
    before = UserData.counts(@user)
    out, = run_task("user:delete", @user.id.to_s)
    assert_match(/Dry run for user ##{@user.id}: would delete #{before.values.sum} rows/, out)
    assert_match(/Nothing deleted\. To delete, run again with CONFIRM=#{@user.id}\./, out)
    out, = run_task("user:delete", @user.id.to_s, env: { "CONFIRM" => @other.id.to_s })
    assert_match(/Dry run/, out, "CONFIRM for another user doesn't delete this one")
    assert_equal before, UserData.counts(@user)

    others = everyone_else
    out, = run_task("user:delete", @user.id.to_s, env: { "CONFIRM" => @user.id.to_s })
    assert_match(/Deleted user ##{@user.id}: #{before.values.sum} rows in one transaction; none left\. Backups keep them until they expire \(up to 37 days\)\./, out)
    assert_equal others, everyone_else
    assert_not_includes out, @user.email.to_s
  end

  test "user:export writes the file and prints only counts and the path" do
    path = Rails.root.join("tmp/user_task_test.zip").to_s
    out, = run_task("user:export", @user.id.to_s, env: { "OUT" => path })
    assert_match(%r{\AExport for user ##{@user.id}: \d+ rows in \d+ tables, written to #{Regexp.escape(path)}\n\z}, out)
    assert File.size?(path)
  ensure
    FileUtils.rm_f(path)
  end

  test "the tasks abort with a reason for a bad id" do
    Rails.application.load_tasks unless Rake::Task.task_defined?("user:export")
    %w[user:export user:delete].each do |task|
      Rake::Task[task].reenable
      _, err = capture_io { assert_raises(SystemExit) { Rake::Task[task].invoke("nope") } }
      assert_match(/#{task} refused: give a user id/, err)
    end
  end
end
