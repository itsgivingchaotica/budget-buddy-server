module Demo
  # DS1 (demo and cost safety, D-047): the nightly demo reset. Takes the
  # designated demo account (DEMO_USER_ID, flagged demo) back to a true first
  # run, then imports synthetic demo data ending today through the real import
  # pipeline. Real data never: the files come from Demo::Generator.
  # Run by bb-demo-reset.timer at 4:00 AM New York time, after the backup.
  module Nightly
    module_function

    def call(demo_user_id:, today: nil, log: ->(_line) {})
      user = Account.designated!(demo_user_id:)
      deleted = Reset.wipe!(user)
      end_on = today || UserClock.today(user)
      imports = Seeder.call(user:, generator: Generator.new(end_on:), log:)
      { user_id: user.id, deleted:, inserted: imports.sum { |_file, import, _summary| import.inserted_count } }
    end
  end
end
