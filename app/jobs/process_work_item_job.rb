class ProcessWorkItemJob < ApplicationJob
  queue_as :default

  def perform(work_item_id)
    work_item = WorkItem.find_by(id: work_item_id)

    return unless work_item

    attempt = nil
    should_process = false

    work_item.with_lock do
      unless work_item.terminal? || work_item.processing?
        work_item.update!(
          status: :processing,
          attempts_count: work_item.attempts_count + 1,
          started_at: Time.current,
          next_run_at: nil
        )

        attempt_number =
          work_item.execution_attempts.maximum(:attempt_number).to_i + 1

        attempt = work_item.execution_attempts.create!(
          attempt_number: attempt_number,
          status: :running,
          started_at: Time.current
        )

        should_process = true
      end
    end

    return unless should_process

    execution_started_at = Process.clock_gettime(
      Process::CLOCK_MONOTONIC
    )

    DemoTaskProcessor.call(work_item.reload)

    duration_ms = elapsed_milliseconds(execution_started_at)

    attempt.update!(
      status: :succeeded,
      finished_at: Time.current,
      duration_ms: duration_ms
    )

    work_item.update!(
      status: :succeeded,
      completed_at: Time.current,
      next_run_at: nil,
      last_error: nil
    )

  rescue StandardError => error
    raise unless attempt

    duration_ms = elapsed_milliseconds(execution_started_at)

    attempt.update!(
      status: :failed,
      finished_at: Time.current,
      error_class: error.class.name,
      error_message: error.message.to_s.truncate(5_000),
      duration_ms: duration_ms
    )

    work_item.reload

    if work_item.attempts_count < work_item.max_attempts
      schedule_retry(work_item, error)
    else
      mark_dead_lettered(work_item, error)
    end
  end

  private

  def elapsed_milliseconds(started_at)
    return nil unless started_at

    elapsed = Process.clock_gettime(
      Process::CLOCK_MONOTONIC
    ) - started_at

    (elapsed * 1_000).round
  end

  def schedule_retry(work_item, error)
    delay = RetryPolicy.delay_for(work_item.attempts_count)

    retry_at = Time.current + delay

    work_item.update!(
      status: :retry_scheduled,
      next_run_at: retry_at,
      last_error: error.message.to_s.truncate(5_000)
    )

    self.class
        .set(wait: delay)
        .perform_later(work_item.id)
  end

  def mark_dead_lettered(work_item, error)
    work_item.update!(
      status: :dead_lettered,
      completed_at: Time.current,
      next_run_at: nil,
      last_error: error.message.to_s.truncate(5_000)
    )
  end
end
