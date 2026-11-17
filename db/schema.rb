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

ActiveRecord::Schema[8.1].define(version: 2026_11_16_124903) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "execution_attempts", force: :cascade do |t|
    t.bigint "work_item_id", null: false
    t.integer "attempt_number", null: false
    t.string "status", default: "running", null: false
    t.datetime "started_at", null: false
    t.datetime "finished_at"
    t.string "error_class"
    t.text "error_message"
    t.integer "duration_ms"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["work_item_id", "attempt_number"], name: "index_execution_attempts_on_work_item_id_and_attempt_number", unique: true
    t.index ["work_item_id"], name: "index_execution_attempts_on_work_item_id"
  end

  create_table "payment_attempts", force: :cascade do |t|
    t.bigint "payment_transaction_id", null: false
    t.integer "attempt_number", null: false
    t.string "provider", null: false
    t.string "status", default: "initiated", null: false
    t.string "provider_request_id"
    t.string "provider_reference"
    t.string "error_code"
    t.text "error_message"
    t.datetime "started_at"
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["payment_transaction_id", "attempt_number"], name: "index_payment_attempts_on_transaction_and_number", unique: true
    t.index ["payment_transaction_id"], name: "index_payment_attempts_on_payment_transaction_id"
  end

  create_table "payment_transactions", force: :cascade do |t|
    t.integer "amount_minor_units", null: false
    t.string "currency", null: false
    t.string "status", default: "pending", null: false
    t.string "provider", null: false
    t.string "provider_reference"
    t.string "idempotency_key", null: false
    t.text "description"
    t.string "failure_code"
    t.text "failure_message"
    t.datetime "requested_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["idempotency_key"], name: "index_payment_transactions_on_idempotency_key", unique: true
    t.index ["provider", "provider_reference"], name: "index_payment_transactions_on_provider_and_provider_reference", unique: true
    t.index ["status"], name: "index_payment_transactions_on_status"
    t.check_constraint "amount_minor_units > 0", name: "payment_transactions_positive_amount"
    t.check_constraint "char_length(currency::text) = 3", name: "payment_transactions_currency_length"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'processing'::character varying, 'succeeded'::character varying, 'failed'::character varying, 'unknown'::character varying]::text[])", name: "payment_transactions_valid_status"
  end

  create_table "work_items", force: :cascade do |t|
    t.string "name", null: false
    t.text "payload"
    t.string "status", default: "queued", null: false
    t.string "failure_mode", default: "succeed", null: false
    t.integer "attempts_count", default: 0, null: false
    t.integer "max_attempts", default: 3, null: false
    t.datetime "next_run_at"
    t.text "last_error"
    t.string "idempotency_key", null: false
    t.datetime "started_at"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["idempotency_key"], name: "index_work_items_on_idempotency_key", unique: true
    t.index ["next_run_at"], name: "index_work_items_on_next_run_at"
    t.index ["status"], name: "index_work_items_on_status"
  end

  add_foreign_key "execution_attempts", "work_items"
  add_foreign_key "payment_attempts", "payment_transactions"
end
