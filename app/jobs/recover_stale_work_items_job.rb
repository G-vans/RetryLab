class RecoverStaleWorkItemsJob < ApplicationJob
  queue_as :default

  def perform
    WorkItems::RecoverStale.call
  end
end
