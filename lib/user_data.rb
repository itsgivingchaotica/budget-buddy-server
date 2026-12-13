# PRIV1 (privacy basics): every row that belongs to one user, for the
# owner-run export and delete (`user:export`, `user:delete`, run through
# Session Manager). Shared reference data (categories, default tags) is never
# exported or deleted.
#
# OWNED lists every table with the SQL that picks one user's rows, in delete
# order: children before parents, so no foreign key is ever broken. The test
# fails when a new table isn't listed here or in SHARED.
module UserData
  class Refused < StandardError; end

  ENTRIES = "SELECT e.id FROM entries e JOIN budgets b ON b.id = e.budget_id WHERE b.user_id = :u".freeze
  ACCOUNTS = "SELECT id FROM accounts WHERE user_id = :u".freeze

  OWNED = {
    "transfer_links" => "user_id = :u",
    "category_corrections" => "user_id = :u",
    "entries_tags" => "user_id = :u OR budget_id IN (SELECT id FROM budgets WHERE user_id = :u) OR entry_id IN (#{ENTRIES})",
    "entries" => "budget_id IN (SELECT id FROM budgets WHERE user_id = :u)",
    "tags" => "user_id = :u",
    "budgets" => "user_id = :u",
    "goal_contributions" => "goal_id IN (SELECT id FROM goals WHERE user_id = :u)",
    "goals" => "user_id = :u",
    "obligation_payments" => "obligation_id IN (SELECT id FROM obligations WHERE user_id = :u)",
    "obligations" => "user_id = :u",
    "category_budgets" => "user_id = :u",
    "plan_proposals" => "user_id = :u",
    "transactions" => "account_id IN (#{ACCOUNTS})",
    "imports" => "account_id IN (#{ACCOUNTS})",
    "merchant_rules" => "user_id = :u",
    "accounts" => "user_id = :u",
    "ai_usage" => "user_id = :u",
    "financial_profiles" => "user_id = :u",
    "users" => "id = :u"
  }.freeze
  SHARED = %w[categories schema_migrations ar_internal_metadata].freeze # tags: only the user's own are in OWNED

  README = <<~TXT.freeze
    Budget Buddy: a copy of all your data

    data.json holds every table with your rows, and the csv/ folder holds the
    same rows, one file per table. Money is in dollars with 2 decimals;
    negative transaction amounts are money out. Coach chats aren't saved, so
    they aren't here. Categories are the app's shared list, so only their ids
    appear.
  TXT

  module_function

  def user!(id)
    id = id.to_s.strip
    raise Refused, "give a user id (digits only)" unless id.match?(/\A[1-9]\d{0,18}\z/)

    User.find_by(id:) or raise Refused, "no user ##{id}"
  end

  # Row counts per table, the dry run for delete! and a check for export.
  def counts(user)
    OWNED.to_h { |table, where| [table, scope_count(table, where, user)] }
  end

  # Every owned row, by table: { "accounts" => { columns: [...], rows: [[...], ...] }, ... }
  def rows(user)
    conn = ActiveRecord::Base.connection
    OWNED.keys.sort.to_h do |table|
      sql = "SELECT t.* FROM #{conn.quote_table_name(table)} t WHERE #{OWNED.fetch(table)} ORDER BY 1"
      result = conn.select_all(sanitize(sql, user))
      [table, { columns: result.columns, rows: result.rows }]
    end
  end

  # A zip with data.json, csv/<table>.csv and README.txt. Returns the counts.
  def export!(user, path, now: Time.current)
    require "csv"
    require "zip"
    data = rows(user)
    json = { exported_at: now.utc.iso8601, user_id: user.id,
             tables: data.transform_values { |t| t[:rows].map { |r| t[:columns].zip(r).to_h } } }
    File.open(path, "wb", 0o600) do |file|
      zip = Zip::OutputStream.write_buffer(StringIO.new) do |out|
        out.put_next_entry("README.txt")
        out.write(README)
        out.put_next_entry("data.json")
        out.write(JSON.pretty_generate(json))
        data.each do |table, t|
          out.put_next_entry("csv/#{table}.csv")
          out.write(CSV.generate { |csv| ([t[:columns]] + t[:rows]).each { |r| csv << r } })
        end
      end
      file.write(zip.string)
    end
    File.chmod(0o600, path) # also when the file was already there
    data.transform_values { |t| t[:rows].size }
  end

  # Deletes every owned row in one transaction, then checks none is left.
  # The demo account is refused: it belongs to demo:reset (DS1).
  def delete!(user)
    raise Refused, "user ##{user.id} is the demo account; use demo:reset" if user.demo?

    conn = ActiveRecord::Base.connection
    ActiveRecord::Base.transaction do
      deleted = OWNED.to_h do |table, where|
        [table, conn.delete(sanitize("DELETE FROM #{conn.quote_table_name(table)} t WHERE #{where}", user))]
      end
      left = counts(user).select { |_, n| n.positive? }
      raise Refused, "rows left after delete in #{left.keys.join(', ')}; nothing deleted" if left.any?

      deleted
    end
  end

  def scope_count(table, where, user)
    conn = ActiveRecord::Base.connection
    conn.select_value(sanitize("SELECT count(*) FROM #{conn.quote_table_name(table)} t WHERE #{where}", user)).to_i
  end

  def sanitize(sql, user) = ActiveRecord::Base.sanitize_sql([sql, { u: user.id }])
end
