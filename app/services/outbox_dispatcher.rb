class OutboxDispatcher
  def self.call(limit: 100)
    OutboxMessage.due_or_ready.limit(limit).each do |message|
      dispatch(message)
    end
  end

  def self.dispatch(message)
    message.with_lock do
      return unless message.pending?

      wait = message.run_at - Time.current
      wait = 0 if wait.negative?

      message.job_class.constantize
             .set(wait: wait)
             .perform_later(*Array(message.job_arguments))

      message.update!(
        status: :published,
        published_at: Time.current,
        last_error: nil
      )
    end
  rescue StandardError => error
    message.update!(last_error: error.message.to_s.truncate(5_000))
  end
end
