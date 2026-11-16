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

    attempt = item.execution_attempts.last

    assert attempt.succeeded?
    assert_not_nil attempt.finished_at
  end

  test "temporary failure schedules another attempt" do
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

  test "permanent failure reaches dead letter state" do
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

  test "duplicate execution does not process an already completed task" do
    item = work_items(:successful_task)

    ProcessWorkItemJob.perform_now(item.id)

    assert_no_difference -> { item.execution_attempts.count } do
      ProcessWorkItemJob.perform_now(item.id)
    end
  end
end
