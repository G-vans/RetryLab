require "application_system_test_case"

class WorkItemsTest < ApplicationSystemTestCase
  test "user creates a background task" do
    visit new_work_item_path

    fill_in "Task name", with: "Monthly report"

    fill_in "Task description / payload",
            with: "Generate monthly report"

    select "Succeed", from: "Processing behaviour"

    fill_in "Maximum attempts", with: "3"

    click_on "Queue task"

    assert_text "Task was successfully queued."
    assert_text "Monthly report"
  end
end
