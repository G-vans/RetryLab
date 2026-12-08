module WorkItems
  class HandleFailure
    def self.call(work_item:, attempt:, error:, duration_ms: nil, policy: :retryable)
      ApplicationRecord.transaction do
        work_item.with_lock do
          return unless work_item.processing?

          if attempt
            attempt.update!(
              status: :failed,
              finished_at: Time.current,
              error_class: error.class.name,
              error_message: error.message.to_s.truncate(5_000),
              duration_ms: duration_ms
            )
          end

          if policy == :permanent || work_item.attempts_count >= work_item.max_attempts
            dead_letter(work_item, error)
          else
            schedule_retry(work_item, error)
          end
        end
      end
    end

    def self.schedule_retry(work_item, error)
      delay = RetryPolicy.delay_for(work_item.attempts_count)
      retry_at = Time.current + delay

      work_item.update!(
        status: :retry_scheduled,
        next_run_at: retry_at,
        last_error: error.message.to_s.truncate(5_000),
        lease_expires_at: nil
      )

      OutboxEnqueue.process_work_item(work_item.id, run_at: retry_at)
    end
    private_class_method :schedule_retry

    def self.dead_letter(work_item, error)
      work_item.update!(
        status: :dead_lettered,
        completed_at: Time.current,
        next_run_at: nil,
        last_error: error.message.to_s.truncate(5_000),
        lease_expires_at: nil
      )
    end
    private_class_method :dead_letter
  end
end
