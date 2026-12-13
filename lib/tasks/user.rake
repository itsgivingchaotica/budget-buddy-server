# PRIV1 (privacy basics): owner-run tasks for one user's data, run through
# Session Manager in production. They print counts and file paths only, never
# the data. Export to S3 goes through bin/user-export on the server.
require_relative "../user_data"

namespace :user do
  desc "PRIV1: write one user's data to a zip (OUT=path, default tmp/exports/), counts only on screen"
  task :export, [:id] => :environment do |_, args|
    user = UserData.user!(args[:id])
    out = ENV["OUT"].presence || Rails.root.join("tmp/exports/user-#{user.id}-#{Time.now.utc.strftime('%Y%m%dT%H%M%SZ')}.zip").to_s
    FileUtils.mkdir_p(File.dirname(out), mode: 0o700)
    counts = UserData.export!(user, out)
    puts "Export for user ##{user.id}: #{counts.values.sum} rows in #{counts.count { |_, n| n.positive? }} tables, written to #{out}"
  rescue UserData::Refused => e
    abort "user:export refused: #{e.message}"
  end

  desc "PRIV1: delete one user's data. Dry run (counts) unless CONFIRM=<the same id>"
  task :delete, [:id] => :environment do |_, args|
    user = UserData.user!(args[:id])
    counts = UserData.counts(user)
    unless ENV["CONFIRM"].to_s.strip == user.id.to_s
      puts "Dry run for user ##{user.id}: would delete #{counts.values.sum} rows"
      counts.select { |_, n| n.positive? }.each { |table, n| puts "  #{table}: #{n}" }
      puts "Nothing deleted. To delete, run again with CONFIRM=#{user.id}."
      next
    end
    deleted = UserData.delete!(user)
    puts "Deleted user ##{user.id}: #{deleted.values.sum} rows in one transaction; none left. Backups keep them until they expire (up to 37 days)."
  rescue UserData::Refused => e
    abort "user:delete refused: #{e.message}"
  end
end
