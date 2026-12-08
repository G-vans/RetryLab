require "test_helper"

class ExecutionAttemptTest < ActiveSupport::TestCase
  test "requires a positive attempt number" do
    item = work_items(:successful_task)
    attempt = item.execution_attempts.new(
      attempt_number: 0,
      status: :running,
      started_at: Time.current
    )

    assert_not attempt.valid?
    assert_includes attempt.errors.attribute_names, :attempt_number
  end

  test "requires a start time" do
    item = work_items(:successful_task)
    attempt = item.execution_attempts.new(
      attempt_number: 1,
      status: :running,
      started_at: nil
    )

    assert_not attempt.valid?
    assert_includes attempt.errors.attribute_names, :started_at
  end

  test "records history against a work item" do
    item = work_items(:successful_task)

    attempt = item.execution_attempts.create!(
      attempt_number: 1,
      status: :running,
      started_at: Time.current
    )

    assert_equal item, attempt.work_item
    assert attempt.running?
  end
end
