class CreatePaymentAttempts < ActiveRecord::Migration[8.1]
  def change
    create_table :payment_attempts do |t|
      t.references :payment_transaction, null: false, foreign_key: true

      t.integer :attempt_number, null: false
      t.string :provider, null: false
      t.string :status, null: false, default: "initiated"

      t.string :provider_request_id
      t.string :provider_reference

      t.string :error_code
      t.text :error_message

      t.datetime :started_at
      t.datetime :finished_at

      t.timestamps
    end

    add_index :payment_attempts,
              [:payment_transaction_id, :attempt_number],
              unique: true,
              name: "index_payment_attempts_on_transaction_and_number"
  end
end
