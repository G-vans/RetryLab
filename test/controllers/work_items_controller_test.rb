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
end
