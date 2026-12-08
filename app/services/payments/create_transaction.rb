
module Payments
  class CreateTransaction
    def initialize(amount_minor_units:, currency:, provider:)
      @amount_minor_units = amount_minor_units
      @currency = currency
      @provider = provider
    end

    def call
      PaymentTransaction.create!(
        amount_minor_units: @amount_minor_units,
        currency: @currency,
        provider: @provider,
        status: "pending",
        idempotency_key: SecureRandom.uuid,
        requested_at: Time.current
      )
    end
  end
end
