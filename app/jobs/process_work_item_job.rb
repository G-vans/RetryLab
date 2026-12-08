class ProcessWorkItemJob < ApplicationJob
  queue_as :default

  def perform(work_item_id)
    work_item = WorkItem.find_by(id: work_item_id)
    return unless work_item

    claim = WorkItems::Claim.call(work_item)
    return unless claim

    work_item = claim.work_item
    attempt = claim.attempt
    execution_started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    WorkItemLease.heartbeat!(work_item)
    DemoTaskProcessor.call(work_item.reload)

    WorkItems::Complete.call(
      work_item: work_item,
      attempt: attempt,
      duration_ms: elapsed_milliseconds(execution_started_at)
    )
  rescue ProcessingErrors::Retryable => error
    record_failure(work_item, attempt, error, execution_started_at, policy: :retryable)
  rescue ProcessingErrors::Permanent => error
    record_failure(work_item, attempt, error, execution_started_at, policy: :permanent)
  rescue ProcessingErrors::Ambiguous, StandardError => error
    raise unless attempt

    WorkItems::MarkUnknown.call(
      work_item: work_item,
      attempt: attempt,
      error: error,
      duration_ms: elapsed_milliseconds(execution_started_at)
    )
  end

  private

  def record_failure(work_item, attempt, error, execution_started_at, policy:)
    WorkItems::HandleFailure.call(
      work_item: work_item,
      attempt: attempt,
      error: error,
      duration_ms: elapsed_milliseconds(execution_started_at),
      policy: policy
    )
    OutboxDispatcher.call
  end

  def elapsed_milliseconds(started_at)
    return nil unless started_at

    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at
    (elapsed * 1_000).round
  end
end
