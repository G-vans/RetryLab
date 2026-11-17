
class PaymentTransaction < ApplicationRecord

  has_many :payment_attempts, dependent: :restrict_with_error

  enum :status, {
    pending: "pending",
    processing: "processing",
    succeeded: "succeeded",
    failed: "failed",
    unknown: "unknown"
  }

  before_validation :generate_idempotency_key, on: :create

  validates :amount_minor_units,
            numericality: {
              only_integer: true,
              greater_than: 0
            }

  validates :currency,
            presence: true,
            format: { with: /\A[A-Z]{3}\z/ }

  validates :status, presence: true
  validates :provider, presence: true

  validates :idempotency_key,
            presence: true,
            uniqueness: true

  validates :provider_reference,
            uniqueness: { scope: :provider },
            allow_blank: true

  scope :recent, -> { order(created_at: :desc) }

  private

  def generate_idempotency_key
    self.idempotency_key ||= SecureRandom.uuid
  end
end
