class CreateConsolidations < ActiveRecord::Migration[8.1]
  def change
    create_table :consolidations do |t|
      t.references :user, null: false, foreign_key: true
      t.string :batch_id, null: false
      t.references :address_record, polymorphic: true, null: false
      t.references :token, null: false, foreign_key: true
      t.string :destination_address, null: false
      t.decimal :amount
      t.integer :status, null: false, default: 0
      t.string :tx_hash
      t.text :error_message
      t.datetime :broadcasted_at
      t.datetime :confirmed_at
      t.timestamps
    end

    add_index :consolidations, :batch_id
    add_index :consolidations, :status
  end
end
