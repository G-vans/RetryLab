class ManualWorkItemRetry
  def self.call(work_item)
    retry_allowed = false

    work_item.with_lock do
      if work_item.dead_lettered?
        work_item.update!(
          status: :queued,
          attempts_count: 0,
          next_run_at: nil,
          completed_at: nil,
          last_error: nil
        )

        retry_allowed = true
      end
    end

    return false unless retry_allowed

    ProcessWorkItemJob.perform_later(work_item.id)

    true
  end
end
