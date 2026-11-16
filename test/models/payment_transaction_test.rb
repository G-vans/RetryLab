
require "test_helper"

class PaymentTransactionTest < ActiveSupport::TestCase
  test "generates an idempotency key when created" do
    transaction = PaymentTransaction.create!(
      amount_minor_units: 150_000,
      currency: "KES",
      provider: "mpesa"
    )

    assert_not_nil transaction.idempotency_key
  end

  test "accepts a valid payment transaction" do
    transaction = PaymentTransaction.new(
      amount_minor_units: 150_000,
      currency: "KES",
      provider: "mpesa"
    )

    assert transaction.valid?
  end

  test "rejects zero or negative amounts" do
    transaction = PaymentTransaction.new(
      amount_minor_units: 0,
      currency: "KES",
      provider: "mpesa"
    )

    assert_not transaction.valid?
    assert_includes transaction.errors[:amount_minor_units], "must be greater than 0"
  end

  test "rejects invalid currency codes" do
    transaction = PaymentTransaction.new(
      amount_minor_units: 150_000,
      currency: "kes",
      provider: "mpesa"
    )

    assert_not transaction.valid?
    assert transaction.errors[:currency].any?
  end

  test "defaults to pending status" do
    transaction = PaymentTransaction.new(
      amount_minor_units: 150_000,
      currency: "KES",
      provider: "mpesa"
    )

    assert transaction.pending?
  end

  test "does not replace an existing idempotency key" do
    key = SecureRandom.uuid

    transaction = PaymentTransaction.create!(
      amount_minor_units: 150_000,
      currency: "KES",
      provider: "mpesa",
      idempotency_key: key
    )

    assert_equal key, transaction.idempotency_key
  end
end
