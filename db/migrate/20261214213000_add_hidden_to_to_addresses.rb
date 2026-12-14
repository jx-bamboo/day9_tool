class AddHiddenToToAddresses < ActiveRecord::Migration[8.1]
  def change
    add_column :to_addresses, :hidden, :boolean, null: false, default: false
    add_index :to_addresses, :hidden
  end
end
