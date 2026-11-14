class DashboardController < ApplicationController
  def index
    @counts = WorkItem.group(:status).count

    @recent_work_items = WorkItem
      .includes(:execution_attempts)
      .recent
      .limit(10)
  end
end
