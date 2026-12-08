class OutboxEnqueue
  def self.process_work_item(work_item_id, run_at: Time.current)
    OutboxMessage.create!(
      job_class: "ProcessWorkItemJob",
      job_arguments: [work_item_id],
      run_at: run_at,
      status: :pending
    )
  end
end
