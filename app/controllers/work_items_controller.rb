class WorkItemsController < ApplicationController
  before_action :set_work_item, only: [:show, :retry_job]

  def index
    @work_items = WorkItem
      .includes(:execution_attempts)
      .recent
  end

  def show
    @attempts = @work_item.execution_attempts
  end

  def new
    @work_item = WorkItem.new(max_attempts: 3)
  end

  def create
    @work_item = WorkItem.new(work_item_params)

    if @work_item.save
      ProcessWorkItemJob.perform_later(@work_item.id)

      redirect_to @work_item,
                  notice: "Task was successfully queued."
    else
      render :new, status: :unprocessable_entity
    end
  end

  def retry_job
    if ManualWorkItemRetry.call(@work_item)
      redirect_to @work_item,
                  notice: "A new retry cycle has been queued."
    else
      redirect_to @work_item,
                  alert: "This task cannot be manually retried."
    end
  end

  private

  def set_work_item
    @work_item = WorkItem.find(params[:id])
  end

  def work_item_params
    params.require(:work_item).permit(
      :name,
      :payload,
      :failure_mode,
      :max_attempts
    )
  end
end
