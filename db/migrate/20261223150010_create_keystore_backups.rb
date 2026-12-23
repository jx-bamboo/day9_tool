class CreateKeystoreBackups < ActiveRecord::Migration[8.1]
  def change
    create_table :keystore_backups do |t|
      t.references :user, null: false, foreign_key: true
      t.string :address_type, null: false
      t.integer :total_count, null: false, default: 0
      t.integer :done_count, null: false, default: 0
      t.integer :status, null: false, default: 0
      t.text :error_message
      t.text :csv_data
      t.string :filename
      t.datetime :expires_at
      t.datetime :downloaded_at
      t.datetime :started_at
      t.datetime :finished_at
      t.timestamps
    end

    add_index :keystore_backups, :status
  end
end
