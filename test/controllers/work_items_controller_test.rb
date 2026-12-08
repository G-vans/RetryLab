require "test_helper"

class WorkItemsControllerTest < ActionDispatch::IntegrationTest
  test "dashboard loads" do
    get root_path

    assert_response :success
    assert_select "h2", "Overview"
  end

  test "task list loads" do
    get work_items_path

    assert_response :success
    assert_select "h2", "All tasks"
  end

  test "new task form loads" do
    get new_work_item_path

    assert_response :success
    assert_select "form"
  end

  test "creating a task queues a background job" do
    assert_difference("WorkItem.count", 1) do
      assert_enqueued_with(job: ProcessWorkItemJob) do
        post work_items_path, params: {
          work_item: {
            name: "Integration test task",
            payload: "Test payload",
            failure_mode: "succeed",
            max_attempts: 3
          }
        }
      end
    end

    assert_response :redirect
  end

  test "creating a task with a reused idempotency key does not duplicate work" do
    post work_items_path, params: {
      work_item: {
        name: "First submit",
        failure_mode: "succeed",
        max_attempts: 3,
        idempotency_key: "controller-key"
      }
    }

    assert_difference("WorkItem.count", 0) do
      post work_items_path, params: {
        work_item: {
          name: "Second submit",
          failure_mode: "always_fail",
          max_attempts: 1,
          idempotency_key: "controller-key"
        }
      }
    end

    follow_redirect!
    assert_match(/already submitted/, flash[:notice])
  end

  test "manual retry queues a dead-lettered task" do
    item = work_items(:always_fail_task)
    item.update!(status: :dead_lettered, attempts_count: 2)

    assert_enqueued_with(job: ProcessWorkItemJob, args: [item.id]) do
      post retry_work_item_path(item)
    end

    assert_redirected_to work_item_path(item)
    assert item.reload.queued?
  end
end
