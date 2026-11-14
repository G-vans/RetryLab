class ExecutionAttempt < ApplicationRecord
  belongs_to :work_item

  enum :status, {
    running: "running",
    succeeded: "succeeded",
    failed: "failed"
  }

  validates :attempt_number,
            numericality: {
              only_integer: true,
              greater_than: 0
            }

  validates :started_at, presence: true


end
