require "test_helper"

class OutboxDispatcherTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "publishes pending messages to Active Job" do
    item = work_items(:successful_task)
    message = OutboxEnqueue.process_work_item(item.id)

    assert_enqueued_with(job: ProcessWorkItemJob, args: [item.id]) do
      OutboxDispatcher.call
    end

    assert message.reload.published?
    assert_not_nil message.published_at
  end

  test "leaves the message pending when enqueue fails" do
    item = work_items(:successful_task)
    message = OutboxEnqueue.process_work_item(item.id)

    ProcessWorkItemJob.stub(:set, ->(*) { raise "queue unavailable" }) do
      OutboxDispatcher.call
    end

    message.reload
    assert message.pending?
    assert_match(/queue unavailable/, message.last_error)
    assert_no_enqueued_jobs
  end
end
