require "test_helper"

class WorkItems::RecoverStaleTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "fails the running attempt and schedules a retry when the lease expires" do
    item = work_items(:successful_task)
    item.update!(
      status: :processing,
      attempts_count: 1,
      max_attempts: 3,
      lease_expires_at: 1.minute.ago
    )
    item.execution_attempts.create!(
      attempt_number: 1,
      status: :running,
      started_at: 1.minute.ago
    )

    WorkItems::RecoverStale.call
    item.reload

    assert item.retry_scheduled?
    assert item.execution_attempts.last.failed?
    assert_match(/lease expired/i, item.last_error)
    assert_enqueued_with(job: ProcessWorkItemJob, args: [item.id])
  end

  test "dead-letters a stale task that has no remaining attempts" do
    item = work_items(:always_fail_task)
    item.update!(
      status: :processing,
      attempts_count: 2,
      max_attempts: 2,
      lease_expires_at: 1.minute.ago
    )
    item.execution_attempts.create!(
      attempt_number: 1,
      status: :running,
      started_at: 1.minute.ago
    )

    WorkItems::RecoverStale.call
    item.reload

    assert item.dead_lettered?
    assert_no_enqueued_jobs
  end

  test "does not recover a task whose lease is still valid" do
    item = work_items(:successful_task)
    item.update!(
      status: :processing,
      attempts_count: 1,
      lease_expires_at: 1.minute.from_now
    )
    item.execution_attempts.create!(
      attempt_number: 1,
      status: :running,
      started_at: Time.current
    )

    WorkItems::RecoverStale.call
    item.reload

    assert item.processing?
    assert item.execution_attempts.last.running?
  end
end
