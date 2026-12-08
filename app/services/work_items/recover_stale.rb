module WorkItems
  class RecoverStale
    def self.call
      WorkItem
        .processing
        .where("lease_expires_at IS NULL OR lease_expires_at <= ?", Time.current)
        .find_each do |work_item|
          recover(work_item)
        end

      OutboxDispatcher.call
    end

    def self.recover(work_item)
      work_item.reload
      return unless WorkItemLease.expired?(work_item)

      attempt = work_item.execution_attempts.running.order(:attempt_number).last
      error = ProcessingErrors::StaleLease.new(
        "Processing lease expired; the original worker is assumed dead"
      )

      WorkItems::HandleFailure.call(
        work_item: work_item,
        attempt: attempt,
        error: error,
        policy: :retryable
      )
    end
    private_class_method :recover
  end
end
