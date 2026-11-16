
class CreatePaymentTransactions < ActiveRecord::Migration[8.1]
  def change
    create_table :payment_transactions do |t|
      t.integer :amount_minor_units, null: false
      t.string :currency, null: false

      t.string :status, null: false, default: "pending"
      t.string :provider, null: false

      t.string :provider_reference
      t.string :idempotency_key, null: false

      t.text :description

      t.string :failure_code
      t.text :failure_message

      t.datetime :requested_at
      t.datetime :completed_at

      t.timestamps
    end

    add_index :payment_transactions,
              :idempotency_key,
              unique: true

    add_index :payment_transactions,
              [:provider, :provider_reference],
              unique: true

    add_index :payment_transactions, :status

    add_check_constraint :payment_transactions,
                         "amount_minor_units > 0",
                         name: "payment_transactions_positive_amount"

    add_check_constraint :payment_transactions,
                         "char_length(currency) = 3",
                         name: "payment_transactions_currency_length"

    add_check_constraint :payment_transactions,
                         "status IN ('pending', 'processing', 'succeeded', 'failed', 'unknown')",
                         name: "payment_transactions_valid_status"
  end
end
