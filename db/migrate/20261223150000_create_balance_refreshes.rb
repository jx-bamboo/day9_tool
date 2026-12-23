class CreateBalanceRefreshes < ActiveRecord::Migration[8.1]
  def change
    create_table :balance_refreshes do |t|
      t.references :user, null: false, foreign_key: true
      t.string :address_type, null: false
      t.integer :total_count, null: false, default: 0
      t.integer :done_count, null: false, default: 0
      t.integer :failed_count, null: false, default: 0
      t.integer :web_count, null: false, default: 0
      t.integer :api_count, null: false, default: 0
      t.integer :status, null: false, default: 0
      t.text :error_message
      t.json :address_ids
      t.json :failures
      t.datetime :started_at
      t.datetime :finished_at
      t.timestamps
    end

    add_index :balance_refreshes, :status
  end
end
