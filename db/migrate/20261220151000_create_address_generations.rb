class CreateAddressGenerations < ActiveRecord::Migration[8.1]
  def change
    create_table :address_generations do |t|
      t.references :user, null: false, foreign_key: true
      t.string :address_type, null: false
      t.integer :count, null: false
      t.integer :generated_count, null: false, default: 0
      t.integer :status, null: false, default: 0
      t.text :error_message
      t.datetime :started_at
      t.datetime :finished_at
      t.timestamps
    end

    add_index :address_generations, :status
  end
end
