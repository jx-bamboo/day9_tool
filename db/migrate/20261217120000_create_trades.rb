class CreateTrades < ActiveRecord::Migration[8.1]
  def change
    create_table :trades do |t|
      t.references :user, null: false, foreign_key: true
      t.string :batch_id, null: false
      t.references :address_record, polymorphic: true, null: false
      t.references :token, null: false, foreign_key: true
      t.integer :side, null: false, default: 0
      t.integer :amount_mode, null: false, default: 0
      t.decimal :amount, null: false
      t.integer :status, null: false, default: 0
      t.string :tx_hash
      t.string :approve_tx_hash
      t.text :error_message
      t.datetime :broadcasted_at
      t.datetime :confirmed_at
      t.timestamps
    end

    add_index :trades, :batch_id
    add_index :trades, :status
  end
end
