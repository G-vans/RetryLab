require "test_helper"

class ProcessWorkItemJobConcurrencyTest < ActiveJob::TestCase
  self.use_transactional_tests = false

  test "only one of two concurrent workers claims a task" do
    item = WorkItem.create!(
      name: "Concurrent claim",
      failure_mode: :succeed,
      max_attempts: 3,
      idempotency_key: "concurrent-claim-#{SecureRandom.uuid}"
    )

    errors = []
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ProcessWorkItemJob.perform_now(item.id)
        end
      rescue StandardError => error
        errors << error
      end
    end

    threads.each(&:join)

    assert_empty errors.map(&:message)
    item.reload
    assert item.succeeded?
    assert_equal 1, item.attempts_count
    assert_equal 1, item.execution_attempts.count
  ensure
    if item
      ExecutionAttempt.where(work_item_id: item.id).delete_all
      item.destroy
    end
  end
end
