require "test_helper"

class WorkItems::SubmitTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "creates a work item and an outbox message" do
    result = nil

    assert_difference -> { WorkItem.count } => 1,
                      -> { OutboxMessage.count } => 1 do
      result = WorkItems::Submit.new(
        name: "Queued from submit",
        failure_mode: "succeed",
        max_attempts: 3
      ).call
    end

    assert result.persisted?
    assert_not result.duplicate
    assert result.work_item.idempotency_key.present?
  end

  test "returns the existing task when the idempotency key is reused" do
    first = WorkItems::Submit.new(
      name: "Original",
      failure_mode: "succeed",
      max_attempts: 3,
      idempotency_key: "shared-operation-key"
    ).call

    assert_no_difference -> { WorkItem.count } do
      second = WorkItems::Submit.new(
        name: "Duplicate submit",
        failure_mode: "always_fail",
        max_attempts: 1,
        idempotency_key: "shared-operation-key"
      ).call

      assert second.duplicate
      assert_equal first.work_item.id, second.work_item.id
      assert_equal "Original", second.work_item.name
    end
  end

  test "returns validation errors without writing an outbox row" do
    assert_no_difference -> { OutboxMessage.count } do
      result = WorkItems::Submit.new(name: "", max_attempts: 3).call

      assert_not result.persisted?
      assert result.work_item.errors[:name].any?
    end
  end
end
