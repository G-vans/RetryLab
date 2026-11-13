class CreateExecutionAttempts < ActiveRecord::Migration[8.1]
  def change
    create_table :execution_attempts do |t|
      t.references :work_item, null: false, foreign_key: true

      t.integer :attempt_number, null: false
      t.string :status, null: false, default: "running"

      t.datetime :started_at, null: false
      t.datetime :finished_at

      t.string :error_class
      t.text :error_message

      t.integer :duration_ms

      t.timestamps
    end

    add_index :execution_attempts,
              [:work_item_id, :attempt_number],
              unique: true
  end
end
