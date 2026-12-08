module WorkItems
  class Complete
    def self.call(work_item:, attempt:, duration_ms:)
      ApplicationRecord.transaction do
        work_item.with_lock do
          attempt.update!(
            status: :succeeded,
            finished_at: Time.current,
            duration_ms: duration_ms
          )

          work_item.update!(
            status: :succeeded,
            completed_at: Time.current,
            next_run_at: nil,
            last_error: nil,
            lease_expires_at: nil
          )
        end
      end
    end
  end
end
