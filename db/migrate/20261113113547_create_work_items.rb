class CreateWorkItems < ActiveRecord::Migration[8.1]
  def change
    create_table :work_items do |t|
      t.string :name
      t.text :payload
      t.string :status
      t.string :failure_mode
      t.integer :attempts_count
      t.integer :max_attempts
      t.datetime :next_run_at
      t.text :last_error
      t.string :idempotency_key
      t.datetime :started_at
      t.datetime :completed_at

      t.timestamps
    end
  end
end
