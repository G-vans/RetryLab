class DispatchOutboxJob < ApplicationJob
  queue_as :default

  def perform
    OutboxDispatcher.call
  end
end
