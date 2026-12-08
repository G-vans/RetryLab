class OutboxMessage < ApplicationRecord
  enum :status, {
    pending: "pending",
    published: "published"
  }

  validates :job_class, presence: true
  validates :run_at, presence: true

  scope :due_or_ready, -> { pending.order(:id) }
end
