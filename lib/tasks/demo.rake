# DEMO-G (demo data generator).
#
#   bin/rails demo:generate[dir]   write the synthetic CSVs + golden.csv (default tmp/demo)
#   bin/rails demo:seed            import them for the demo user through the real pipeline
#   bin/rails demo:reset [USER_EMAIL=…]   a true first run: accounts, imports, plan data and onboarding answers gone
#
# DS1 (demo and cost safety, D-047), production as well as development, only
# for the user named by DEMO_USER_ID and flagged demo (Demo::Account.designated!):
#   bin/rails demo:reset                   (with DEMO_USER_ID set) the demo account back to a true first run
#   bin/rails demo:seed                    (with DEMO_USER_ID set) synthetic demo data ending today
#   bin/rails demo:nightly                 both; run by bb-demo-reset.timer at 4:00 AM New York time
#   bin/rails "demo:provision[kp_…]"       creates the demo account's row and prints its DEMO_USER_ID
# USER_EMAIL stays development-only.
#   bin/rails demo:seed USER_EMAIL=you@example.com
#   bin/rails "demo:home_state[normal]" [USER_EMAIL=…]   no_plan | normal | over, for Home screenshots
#   bin/rails "demo:onboarding_state[interview]" [USER_EMAIL=…]   accounts | interview | merchants | plan, no answers
#   bin/rails demo:sample_plan [USER_EMAIL=…]   a stand-in plan (budgets, bills, a goal) for checking Home/Plan
#   bin/rails demo:figures_audit [USER_EMAIL=…]   Q1: Home, Plan and the coach agree on every figure (fails and lists differences)
#   bin/rails "demo:coach_ask[question]" [USER_EMAIL=…]   AS1: ask the coach one question (one or more real Claude calls)
#   bin/rails demo:plan_draft [USER_EMAIL=…]    PL1: build a coach draft through the real pipeline (one Claude call,
#                                  or the fallback) and print its figures and text, for the tone review
#                                  ...or into an existing (signed-in) user, so the app shows them
#
# SEED and END_ON (YYYY-MM-DD) change the data; the defaults are fixed, so
# the files are byte-identical every time. Development and test only.
namespace :demo do
  def demo_generator
    Demo::Generator.new(seed: Integer(ENV.fetch("SEED", Demo::Generator::DEFAULT_SEED)),
                        end_on: ENV["END_ON"] ? Date.iso8601(ENV["END_ON"]) : Demo::Generator::DEFAULT_END_ON)
  end

  def refuse_outside_dev!
    abort "demo tasks run only in development or test" unless Rails.env.development? || Rails.env.test?
  end

  desc "Write the synthetic demo CSVs and the golden set"
  task :generate, [:dir] => :environment do |_t, args|
    refuse_outside_dev!
    dir = demo_generator.write(args[:dir] || Rails.root.join("tmp/demo").to_s)
    puts "Wrote demo files to #{dir}"
  end

  desc "Take the demo user (or a USER_EMAIL demo account) back to a true first run: accounts, imports, plan data and onboarding answers (development only)"
  task reset: :environment do
    kind, target = Demo::Account.target!("reset", env: Rails.env, email: ENV["USER_EMAIL"], demo_user_id: ENV["DEMO_USER_ID"],
                                         error: Demo::Reset::Refused)
    if kind == :designated
      puts "Deleted for the demo account ##{target.id}: #{Demo::Reset.wipe!(target)}"
    else
      counts = Demo::Reset.call(email: target)
      puts "Deleted for #{target == Demo::Reset::DEMO_EMAIL ? 'the demo user' : 'USER_EMAIL'}: #{counts}"
    end
  rescue Demo::Reset::Refused => e
    abort e.message
  end

  desc "Import the demo data for the demo user (or USER_EMAIL) through the real import pipeline"
  task seed: :environment do
    kind, target = Demo::Account.target!("seed", env: Rails.env, email: ENV["USER_EMAIL"], demo_user_id: ENV["DEMO_USER_ID"])
    user, generator =
      if kind == :designated
        # The demo account's data ends today, so Home and "this week" look lived in.
        [target, Demo::Generator.new(end_on: ENV["END_ON"] ? Date.iso8601(ENV["END_ON"]) : UserClock.today(target))]
      else
        [Demo::Account.seed_user!(email: ENV["USER_EMAIL"], env: Rails.env), demo_generator]
      end
    Demo::Seeder.call(user:, generator:, log: ->(line) { puts line })
    puts "Demo data loaded for user ##{user.id}."
  rescue Demo::Account::Refused => e
    abort e.message
  end

  desc "DS1: reset the demo account (DEMO_USER_ID, flagged demo) and import fresh synthetic data ending today"
  task nightly: :environment do
    result = Demo::Nightly.call(demo_user_id: ENV["DEMO_USER_ID"])
    puts "Demo account ##{result[:user_id]}: deleted #{result[:deleted].values.sum} rows, imported #{result[:inserted]} transactions"
  rescue Demo::Account::Refused => e
    abort "demo:nightly refused: #{e.message}"
  end

  desc "DS1: create the demo account's row for a Kinde user who has never signed in, and print its DEMO_USER_ID"
  task :provision, [:kinde_id] => :environment do |_t, args|
    user = Demo::Account.provision!(kinde_id: args[:kinde_id])
    puts "The demo account is user ##{user.id}. Store DEMO_USER_ID=#{user.id} in Parameter Store."
  rescue Demo::Account::Refused => e
    abort "demo:provision refused: #{e.message}"
  end

  desc "Put the demo user (or USER_EMAIL) into a Home state for screenshots: no_plan, normal or over (development only)"
  task :home_state, [:state] => :environment do |_t, args|
    email = ENV["USER_EMAIL"].presence || Demo::Reset::DEMO_EMAIL
    puts "Home state for #{email == Demo::Reset::DEMO_EMAIL ? 'the demo user' : 'USER_EMAIL'}: #{Demo::HomeState.call(state: args[:state].to_s, email:)}"
  rescue Demo::HomeState::Refused => e
    abort e.message
  end

  desc "Put the demo user's (or USER_EMAIL's) onboarding at a step with no answers: accounts, interview, merchants or plan (development only)"
  task :onboarding_state, [:step] => :environment do |_t, args|
    email = ENV["USER_EMAIL"].presence || Demo::Reset::DEMO_EMAIL
    puts "Onboarding: #{Demo::OnboardingState.call(step: args[:step].to_s, email:)}"
  rescue Demo::OnboardingState::Refused => e
    abort e.message
  end

  desc "Add a stand-in plan (budgets, two bills, a goal) for the demo user or USER_EMAIL, to check Home and Plan (development only)"
  task sample_plan: :environment do
    email = ENV["USER_EMAIL"].presence || Demo::Reset::DEMO_EMAIL
    Demo::Account.check!("sample_plan", email:, env: Rails.env)
    user = User.find_by_email_ci(email) || abort("No user with that email. Sign in once in the app (or run demo:seed) first.")
    puts "Added for user ##{user.id}: #{Demo::SamplePlan.call(user:)}"
  rescue Demo::SamplePlan::Refused, Demo::Account::Refused => e
    abort e.message
  end

  desc "PL1: build a coach draft plan for the demo user (or USER_EMAIL) and print it (development only; one real Claude call)"
  task plan_draft: :environment do
    abort "demo:plan_draft runs only in development (this is #{Rails.env})" unless Rails.env.development?
    email = ENV["USER_EMAIL"].presence || Demo::Reset::DEMO_EMAIL
    user = User.find_by_email_ci(email) || abort("No user with that email. Sign in once in the app (or run demo:seed) first.")
    abort "Answer the onboarding questions first (demo:onboarding_state[interview], then the app)." if user.financial_profile&.answers.blank?

    p = PlanDrafter.call(user).payload
    puts "Draft (#{PlanProposal.where(user:).order(:id).last.source}), built from #{p['months']} months, appetite #{p['appetite']}"
    puts "Intro: #{p['intro']}"
    p["categories"].each do |c|
      puts format("  %-18s usual $%9s → %-7s $%9s  %s", c["name"], c["usual"], c["option"], c["amount"], c["reason"])
    end
    p["bills"].each { |b| puts format("  bill  %-18s $%9s a month%s", b["name"], b["monthly"], b["from_spending"] ? " (from your spending)" : "") }
    p["goals"].each { |g| puts format("  goal  %-18s $%9s a month", g["name"].presence || g["kind"], g["monthly_commitment"]) }
    puts "Income $#{p.dig('income', 'monthly')} (#{p.dig('income', 'label')}) · committed $#{p.dig('committed', 'total')} · " \
         "room $#{p['room']} · everyday $#{p['everyday_total']} · #{p['fits'] ? 'fits' : "over by $#{p['gap']}"}"
  end

  desc "AS1: ask the coach one question as the demo user (or USER_EMAIL) and print the reply, sources and figure check (development only; real Claude calls)"
  task :coach_ask, [:question] => :environment do |_t, args|
    abort "demo:coach_ask runs only in development (this is #{Rails.env})" unless Rails.env.development?
    abort "Give a question: bin/rails \"demo:coach_ask[How much can I still spend this week?]\"" if args[:question].blank?
    email = ENV["USER_EMAIL"].presence || Demo::Reset::DEMO_EMAIL
    user = User.find_by_email_ci(email) || abort("No user with that email. Sign in once in the app (or run demo:seed) first.")

    reply = Coach::Conversation.call(user, messages: [{ "role" => "user", "content" => args[:question] }])
    puts "Coach: #{reply.reply}"
    reply.sources.each { |s| puts "  based on: #{s[:label]}" }
    puts "  figure check: #{reply.figure_check}"
  end

  desc "Q1: check that Home, Plan and the coach show the same figures for the demo user (or a USER_EMAIL demo account)"
  task figures_audit: :environment do
    email = ENV["USER_EMAIL"].presence || Demo::Reset::DEMO_EMAIL
    Demo::Account.check!("figures_audit", email:, env: Rails.env)
    user = User.find_by_email_ci(email) || abort("No user with that email. Sign in once in the app (or run demo:seed) first.")
    checks = Demo::FiguresAudit.call(user)
    puts Demo::FiguresAudit.report(checks)
    abort "Figures differ (see DIFF lines)." unless checks.all?(&:ok?)
  rescue Demo::Account::Refused => e
    abort e.message
  end
end
