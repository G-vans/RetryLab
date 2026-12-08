require "test_helper"

class ManualWorkItemRetryTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "queues a new cycle for a dead-lettered task and keeps history" do
    item = work_items(:always_fail_task)
    item.update!(status: :dead_lettered, attempts_count: 2)
    item.execution_attempts.create!(
      attempt_number: 1,
      status: :failed,
      started_at: Time.current,
      finished_at: Time.current
    )

    assert ManualWorkItemRetry.call(item.reload)
    item.reload

    assert item.queued?
    assert_equal 0, item.attempts_count
    assert_equal 1, item.execution_attempts.count
    assert_enqueued_with(job: ProcessWorkItemJob, args: [item.id])
  end

  test "queues a new cycle for an unknown task" do
    item = work_items(:successful_task)
    item.update!(status: :unknown)

    assert ManualWorkItemRetry.call(item.reload)
    assert item.reload.queued?
  end

  test "rejects tasks that are not retryable" do
    item = work_items(:successful_task)
    item.update!(status: :succeeded)

    assert_not ManualWorkItemRetry.call(item)
    assert_no_enqueued_jobs
  end
end
