require "test_helper"

class WorkItemTest < ActiveSupport::TestCase
  test "requires a name" do
    item = WorkItem.new(name: nil)

    assert_not item.valid?
    assert_includes item.errors.attribute_names, :name
  end

  test "requires a positive maximum attempt count" do
    item = WorkItem.new(
      name: "Invalid task",
      max_attempts: 0
    )

    assert_not item.valid?
  end

  test "generates an idempotency key" do
    item = WorkItem.create!(
      name: "New task",
      max_attempts: 3
    )

    assert item.idempotency_key.present?
  end

  test "identifies dead lettered tasks as manually retryable" do
    item = work_items(:always_fail_task)

    item.update!(status: :dead_lettered)

    assert item.can_manually_retry?
  end

  test "identifies unknown tasks as manually retryable and terminal" do
    item = work_items(:successful_task)
    item.update!(status: :unknown)

    assert item.terminal?
    assert item.can_manually_retry?
  end
end
