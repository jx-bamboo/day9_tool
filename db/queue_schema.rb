# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_23_160000) do
  create_table "address_generations", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "address_type", null: false
    t.integer "count", null: false
    t.integer "generated_count", default: 0, null: false
    t.integer "status", default: 0, null: false
    t.text "error_message"
    t.datetime "started_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["status"], name: "index_address_generations_on_status"
    t.index ["user_id"], name: "index_address_generations_on_user_id"
  end

  create_table "audit_logs", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "action"
    t.string "auditable_type"
    t.integer "auditable_id"
    t.string "ip_address"
    t.json "metadata"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["auditable_type", "auditable_id"], name: "index_audit_logs_on_auditable"
    t.index ["user_id"], name: "index_audit_logs_on_user_id"
  end

  create_table "balance_refreshes", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "address_type", null: false
    t.integer "total_count", default: 0, null: false
    t.integer "done_count", default: 0, null: false
    t.integer "failed_count", default: 0, null: false
    t.integer "web_count", default: 0, null: false
    t.integer "api_count", default: 0, null: false
    t.integer "status", default: 0, null: false
    t.text "error_message"
    t.json "address_ids"
    t.json "failures"
    t.datetime "started_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "etherscan_count", default: 0, null: false
    t.index ["status"], name: "index_balance_refreshes_on_status"
    t.index ["user_id"], name: "index_balance_refreshes_on_user_id"
  end

  create_table "consolidations", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "batch_id", null: false
    t.string "address_record_type", null: false
    t.integer "address_record_id", null: false
    t.integer "token_id", null: false
    t.string "destination_address", null: false
    t.decimal "amount"
    t.integer "status", default: 0, null: false
    t.string "tx_hash"
    t.text "error_message"
    t.datetime "broadcasted_at"
    t.datetime "confirmed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["address_record_type", "address_record_id"], name: "index_consolidations_on_address_record"
    t.index ["batch_id"], name: "index_consolidations_on_batch_id"
    t.index ["status"], name: "index_consolidations_on_status"
    t.index ["token_id"], name: "index_consolidations_on_token_id"
    t.index ["user_id"], name: "index_consolidations_on_user_id"
  end

  create_table "from_addresses", force: :cascade do |t|
    t.string "address"
    t.text "keystore"
    t.string "label"
    t.string "status"
    t.decimal "bnb_balance"
    t.json "token_balances"
    t.datetime "balance_checked_at"
    t.datetime "last_used_at"
    t.datetime "deleted_at"
    t.integer "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["address"], name: "index_from_addresses_on_address", unique: true
    t.index ["keystore"], name: "index_from_addresses_on_keystore", unique: true
    t.index ["user_id"], name: "index_from_addresses_on_user_id"
  end

  create_table "keystore_backups", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "address_type", null: false
    t.integer "total_count", default: 0, null: false
    t.integer "done_count", default: 0, null: false
    t.integer "status", default: 0, null: false
    t.text "error_message"
    t.text "csv_data"
    t.string "filename"
    t.datetime "expires_at"
    t.datetime "downloaded_at"
    t.datetime "started_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["status"], name: "index_keystore_backups_on_status"
    t.index ["user_id"], name: "index_keystore_backups_on_user_id"
  end

  create_table "solid_queue_batch_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "batch_id", null: false
    t.datetime "created_at", null: false
    t.index ["batch_id"], name: "index_solid_queue_batch_executions_on_batch_id"
    t.index ["job_id"], name: "index_solid_queue_batch_executions_on_job_id", unique: true
  end

  create_table "solid_queue_batches", force: :cascade do |t|
    t.string "active_job_batch_id"
    t.string "description"
    t.text "on_finish"
    t.text "on_success"
    t.text "on_failure"
    t.text "metadata"
    t.integer "total_jobs", default: 0, null: false
    t.integer "completed_jobs", default: 0, null: false
    t.integer "failed_jobs", default: 0, null: false
    t.datetime "enqueued_at"
    t.datetime "finished_at"
    t.datetime "failed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_batch_id"], name: "index_solid_queue_batches_on_active_job_batch_id", unique: true
    t.index ["finished_at"], name: "index_solid_queue_batches_on_finished_at"
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.string "concurrency_key", null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.text "error"
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "queue_name", null: false
    t.string "class_name", null: false
    t.text "arguments"
    t.integer "priority", default: 0, null: false
    t.string "active_job_id"
    t.datetime "scheduled_at"
    t.datetime "finished_at"
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "batch_id"
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["batch_id"], name: "index_solid_queue_jobs_on_batch_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.string "queue_name", null: false
    t.datetime "created_at", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.bigint "supervisor_id"
    t.integer "pid", null: false
    t.string "hostname"
    t.text "metadata"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "task_key", null: false
    t.datetime "run_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.string "key", null: false
    t.string "schedule", null: false
    t.string "command", limit: 2048
    t.string "class_name"
    t.text "arguments"
    t.string "queue_name"
    t.integer "priority", default: 0
    t.boolean "static", default: true, null: false
    t.text "description"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.bigint "job_id", null: false
    t.string "queue_name", null: false
    t.integer "priority", default: 0, null: false
    t.datetime "scheduled_at", null: false
    t.datetime "created_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.string "key", null: false
    t.integer "value", default: 1, null: false
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "to_addresses", force: :cascade do |t|
    t.string "address"
    t.text "keystore"
    t.string "label"
    t.string "status"
    t.decimal "bnb_balance"
    t.json "token_balances"
    t.datetime "balance_checked_at"
    t.datetime "last_used_at"
    t.datetime "deleted_at"
    t.integer "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "hidden", default: false, null: false
    t.index ["address"], name: "index_to_addresses_on_address", unique: true
    t.index ["hidden"], name: "index_to_addresses_on_hidden"
    t.index ["keystore"], name: "index_to_addresses_on_keystore", unique: true
    t.index ["user_id"], name: "index_to_addresses_on_user_id"
  end

  create_table "tokens", force: :cascade do |t|
    t.string "name"
    t.string "symbol"
    t.string "contract_address", null: false
    t.integer "status"
    t.integer "decimals", default: 18, null: false
    t.integer "token_type", default: 1, null: false
    t.integer "chain_id", default: 56, null: false
    t.text "abi"
    t.datetime "deleted_at"
    t.integer "user_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["contract_address"], name: "index_tokens_on_contract_address", unique: true
    t.index ["deleted_at"], name: "index_tokens_on_deleted_at"
    t.index ["user_id"], name: "index_tokens_on_user_id"
  end

  create_table "trades", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "batch_id", null: false
    t.string "address_record_type", null: false
    t.integer "address_record_id", null: false
    t.integer "token_id", null: false
    t.integer "side", default: 0, null: false
    t.integer "amount_mode", default: 0, null: false
    t.decimal "amount", null: false
    t.integer "status", default: 0, null: false
    t.string "tx_hash"
    t.string "approve_tx_hash"
    t.text "error_message"
    t.datetime "broadcasted_at"
    t.datetime "confirmed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["address_record_type", "address_record_id"], name: "index_trades_on_address_record"
    t.index ["batch_id"], name: "index_trades_on_batch_id"
    t.index ["status"], name: "index_trades_on_status"
    t.index ["token_id"], name: "index_trades_on_token_id"
    t.index ["user_id"], name: "index_trades_on_user_id"
  end

  create_table "transfers", force: :cascade do |t|
    t.integer "from_address_id", null: false
    t.integer "to_address_id", null: false
    t.integer "token_id", null: false
    t.string "batch_id"
    t.string "tx_hash"
    t.decimal "amount"
    t.integer "status"
    t.text "error_message"
    t.datetime "broadcasted_at"
    t.datetime "confirmed_at"
    t.integer "user_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["batch_id"], name: "index_transfers_on_batch_id"
    t.index ["from_address_id"], name: "index_transfers_on_from_address_id"
    t.index ["status"], name: "index_transfers_on_status"
    t.index ["to_address_id"], name: "index_transfers_on_to_address_id"
    t.index ["token_id"], name: "index_transfers_on_token_id"
    t.index ["tx_hash"], name: "index_transfers_on_tx_hash"
    t.index ["user_id"], name: "index_transfers_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.string "reset_password_token"
    t.datetime "reset_password_sent_at"
    t.datetime "remember_created_at"
    t.integer "sign_in_count", default: 0, null: false
    t.datetime "current_sign_in_at"
    t.datetime "last_sign_in_at"
    t.string "current_sign_in_ip"
    t.string "last_sign_in_ip"
    t.string "confirmation_token"
    t.datetime "confirmed_at"
    t.datetime "confirmation_sent_at"
    t.string "unconfirmed_email"
    t.integer "failed_attempts", default: 0, null: false
    t.string "unlock_token"
    t.datetime "locked_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["confirmation_token"], name: "index_users_on_confirmation_token", unique: true
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
    t.index ["unlock_token"], name: "index_users_on_unlock_token", unique: true
  end

  add_foreign_key "address_generations", "users"
  add_foreign_key "audit_logs", "users"
  add_foreign_key "balance_refreshes", "users"
  add_foreign_key "consolidations", "tokens"
  add_foreign_key "consolidations", "users"
  add_foreign_key "from_addresses", "users"
  add_foreign_key "keystore_backups", "users"
  add_foreign_key "solid_queue_batch_executions", "solid_queue_batches", column: "batch_id", on_delete: :cascade
  add_foreign_key "solid_queue_batch_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "to_addresses", "users"
  add_foreign_key "tokens", "users"
  add_foreign_key "trades", "tokens"
  add_foreign_key "trades", "users"
  add_foreign_key "transfers", "from_addresses"
  add_foreign_key "transfers", "to_addresses"
  add_foreign_key "transfers", "tokens"
  add_foreign_key "transfers", "users"
end
