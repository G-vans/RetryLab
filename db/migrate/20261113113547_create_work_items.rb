class CreateWorkItems < ActiveRecord::Migration[8.1]
  def change
    create_table :work_items do |t|
      t.string :name, null: false
      t.text :payload

      t.string :status, null: false, default: "queued"
      t.string :failure_mode, null: false, default: "succeed"

      t.integer :attempts_count, null: false, default: 0
      t.integer :max_attempts, null: false, default: 3

      t.datetime :next_run_at
      t.text :last_error

      t.string :idempotency_key, null: false

      t.datetime :started_at
      t.datetime :completed_at

      t.timestamps
    end

    add_index :work_items, :idempotency_key, unique: true
    add_index :work_items, :status
    add_index :work_items, :next_run_at
  end
end
