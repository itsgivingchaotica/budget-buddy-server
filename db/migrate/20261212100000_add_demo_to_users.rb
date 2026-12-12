# DS1 (demo and cost safety, D-047): marks the one shared demo account. Only
# `bin/rails demo:provision` sets it; no API parameter can. The demo tasks act
# in production only on the user named by DEMO_USER_ID, and only if this flag
# is set too.
class AddDemoToUsers < ActiveRecord::Migration[7.1]
  def up
    add_column :users, :demo, :boolean, null: false, default: false
  end

  def down
    remove_column :users, :demo
  end
end
