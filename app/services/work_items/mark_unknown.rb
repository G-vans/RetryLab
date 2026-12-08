module WorkItems
  class MarkUnknown
    def self.call(work_item:, attempt:, error:, duration_ms: nil)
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

          work_item.update!(
            status: :unknown,
            next_run_at: nil,
            last_error: error.message.to_s.truncate(5_000),
            lease_expires_at: nil
          )
        end
      end
    end
  end
end
