class WorkItem < ApplicationRecord
  has_many :execution_attempts,
           -> { order(attempt_number: :asc) },
           dependent: :destroy

  enum :status, {
    queued: "queued",
    processing: "processing",
    retry_scheduled: "retry_scheduled",
    succeeded: "succeeded",
    dead_lettered: "dead_lettered",
    unknown: "unknown"
  }

  enum :failure_mode, {
    succeed: "succeed",
    fail_once: "fail_once",
    always_fail: "always_fail",
    permanent: "permanent",
    ambiguous: "ambiguous"
  }

  before_validation :assign_idempotency_key, on: :create

  validates :name, presence: true
  validates :max_attempts,
            numericality: {
              only_integer: true,
              greater_than: 0,
              less_than_or_equal_to: 10
            }

  validates :attempts_count,
            numericality: {
              only_integer: true,
              greater_than_or_equal_to: 0
            }

  validates :idempotency_key, presence: true, uniqueness: true

  scope :recent, -> { order(created_at: :desc) }

  def terminal?
    succeeded? || dead_lettered? || unknown?
  end

  def can_manually_retry?
    dead_lettered? || unknown?
  end

  def latest_attempt
    execution_attempts.last
  end

  private

  def assign_idempotency_key
    self.idempotency_key ||= SecureRandom.uuid
  end
end
