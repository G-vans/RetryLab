class CreateOutboxMessages < ActiveRecord::Migration[8.1]
  def change
    create_table :outbox_messages do |t|
      t.string :job_class, null: false
      t.jsonb :job_arguments, null: false, default: []
      t.datetime :run_at, null: false
      t.string :status, null: false, default: "pending"
      t.datetime :published_at
      t.text :last_error

      t.timestamps
    end

    add_index :outbox_messages, [:status, :run_at]
  end
end
