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
    result = WorkItems::Submit.new(work_item_params).call
    @work_item = result.work_item

    if result.persisted?
      OutboxDispatcher.call unless result.duplicate

      notice =
        if result.duplicate
          "Task already submitted for this idempotency key."
        else
          "Task was successfully queued."
        end

      redirect_to @work_item, notice: notice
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
      :max_attempts,
      :idempotency_key
    )
  end
end
