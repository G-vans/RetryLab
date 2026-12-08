require "test_helper"

class ProcessWorkItemJobTest < ActiveJob::TestCase
  test "successful task completes on first attempt" do
    item = work_items(:successful_task)

    assert_difference -> { item.execution_attempts.count }, 1 do
      ProcessWorkItemJob.perform_now(item.id)
    end

    item.reload

    assert item.succeeded?
    assert_equal 1, item.attempts_count
    assert_nil item.lease_expires_at

    attempt = item.execution_attempts.last

    assert attempt.succeeded?
    assert_not_nil attempt.finished_at
  end

  test "temporary failure schedules another attempt through the outbox" do
    item = work_items(:fail_once_task)

    ProcessWorkItemJob.perform_now(item.id)

    item.reload

    assert item.retry_scheduled?
    assert_equal 1, item.attempts_count
    assert_equal 1, item.execution_attempts.count

    assert_enqueued_with(
      job: ProcessWorkItemJob,
      args: [item.id]
    )
  end

  test "temporary failure eventually succeeds" do
    item = work_items(:fail_once_task)

    ProcessWorkItemJob.perform_now(item.id)
    ProcessWorkItemJob.perform_now(item.id)

    item.reload

    assert item.succeeded?
    assert_equal 2, item.attempts_count
    assert_equal 2, item.execution_attempts.count
  end

  test "permanent failure reaches dead letter state after retries" do
    item = work_items(:always_fail_task)

    ProcessWorkItemJob.perform_now(item.id)

    item.reload

    assert item.retry_scheduled?

    ProcessWorkItemJob.perform_now(item.id)

    item.reload

    assert item.dead_lettered?
    assert_equal 2, item.attempts_count
    assert_equal 2, item.execution_attempts.count

    assert item.execution_attempts.all?(&:failed?)
  end

  test "non-retryable failure is dead-lettered immediately" do
    item = WorkItem.create!(
      name: "Permanent failure",
      failure_mode: :permanent,
      max_attempts: 5
    )

    ProcessWorkItemJob.perform_now(item.id)
    item.reload

    assert item.dead_lettered?
    assert_equal 1, item.attempts_count
    assert_no_enqueued_jobs
  end

  test "ambiguous outcomes are not retried automatically" do
    item = WorkItem.create!(
      name: "Ambiguous payment-like result",
      failure_mode: :ambiguous,
      max_attempts: 5
    )

    ProcessWorkItemJob.perform_now(item.id)
    item.reload

    assert item.unknown?
    assert_equal 1, item.attempts_count
    assert_no_enqueued_jobs
  end

  test "unexpected errors are recorded as unknown rather than retried" do
    item = work_items(:successful_task)
    original = DemoTaskProcessor.method(:call)

    DemoTaskProcessor.define_singleton_method(:call) do |_work_item|
      raise "kernel panic"
    end

    ProcessWorkItemJob.perform_now(item.id)
    item.reload

    assert item.unknown?
    assert_match(/kernel panic/, item.last_error)
    assert_no_enqueued_jobs
  ensure
    DemoTaskProcessor.define_singleton_method(:call, original)
  end

  test "duplicate execution does not process an already completed task" do
    item = work_items(:successful_task)

    ProcessWorkItemJob.perform_now(item.id)

    assert_no_difference -> { item.execution_attempts.count } do
      ProcessWorkItemJob.perform_now(item.id)
    end
  end
end
