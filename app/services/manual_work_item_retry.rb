class ManualWorkItemRetry
  def self.call(work_item)
    retry_allowed = false

    ApplicationRecord.transaction do
      work_item.with_lock do
        if work_item.can_manually_retry?
          work_item.update!(
            status: :queued,
            attempts_count: 0,
            next_run_at: nil,
            completed_at: nil,
            last_error: nil,
            lease_expires_at: nil
          )
          OutboxEnqueue.process_work_item(work_item.id)
          retry_allowed = true
        end
      end
    end

    return false unless retry_allowed

    OutboxDispatcher.call
    true
  end
end
