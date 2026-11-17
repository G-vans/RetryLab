
class PaymentAttempt < ApplicationRecord
  belongs_to :payment_transaction

  enum :status, {
    initiated: "initiated",
    succeeded: "succeeded",
    failed: "failed",
    timed_out: "timed_out",
    unknown: "unknown"
  }

  validates :attempt_number,
            numericality: {
              only_integer: true,
              greater_than: 0
            }

  validates :attempt_number,
            uniqueness: { scope: :payment_transaction_id }

  validates :provider, presence: true
  validates :status, presence: true

  scope :recent, -> { order(created_at: :desc) }
end
