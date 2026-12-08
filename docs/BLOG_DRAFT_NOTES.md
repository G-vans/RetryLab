# Blog draft notes: RetryLab

Working notes for a technical post. Reliability work landed in the repo (leases, outbox, typed errors, caller idempotency keys). Keep the name **RetryLab**. Do not brand this as PayOps Labs.

**Suggested title:** Building a Retryable Background Job Workflow in Ruby on Rails: Attempts, Backoff and Dead Letters

**Stack:** Ruby 3.2+, Rails 8.1, PostgreSQL, Active Job, Solid Queue, ERB, Minitest.

**Companion docs:** `README.md`, `docs/ARCHITECTURE.md`, `docs/ENGINEERING_DECISIONS.md`, `docs/TEST_PLAN.md`.

---

## 1. Status snapshot (use this as the intro framing)

RetryLab demonstrates an **application-level** retry lifecycle. Solid Queue persists and runs jobs. The app owns task state, execution history, backoff, dead letters, outbox enqueue, and stale-lease recovery.

The interesting article is honest: a retry lifecycle is not automatically a crash-safe payment system.

| Slice | Progress |
|---|---|
| v1 app (submit, process, retry, dashboard) | Done |
| Crash recovery (processing lease) | Done |
| Transactional outbox | Done |
| Caller idempotency keys | Done |
| Typed errors + `unknown` | Done |
| Tests including concurrent claim | Done |
| README / architecture / decisions | Done |
| Payments domain | Unfinished on purpose |

**For the post:** write the work-item system. Use payments only as the “what I would not do yet” section.

---

## 2. Suggested article outline

1. Why I wanted to understand background job reliability.
2. Why `perform_later` is only the beginning.
3. Modelling a task separately from its execution attempts.
4. Implementing retries and exponential backoff.
5. Using row locks to protect task claiming.
6. Building a dashboard for inspecting failures.
7. Discovering the first implementation’s gaps (stuck `processing`, non-atomic enqueue, fake idempotency).
8. Improving crash recovery, the outbox, and request idempotency.
9. What I would consider before using the same design for payments.

---

## 3. Architecture

```text
Browser
   |
   v
Rails Controllers
   |
   v
WorkItem  (business task + lifecycle)
   |
   v
Active Job  (ProcessWorkItemJob.perform_later)
   |
   v
Solid Queue  (persist, delay, execute)
   |
   v
Background Worker  (bin/jobs)
   |
   v
DemoTaskProcessor  (simulated business operation)
   |
   +------ Success ------> WorkItem: succeeded
   |
   +------ Failure ------> ExecutionAttempt (failed)
                                |
                                v
                           RetryPolicy
                                |
                    +-----------+-----------+
                    |                       |
                Retry allowed           Limit reached
                    |                       |
                    v                       v
              Schedule retry          Dead lettered
              (retry_scheduled)       (operator can retry)
```

Talking point: the web process and the worker are separate. If `bin/jobs` is stopped, tasks stay `queued`. That is a feature, not a bug.

---

## 4. The problem the post is solving

A user submits work through a form. The request should return immediately. A worker does the work later. If that work fails:

1. Record the failure (class + message).
2. Persist an execution attempt.
3. Compute the next run time.
4. Schedule another attempt with exponential backoff.
5. Stop when the attempt limit is hit.
6. Move the task to a dead-letter state.
7. Let an operator inspect history and start a new cycle without deleting old attempts.

Simulated outcomes (no real third-party):

| Mode | Behaviour |
|---|---|
| Succeed | Completes on first execution |
| Fail once | First execution fails; later executions succeed |
| Always fail | Fails until the retry limit, then dead-lettered |

State flow:

```text
queued → processing → succeeded

queued → processing → retry_scheduled → processing → succeeded

queued → processing → retry_scheduled → processing → dead_lettered
                                                      ↓ (manual retry)
                                                    queued
```

---

## 5. Data model

### 5.1 Work items

`WorkItem` is the business task. Unique `idempotency_key`. Status and failure mode are string enums.

```ruby
# app/models/work_item.rb
class WorkItem < ApplicationRecord
  has_many :execution_attempts,
            -> { order(attempt_number: :asc) },
            dependent: :destroy

  enum :status, {
    queued: "queued",
    processing: "processing",
    retry_scheduled: "retry_scheduled",
    succeeded: "succeeded",
    dead_lettered: "dead_lettered"
  }

  enum :failure_mode, {
    succeed: "succeed",
    fail_once: "fail_once",
    always_fail: "always_fail"
  }

  before_validation :assign_idempotency_key, on: :create

  def terminal?
    succeeded? || dead_lettered?
  end

  def can_manually_retry?
    dead_lettered?
  end

  private

  def assign_idempotency_key
    self.idempotency_key ||= SecureRandom.uuid
  end
end
```

Schema highlights:

```ruby
# db/migrate/20261113113547_create_work_items.rb
t.string :status, null: false, default: "queued"
t.string :failure_mode, null: false, default: "succeed"
t.integer :attempts_count, null: false, default: 0
t.integer :max_attempts, null: false, default: 3
t.datetime :next_run_at
t.text :last_error
t.string :idempotency_key, null: false

add_index :work_items, :idempotency_key, unique: true
add_index :work_items, :status
add_index :work_items, :next_run_at
```

**Blog angle:** `attempts_count` is the current retry cycle. Historical `ExecutionAttempt` rows are never reset on manual retry.

### 5.2 Execution attempts

Attempts are durable history, not log lines. Unique `(work_item_id, attempt_number)` so two workers cannot claim the same attempt number.

```ruby
# db/migrate/20261113113744_create_execution_attempts.rb
t.integer :attempt_number, null: false
t.string :status, null: false, default: "running"
t.datetime :started_at, null: false
t.datetime :finished_at
t.string :error_class
t.text :error_message
t.integer :duration_ms

add_index :execution_attempts,
          [:work_item_id, :attempt_number],
          unique: true
```

```ruby
# app/models/execution_attempt.rb
class ExecutionAttempt < ApplicationRecord
  belongs_to :work_item

  enum :status, {
    running: "running",
    succeeded: "succeeded",
    failed: "failed"
  }
end
```

---

## 6. Retry policy (exponential backoff)

`delay = base_delay × 2^(attempt_number - 1)`, capped at 60 seconds.

| Failed attempt | Delay |
|---|---:|
| 1 | 5s |
| 2 | 10s |
| 3 | 20s |
| 4 | 40s |
| 5+ | 60s cap |

```ruby
# app/services/retry_policy.rb
class RetryPolicy
  BASE_DELAY = 5
  MAX_DELAY = 60

  def self.delay_for(attempt_number)
    exponent = [attempt_number - 1, 0].max
    seconds = BASE_DELAY * (2**exponent)
    [seconds, MAX_DELAY].min.seconds
  end
end
```

The class only computes delay. It does not enqueue jobs or write rows. That keeps tests trivial:

```ruby
# test/services/retry_policy_test.rb
test "first retry waits five seconds" do
  assert_equal 5.seconds, RetryPolicy.delay_for(1)
end

test "delay is capped at sixty seconds" do
  assert_equal 60.seconds, RetryPolicy.delay_for(10)
end
```

**Blog angle:** Active Job’s `retry_on` exists. This project implements retries in the app so the lifecycle is visible in the database and the dashboard.

---

## 7. Simulated business operation

```ruby
# app/services/demo_task_processor.rb
class DemoTaskProcessor
  class SimulatedFailure < StandardError; end

  def self.call(work_item)
    case work_item.failure_mode
    when "succeed"
      true
    when "fail_once"
      if work_item.attempts_count == 1
        raise SimulatedFailure, "Simulated temporary failure"
      end
      true
    when "always_fail"
      raise SimulatedFailure, "Simulated permanent failure"
    else
      raise ArgumentError, "Unsupported failure mode"
    end
  end
end
```

Stand-in for: send email, generate PDF, call an API, charge a card.

---

## 8. The job (core of the post)

The request path only persists a `WorkItem` and enqueues. The worker owns state transitions.

```ruby
# app/controllers/work_items_controller.rb
def create
  @work_item = WorkItem.new(work_item_params)

  if @work_item.save
    ProcessWorkItemJob.perform_later(@work_item.id)
    redirect_to @work_item, notice: "Task was successfully queued."
  else
    render :new, status: :unprocessable_entity
  end
end
```

```ruby
# config/routes.rb
root "dashboard#index"

resources :work_items, only: [:index, :show, :new, :create] do
  post :retry, on: :member, action: :retry_job
end
```

### 8.1 Claim the row, then process

```ruby
# app/jobs/process_work_item_job.rb
def perform(work_item_id)
  work_item = WorkItem.find_by(id: work_item_id)
  return unless work_item

  attempt = nil
  should_process = false

  work_item.with_lock do
    unless work_item.terminal? || work_item.processing?
      work_item.update!(
        status: :processing,
        attempts_count: work_item.attempts_count + 1,
        started_at: Time.current,
        next_run_at: nil
      )

      attempt_number =
        work_item.execution_attempts.maximum(:attempt_number).to_i + 1

      attempt = work_item.execution_attempts.create!(
        attempt_number: attempt_number,
        status: :running,
        started_at: Time.current
      )

      should_process = true
    end
  end

  return unless should_process
  # ... processor call, success or rescue ...
end
```

Points to make:

- `with_lock` is a row lock (`SELECT … FOR UPDATE`). Duplicate jobs for the same item should see `processing` or a terminal status and skip.
- The attempt row is created **before** the processor runs, so a failure still leaves history.
- Duration uses `Process::CLOCK_MONOTONIC`, not wall clock.

### 8.2 Success

```ruby
DemoTaskProcessor.call(work_item.reload)

attempt.update!(
  status: :succeeded,
  finished_at: Time.current,
  duration_ms: duration_ms
)

work_item.update!(
  status: :succeeded,
  completed_at: Time.current,
  next_run_at: nil,
  last_error: nil
)
```

### 8.3 Failure, retry, or dead letter

Retries are **not** `retry_on`. The job records the error, then either schedules itself or marks dead-lettered.

```ruby
rescue StandardError => error
  raise unless attempt

  attempt.update!(
    status: :failed,
    finished_at: Time.current,
    error_class: error.class.name,
    error_message: error.message.to_s.truncate(5_000),
    duration_ms: duration_ms
  )

  work_item.reload

  if work_item.attempts_count < work_item.max_attempts
    schedule_retry(work_item, error)
  else
    mark_dead_lettered(work_item, error)
  end
end
```

```ruby
def schedule_retry(work_item, error)
  delay = RetryPolicy.delay_for(work_item.attempts_count)
  retry_at = Time.current + delay

  work_item.update!(
    status: :retry_scheduled,
    next_run_at: retry_at,
    last_error: error.message.to_s.truncate(5_000)
  )

  self.class.set(wait: delay).perform_later(work_item.id)
end

def mark_dead_lettered(work_item, error)
  work_item.update!(
    status: :dead_lettered,
    completed_at: Time.current,
    next_run_at: nil,
    last_error: error.message.to_s.truncate(5_000)
  )
end
```

`set(wait: delay)` is how Solid Queue gets the delayed job. The app still stores `next_run_at` so the dashboard can show it.

---

## 9. Manual recovery

Reset the **cycle** (`attempts_count`), keep **history**. Next attempt number is `max(attempt_number) + 1`.

```ruby
# app/services/manual_work_item_retry.rb
class ManualWorkItemRetry
  def self.call(work_item)
    retry_allowed = false

    work_item.with_lock do
      if work_item.dead_lettered?
        work_item.update!(
          status: :queued,
          attempts_count: 0,
          next_run_at: nil,
          completed_at: nil,
          last_error: nil
        )
        retry_allowed = true
      end
    end

    return false unless retry_allowed

    ProcessWorkItemJob.perform_later(work_item.id)
    true
  end
end
```

```ruby
def retry_job
  if ManualWorkItemRetry.call(@work_item)
    redirect_to @work_item, notice: "A new retry cycle has been queued."
  else
    redirect_to @work_item, alert: "This task cannot be manually retried."
  end
end
```

---

## 10. Dashboard

Read persisted state. No live queue introspection required for v1.

```ruby
# app/controllers/dashboard_controller.rb
def index
  @counts = WorkItem.group(:status).count

  @recent_work_items = WorkItem
    .includes(:execution_attempts)
    .recent
    .limit(10)
end
```

Screenshots to take later: empty dashboard, queued while worker is down, fail-once mid-retry, dead-lettered with retry button, attempt table with error text.

---

## 11. Tests that belong in the post

Job tests use `perform_now` for a deterministic lifecycle. The test adapter records the delayed retry.

```ruby
# test/jobs/process_work_item_job_test.rb
test "temporary failure schedules another attempt" do
  item = work_items(:fail_once_task)
  ProcessWorkItemJob.perform_now(item.id)
  item.reload

  assert item.retry_scheduled?
  assert_enqueued_with(job: ProcessWorkItemJob, args: [item.id])
end

test "permanent failure reaches dead letter state" do
  item = work_items(:always_fail_task)
  ProcessWorkItemJob.perform_now(item.id)
  ProcessWorkItemJob.perform_now(item.id)
  item.reload

  assert item.dead_lettered?
  assert item.execution_attempts.all?(&:failed?)
end

test "duplicate execution does not process an already completed task" do
  item = work_items(:successful_task)
  ProcessWorkItemJob.perform_now(item.id)

  assert_no_difference -> { item.execution_attempts.count } do
    ProcessWorkItemJob.perform_now(item.id)
  end
end
```

**Blog angle:** a green dashboard is not proof of reliability. Evidence is: worker stopped, job failed, duplicate enqueue, attempt limit, operator can explain and recover.

---

## 12. How to run (for README later)

Two processes from the app root:

```bash
bin/rails db:prepare
bin/rails server          # terminal 1 — http://localhost:3000
bin/jobs                  # terminal 2 — Solid Queue worker
```

If only the web process is up, new tasks stay `queued`.

### Manual scenarios (section 22 of the build guide)

| Scenario | Setup | Expected |
|---|---|---|
| A Success | Mode succeed, max 3 | `succeeded`, 1 attempt, no error |
| B Temporary failure | Fail once, max 3 | fail then succeed; 2 attempts |
| C Permanent failure | Always fail, max 2 | `dead_lettered`, 2 failed attempts |
| D Manual recovery | Retry a dead-lettered task | cycle resets; old attempts remain |
| E Worker down | Stop `bin/jobs`, create a task | stays `queued` until worker starts |

---

## 13. Engineering decisions (table for the post)

| Decision | Reason |
|---|---|
| Active Job | Standard Rails job API |
| Solid Queue | Database-backed, ships with Rails 8 |
| PostgreSQL | Persistence + row locks |
| Separate `ExecutionAttempt` | History is queryable, not buried in logs |
| App-level retry policy | Visible lifecycle; easier to teach |
| Exponential backoff | Avoid hammering a failing operation |
| Max attempts + dead letter | Bound work; operator intervention |
| `with_lock` | Duplicate jobs should not double-process |
| Minitest | Rails default |

---

## 14. Limitations (must appear in the post)

This is a learning system, not a production processor.

- A worker crash after `status: processing` can leave the row stuck. No stale-execution reclaim.
- Enqueue and state change are not one transaction. The process can die between `update!` and `perform_later`.
- Idempotency key is unique per task. It does not protect an external side effect (charge, email) from running twice if two attempts both get past the lock.
- `rescue StandardError` is broad; the job swallows the error after recording it.
- Failure modes are simulated. No real provider, timeouts, or partial success.
- Test env does not explicitly set `config.active_job.queue_adapter = :test` (spec called for it).
- Manual retry and `ExecutionAttempt` have thin or empty tests.

Production follow-ups: stale-processing recovery, transactional outbox / enqueue, stricter idempotency around side effects, structured logging, concurrency stress tests.

---

## 15. Payments work (optional “what next” section)

Started after the dashboard. **Not in the live UI.** Safe to mention as unfinished domain modelling.

`PaymentTransaction` is the money movement; `PaymentAttempt` is one provider call. Check constraints on amount, currency length, and status. Unique `(provider, provider_reference)`.

```ruby
# app/models/payment_transaction.rb
enum :status, {
  pending: "pending",
  processing: "processing",
  succeeded: "succeeded",
  failed: "failed",
  unknown: "unknown"
}

validates :idempotency_key, presence: true, uniqueness: true
validates :provider_reference, uniqueness: { scope: :provider }, allow_blank: true
```

```ruby
# app/services/payments/create_transaction.rb
module Payments
  class CreateTransaction
    def call
      PaymentTransaction.create!(
        amount_minor_units: @amount_minor_units,
        currency: @currency,
        provider: @provider,
        status: "pending",
        idempotency_key: SecureRandom.uuid,
        requested_at: Time.current
      )
    end
  end
end
```

This only inserts `pending`. No charge, no retry job, no dashboard. Do not present it as a working payments platform.

Natural sequel to the work-item post: same retry ideas, but “do not charge twice.”

---

## 16. Checklist before calling the draft done

- [ ] One name: RetryLab **or** PayOps Labs
- [ ] README: setup, two processes, five scenarios
- [ ] Architecture + decisions + limitations written in the article
- [ ] Screenshots from scenarios A–E
- [ ] Job tests cited as evidence, not just UI
- [ ] Honest “not production” section
- [ ] Payments mentioned only if clearly unfinished, or omitted

Still missing as project files: `ARCHITECTURE.md`, `BUILD_PLAN.md`, `TEST_PLAN.md`, `ENGINEERING_DECISIONS.md`, `BLOG_OUTLINE.md`, a real README.

---

## 17. Draft-ready talking points (paste into the intro)

Background jobs exist because some work is too slow, too flaky, or too important to finish inside a web request. The hard part is not `perform_later`. The hard part is failure: recording it, backing off, stopping, and letting a human recover without losing history.

RetryLab uses Solid Queue to run jobs and implements its own lifecycle on top: `queued → processing → retry_scheduled | succeeded | dead_lettered`. Each attempt is a row. Delay is exponential and capped. Duplicate runs of a completed task do not create extra attempts. An operator can retry a dead-lettered task and still see every previous failure.

The point of the project is not to replace Sidekiq. It is to build a small system whose behaviour you can explain, test, and defend.
)
