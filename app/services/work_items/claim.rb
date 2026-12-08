module WorkItems
  class Claim
    Result = Struct.new(:work_item, :attempt, keyword_init: true)

    def self.call(work_item)
      attempt = nil

      work_item.with_lock do
        return nil if work_item.terminal? || work_item.processing?

        work_item.update!(
          status: :processing,
          attempts_count: work_item.attempts_count + 1,
          started_at: Time.current,
          next_run_at: nil,
          lease_expires_at: WorkItemLease.expires_at
        )

        attempt_number =
          work_item.execution_attempts.maximum(:attempt_number).to_i + 1

        attempt = work_item.execution_attempts.create!(
          attempt_number: attempt_number,
          status: :running,
          started_at: Time.current
        )
      end

      Result.new(work_item: work_item, attempt: attempt)
    end
  end
end
