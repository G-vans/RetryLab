# RetryLab
## Complete Ruby on Rails Build Guide

**Project type:** Full-stack Ruby on Rails application  
**Purpose:** Demonstrate background processing, failure recovery, retries, exponential backoff, idempotency, persistence, concurrency and operational monitoring.  
**Initial stack:** Ruby 3.2+, Rails 8.1, PostgreSQL, Active Job, Solid Queue, ERB, Turbo and custom CSS.  
**Testing:** Rails Minitest, integration tests and browser-based system tests.

---

# 1. Project overview

## 1.1 What are we building?

RetryLab is a small background-job processing and failure-monitoring application.

A user submits a task through a web interface. The application queues the task, and a background worker processes it independently of the web request.

If processing fails, the application:

1. Records the failure.
2. Saves the error message and exception class.
3. Records an execution attempt.
4. Calculates the next retry time.
5. Schedules another execution using exponential backoff.
6. Stops retrying when the configured attempt limit is reached.
7. Moves exhausted tasks into a dead-letter state.
8. Allows an operator to inspect and manually retry an exhausted task.

The application also provides a dashboard where an operator can inspect task statuses and execution history.

## 1.2 What are we trying to learn?

By the end, you should understand:

- Why background jobs exist.
- How Rails Active Job works.
- How Solid Queue executes jobs.
- Why a background worker must run independently of the web server.
- How to model job lifecycle states.
- How to persist execution history.
- How exponential backoff works.
- How to distinguish transient from permanent failures.
- Why retries can cause duplicate execution.
- How idempotency helps prevent duplicate side effects.
- How database transactions and row-level locks protect state transitions.
- How to test asynchronous workflows.
- How to build an operational dashboard.

## 1.3 What we are deliberately NOT building

We are not replacing Sidekiq, Solid Queue or Mission Control Jobs.

We are building a learning application that uses Solid Queue for actual queue execution and implements its own application-level failure tracking and retry policy.

This distinction matters. The queue backend is responsible for executing and scheduling jobs. Our application is responsible for recording the lifecycle and deciding what should happen when our simulated business operation fails.

---

# 2. Functional requirements

## 2.1 Task creation

A user should be able to:

- Create a task.
- Give the task a name.
- Add an optional description or payload.
- Select a simulated processing outcome.
- Configure the maximum number of attempts.
- Submit the task for asynchronous processing.

## 2.2 Processing outcomes

The initial application supports three processing modes:

| Mode | Expected behaviour |
|---|---|
| Succeed | Task succeeds on its first execution. |
| Fail once | First execution fails; subsequent execution succeeds. |
| Always fail | Every execution fails until the retry limit is exhausted. |

These modes allow us to test the complete lifecycle without depending on an unreliable external service.

## 2.3 Retry behaviour

Use exponential backoff:

`delay = base_delay × 2^(attempt_number - 1)`

For a base delay of five seconds:

| Failed attempt | Next retry delay |
|---|---:|
| 1 | 5 seconds |
| 2 | 10 seconds |
| 3 | 20 seconds |
| 4 | 40 seconds |
| 5 | 60 seconds (maximum cap) |

The maximum delay is capped at 60 seconds.

## 2.4 Task states

A task can have the following states:

| State | Meaning |
|---|---|
| queued | Waiting for a worker. |
| processing | Currently being executed. |
| retry_scheduled | Failed, but another attempt has been scheduled. |
| succeeded | Processing completed successfully. |
| dead_lettered | All permitted attempts have failed. |

The intended state flow:

`queued → processing → succeeded`

Or:

`queued → processing → retry_scheduled → processing → succeeded`

Or:

`queued → processing → retry_scheduled → processing → dead_lettered`

A dead-lettered task can be manually retried by an operator. That begins a new retry cycle, but previous execution history is retained.

---

# 3. Technology and prerequisites

Install or verify:

- Ruby 3.2 or newer.
- Rails 8.1.
- PostgreSQL.
- Bundler.
- Git.
- A code editor.
- A terminal.

Check your environment:

```bash
ruby -v
rails -v
bundle -v
psql --version
git --version
```

The commands below assume macOS or Linux.

If Rails 8.1 is not installed:

```bash
gem install rails -v 8.1.4.1
```

Verify:

```bash
rails _8.1.4.1_ -v
```

Make sure PostgreSQL is running before creating the application.

On macOS with Homebrew, the service command will depend on the PostgreSQL version installed. For example:

```bash
brew services list
```

If PostgreSQL 16 is installed:

```bash
brew services start postgresql@16
```

Do not run the example service command if you have a different PostgreSQL version.

---

# 4. Create the Rails application

## Step 1: Choose the parent directory

For example:

```bash
cd ~/Projects
```

Create the application:

```bash
rails _8.1.4.1_ new retry_lab --database=postgresql
```

Move into the application:

```bash
cd retry_lab
```

Open it in your editor:

```bash
code .
```

If you use a different editor, open the `retry_lab` directory manually.

## Step 2: Verify Rails

```bash
bin/rails -v
```

## Step 3: Initialise Git

```bash
git init
git add .
git commit -m "Initial Rails application"
```

This gives us a clean checkpoint before we start changing the application.

---

# 5. Install and configure Solid Queue

Rails 8 applications include Solid Queue integration by default.

First inspect the generated files:

```bash
grep -n "solid_queue" Gemfile
ls config/queue.yml
ls db/queue_schema.rb
```

If Solid Queue is already present and configured, do not install it again.

If it is missing:

```bash
bundle add solid_queue
bin/rails solid_queue:install
```

The installer creates queue configuration and database schema files.

## Step 1: Configure the development queue database

Open:

`config/database.yml`

The application database and queue database will be separate.

Your development configuration should have this structure, using the generated `default` database settings:

```yaml
development:
  primary:
    <<: *default
    database: retry_lab_development

  queue:
    <<: *default
    database: retry_lab_development_queue
    migrations_paths: db/queue_migrate
```

Keep the generated `test` and `production` sections intact.

If the generated YAML uses different database names or anchors, preserve the generated settings and add the queue connection using the same pattern.

## Step 2: Enable Solid Queue in development

Open:

`config/environments/development.rb`

Add inside the application configuration block:

```ruby
config.active_job.queue_adapter = :solid_queue

config.solid_queue.connects_to = {
  database: { writing: :queue }
}
```

This ensures that development jobs are persisted through Solid Queue rather than being processed by Rails' in-memory asynchronous adapter.

## Step 3: Prepare the databases

```bash
bin/rails db:prepare
```

If this fails, stop and resolve the database configuration before continuing.

## Step 4: Check the generated queue files

```bash
ls config/queue.yml
ls config/recurring.yml
ls db/queue_schema.rb
ls bin/jobs
```

The `bin/jobs` executable starts the Solid Queue worker processes.

---

# 6. Generate the application files

Run these commands from the root of `retry_lab`.

## Generate the models

```bash
bin/rails generate model WorkItem \
  name:string \
  payload:text \
  status:string \
  failure_mode:string \
  attempts_count:integer \
  max_attempts:integer \
  next_run_at:datetime \
  last_error:text \
  idempotency_key:string \
  started_at:datetime \
  completed_at:datetime
```

Generate execution attempts:

```bash
bin/rails generate model ExecutionAttempt \
  work_item:references \
  attempt_number:integer \
  status:string \
  started_at:datetime \
  finished_at:datetime \
  error_class:string \
  error_message:text \
  duration_ms:integer
```

## Generate the job

```bash
bin/rails generate job ProcessWorkItem
```

## Generate controllers

```bash
bin/rails generate controller Dashboard index
```

```bash
bin/rails generate controller WorkItems index show new
```

## Generate browser tests

```bash
bin/rails generate system_test work_items
```

Some Rails generators create additional files or skip optional files depending on the installed configuration. Keep generated files that are useful; do not create duplicate files.

---

# 7. Database migrations

Open the generated migration for `work_items`.

It will have a timestamp-prefixed filename similar to:

`db/migrate/XXXXXXXXXXXXXX_create_work_items.rb`

Replace its contents with:

```ruby
class CreateWorkItems < ActiveRecord::Migration[8.1]
  def change
    create_table :work_items do |t|
      t.string :name, null: false
      t.text :payload

      t.string :status, null: false, default: "queued"
      t.string :failure_mode, null: false, default: "succeed"

      t.integer :attempts_count, null: false, default: 0
      t.integer :max_attempts, null: false, default: 3

      t.datetime :next_run_at
      t.text :last_error

      t.string :idempotency_key, null: false

      t.datetime :started_at
      t.datetime :completed_at

      t.timestamps
    end

    add_index :work_items, :idempotency_key, unique: true
    add_index :work_items, :status
    add_index :work_items, :next_run_at
  end
end
```

Open the generated execution attempts migration.

Replace its contents with:

```ruby
class CreateExecutionAttempts < ActiveRecord::Migration[8.1]
  def change
    create_table :execution_attempts do |t|
      t.references :work_item, null: false, foreign_key: true

      t.integer :attempt_number, null: false
      t.string :status, null: false, default: "running"

      t.datetime :started_at, null: false
      t.datetime :finished_at

      t.string :error_class
      t.text :error_message

      t.integer :duration_ms

      t.timestamps
    end

    add_index :execution_attempts,
              [:work_item_id, :attempt_number],
              unique: true
  end
end
```

Why the unique index?

A work item must not have two records claiming to be the same numbered attempt.

The database constraint is important because application validations alone do not protect against concurrent inserts.

Run:

```bash
bin/rails db:migrate
```

Inspect the schema:

```bash
bin/rails db:schema:dump
```

---

# 8. Models

## File: app/models/work_item.rb

Replace the file contents with:

```ruby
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
    succeeded? || dead_lettered?
  end

  def can_manually_retry?
    dead_lettered?
  end

  def latest_attempt
    execution_attempts.last
  end

  private

  def assign_idempotency_key
    self.idempotency_key ||= SecureRandom.uuid
  end
end
```

## File: app/models/execution_attempt.rb

Replace the file contents with:

```ruby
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
```

Important concepts:

- `WorkItem` represents the business task.
- `ExecutionAttempt` represents one execution of that task.
- A task can have many attempts.
- Attempts are historical records, not temporary log messages.
- The `idempotency_key` identifies the task and is unique in the database.

---

# 9. Retry policy

Create:

`app/services/retry_policy.rb`

If the `app/services` directory does not exist:

```bash
mkdir -p app/services
```

File contents:

```ruby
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

This class has one responsibility: calculate the delay before the next attempt.

It does not enqueue jobs or update database records.

Separating this calculation makes it easier to test and change later.

---

# 10. Simulated task processor

Create:

`app/services/demo_task_processor.rb`

File contents:

```ruby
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

This is our simulated business operation.

In a real application, this might represent:

- Sending an email.
- Generating a PDF.
- Importing a spreadsheet.
- Calling an external API.
- Processing a payment.
- Sending a notification.

We deliberately avoid external services in version one.

---

# 11. Background job implementation

Open:

`app/jobs/process_work_item_job.rb`

Replace the contents with:

```ruby
class ProcessWorkItemJob < ApplicationJob
  queue_as :default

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

    execution_started_at = Process.clock_gettime(
      Process::CLOCK_MONOTONIC
    )

    DemoTaskProcessor.call(work_item.reload)

    duration_ms = elapsed_milliseconds(execution_started_at)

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

  rescue StandardError => error
    raise unless attempt

    duration_ms = elapsed_milliseconds(execution_started_at)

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

  private

  def elapsed_milliseconds(started_at)
    return nil unless started_at

    elapsed = Process.clock_gettime(
      Process::CLOCK_MONOTONIC
    ) - started_at

    (elapsed * 1_000).round
  end

  def schedule_retry(work_item, error)
    delay = RetryPolicy.delay_for(work_item.attempts_count)

    retry_at = Time.current + delay

    work_item.update!(
      status: :retry_scheduled,
      next_run_at: retry_at,
      last_error: error.message.to_s.truncate(5_000)
    )

    self.class
        .set(wait: delay)
        .perform_later(work_item.id)
  end

  def mark_dead_lettered(work_item, error)
    work_item.update!(
      status: :dead_lettered,
      completed_at: Time.current,
      next_run_at: nil,
      last_error: error.message.to_s.truncate(5_000)
    )
  end
end
```

## Important implementation notes

### Why use `with_lock`?

It locks the work-item database row while we decide whether an execution can start.

If two workers pick up duplicate jobs for the same work item, the second worker should see that the task is already processing or has reached a terminal state.

This is a basic concurrency safeguard.

### Why record an attempt before processing?

If processing fails, we still have a durable record of the execution.

We can inspect its status, start time, finish time and exception information.

### Why use a monotonic clock for duration?

A system clock can change. A monotonic clock is appropriate for measuring elapsed time.

### Why is the error rescued?

We want to record the failed execution and decide whether another attempt is allowed.

The job itself is not using Active Job's automatic `retry_on` mechanism here. Our application-level retry policy explicitly schedules another execution through Active Job.

Solid Queue remains responsible for storing and executing the scheduled job.

### Important limitation

This first implementation is a learning system, not a complete fault-tolerant production processor.

A worker process that crashes after changing a task to `processing` can leave that task in that state. A production implementation would need stale-execution detection, recovery, careful transactional enqueueing and additional safeguards against duplicate external side effects.

We will discuss that limitation in the technical blog rather than pretend it does not exist.

---

# 12. Manual retry service

Create:

`app/services/manual_work_item_retry.rb`

File contents:

```ruby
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

This service starts a new retry cycle.

Notice that we reset the current cycle's `attempts_count`, but we do not delete old execution attempts.

The historical attempt number is calculated from the highest existing attempt number, so history remains continuous.

---

# 13. Controllers

## File: app/controllers/dashboard_controller.rb

Replace its contents with:

```ruby
class DashboardController < ApplicationController
  def index
    @counts = WorkItem.group(:status).count

    @recent_work_items = WorkItem
      .includes(:execution_attempts)
      .recent
      .limit(10)
  end
end
```

## File: app/controllers/work_items_controller.rb

Replace its contents with:

```ruby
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
```

---

# 14. Routes

Open:

`config/routes.rb`

Replace its contents with:

```ruby
Rails.application.routes.draw do
  root "dashboard#index"

  resources :work_items, only: [:index, :show, :new, :create] do
    post :retry, on: :member, action: :retry_job
  end
end
```

Check the routes:

```bash
bin/rails routes
```

You should see routes for:

- Dashboard.
- Work item listing.
- New work item form.
- Work item creation.
- Work item details.
- Manual retry.

---

# 15. Web interface

The interface should feel like an operational dashboard, not a default Rails scaffold.

The visual direction:

- Dark navy sidebar.
- Light grey main workspace.
- White cards.
- Clear status indicators.
- Tables with readable spacing.
- Compact metric cards.
- Responsive layout.
- No unnecessary animation.

## 15.1 Application layout

Open:

`app/views/layouts/application.html.erb`

Replace with:

```erb
<!DOCTYPE html>
<html>
  <head>
    <title>RetryLab | Background Job Monitor</title>

    <meta name="viewport" content="width=device-width,initial-scale=1">

    <%= csrf_meta_tags %>
    <%= csp_meta_tag %>

    <%= stylesheet_link_tag "application",
          "data-turbo-track": "reload" %>

    <%= javascript_importmap_tags %>
  </head>

  <body>
    <div class="app-shell">
      <aside class="sidebar">
        <div class="brand">
          <div class="brand-mark">R</div>

          <div>
            <strong>RetryLab</strong>
            <small>Job operations</small>
          </div>
        </div>

        <nav class="sidebar-nav">
          <span class="nav-label">WORKSPACE</span>

          <%= link_to root_path,
                class: "nav-link #{'active' if current_page?(root_path)}" do %>
            Dashboard
          <% end %>

          <%= link_to work_items_path,
                class: "nav-link #{'active' if current_page?(work_items_path)}" do %>
            All tasks
          <% end %>

          <%= link_to new_work_item_path, class: "nav-link" do %>
            Create task
          <% end %>
        </nav>

        <div class="sidebar-footer">
          <span class="environment-dot"></span>
          Development environment
        </div>
      </aside>

      <main class="main-area">
        <header class="topbar">
          <div>
            <span class="eyebrow">BACKGROUND PROCESSING</span>
            <h1>Operations dashboard</h1>
          </div>

          <%= link_to "New task",
                new_work_item_path,
                class: "button button-primary" %>
        </header>

        <div class="page-content">
          <% if notice.present? %>
            <div class="flash flash-notice"><%= notice %></div>
          <% end %>

          <% if alert.present? %>
            <div class="flash flash-alert"><%= alert %></div>
          <% end %>

          <%= yield %>
        </div>
      </main>
    </div>
  </body>
</html>
```

## 15.2 Dashboard view

Open:

`app/views/dashboard/index.html.erb`

Replace with:

```erb
<section class="page-heading">
  <div>
    <h2>Overview</h2>
    <p>Monitor task execution and recovery activity.</p>
  </div>
</section>

<section class="metrics-grid">
  <% [
    ["Queued", "queued", "metric-blue"],
    ["Processing", "processing", "metric-purple"],
    ["Retry scheduled", "retry_scheduled", "metric-orange"],
    ["Succeeded", "succeeded", "metric-green"],
    ["Dead lettered", "dead_lettered", "metric-red"]
  ].each do |label, key, css_class| %>

    <div class="metric-card <%= css_class %>">
      <span class="metric-label"><%= label %></span>

      <strong class="metric-value">
        <%= @counts.fetch(key, 0) %>
      </strong>
    </div>
  <% end %>
</section>

<section class="panel">
  <div class="panel-header">
    <div>
      <h2>Recent tasks</h2>
      <p>Latest background processing activity.</p>
    </div>

    <%= link_to "View all", work_items_path, class: "text-link" %>
  </div>

  <% if @recent_work_items.any? %>
    <div class="table-wrapper">
      <table>
        <thead>
          <tr>
            <th>Task</th>
            <th>Status</th>
            <th>Attempts</th>
            <th>Created</th>
            <th></th>
          </tr>
        </thead>

        <tbody>
          <% @recent_work_items.each do |item| %>
            <tr>
              <td>
                <strong><%= item.name %></strong>
              </td>

              <td>
                <span class="status-badge status-<%= item.status %>">
                  <%= item.status.humanize %>
                </span>
              </td>

              <td>
                <%= item.attempts_count %> / <%= item.max_attempts %>
              </td>

              <td><%= l(item.created_at, format: :short) %></td>

              <td>
                <%= link_to "Inspect", work_item_path(item),
                      class: "text-link" %>
              </td>
            </tr>
          <% end %>
        </tbody>
      </table>
    </div>
  <% else %>
    <div class="empty-state">
      <h3>No tasks yet</h3>
      <p>Create a task to see background processing in action.</p>

      <%= link_to "Create your first task",
            new_work_item_path,
            class: "button button-primary" %>
    </div>
  <% end %>
</section>
```

## 15.3 Task listing

Create or replace:

`app/views/work_items/index.html.erb`

```erb
<section class="page-heading">
  <div>
    <h2>All tasks</h2>
    <p>Inspect every task submitted to the processing system.</p>
  </div>

  <%= link_to "Create task",
        new_work_item_path,
        class: "button button-primary" %>
</section>

<section class="panel">
  <% if @work_items.any? %>
    <div class="table-wrapper">
      <table>
        <thead>
          <tr>
            <th>Name</th>
            <th>Status</th>
            <th>Failure mode</th>
            <th>Attempts</th>
            <th>Created</th>
            <th></th>
          </tr>
        </thead>

        <tbody>
          <% @work_items.each do |item| %>
            <tr>
              <td><strong><%= item.name %></strong></td>

              <td>
                <span class="status-badge status-<%= item.status %>">
                  <%= item.status.humanize %>
                </span>
              </td>

              <td><%= item.failure_mode.humanize %></td>

              <td><%= item.attempts_count %> / <%= item.max_attempts %></td>

              <td><%= l(item.created_at, format: :short) %></td>

              <td>
                <%= link_to "Inspect",
                      work_item_path(item),
                      class: "text-link" %>
              </td>
            </tr>
          <% end %>
        </tbody>
      </table>
    </div>
  <% else %>
    <div class="empty-state">
      <h3>No tasks found</h3>
      <p>Your submitted tasks will appear here.</p>
    </div>
  <% end %>
</section>
```

## 15.4 New task form

Create or replace:

`app/views/work_items/new.html.erb`

```erb
<section class="page-heading">
  <div>
    <h2>Create a task</h2>
    <p>Submit a background task and choose how it behaves.</p>
  </div>
</section>

<section class="form-panel">
  <%= form_with model: @work_item do |form| %>

    <% if @work_item.errors.any? %>
      <div class="flash flash-alert">
        <strong>Please correct the following:</strong>

        <ul>
          <% @work_item.errors.full_messages.each do |message| %>
            <li><%= message %></li>
          <% end %>
        </ul>
      </div>
    <% end %>

    <div class="form-group">
      <%= form.label :name, "Task name" %>

      <%= form.text_field :name,
            placeholder: "Generate monthly report",
            required: true %>
    </div>

    <div class="form-group">
      <%= form.label :payload, "Task description / payload" %>

      <%= form.text_area :payload,
            rows: 4,
            placeholder: "Describe the simulated task..." %>
    </div>

    <div class="form-group">
      <%= form.label :failure_mode, "Processing behaviour" %>

      <%= form.select :failure_mode,
            WorkItem.failure_modes.keys.map {
              |mode| [mode.humanize, mode]
            } %>

      <small>
        Choose whether the task succeeds, fails once, or always fails.
      </small>
    </div>

    <div class="form-group">
      <%= form.label :max_attempts, "Maximum attempts" %>

      <%= form.number_field :max_attempts,
            min: 1,
            max: 10,
            required: true %>
    </div>

    <div class="form-actions">
      <%= link_to "Cancel",
            work_items_path,
            class: "button button-secondary" %>

      <%= form.submit "Queue task",
            class: "button button-primary" %>
    </div>
  <% end %>
</section>
```

## 15.5 Task detail and attempt history

Create or replace:

`app/views/work_items/show.html.erb`

```erb
<section class="page-heading">
  <div>
    <span class="eyebrow">TASK DETAILS</span>
    <h2><%= @work_item.name %></h2>
    <p>Inspect processing state, failures and execution history.</p>
  </div>

  <div class="heading-actions">
    <% if @work_item.can_manually_retry? %>
      <%= button_to "Retry task",
            retry_work_item_path(@work_item),
            method: :post,
            class: "button button-primary" %>
    <% end %>

    <%= link_to "Back to tasks",
          work_items_path,
          class: "button button-secondary" %>
  </div>
</section>

<section class="detail-grid">
  <div class="panel">
    <span class="detail-label">Current status</span>

    <span class="status-badge status-<%= @work_item.status %>">
      <%= @work_item.status.humanize %>
    </span>
  </div>

  <div class="panel">
    <span class="detail-label">Attempts in current cycle</span>

    <strong class="detail-value">
      <%= @work_item.attempts_count %> / <%= @work_item.max_attempts %>
    </strong>
  </div>

  <div class="panel">
    <span class="detail-label">Processing mode</span>

    <strong class="detail-value">
      <%= @work_item.failure_mode.humanize %>
    </strong>
  </div>
</section>

<section class="panel">
  <div class="panel-header">
    <div>
      <h2>Task information</h2>
      <p>Stored task metadata.</p>
    </div>
  </div>

  <dl class="metadata-list">
    <dt>Task ID</dt>
    <dd><%= @work_item.id %></dd>

    <dt>Idempotency key</dt>
    <dd class="code-value"><%= @work_item.idempotency_key %></dd>

    <dt>Created</dt>
    <dd><%= l(@work_item.created_at, format: :long) %></dd>

    <dt>Next retry</dt>
    <dd>
      <%= @work_item.next_run_at ?
            l(@work_item.next_run_at, format: :long) : "Not scheduled" %>
    </dd>

    <dt>Last error</dt>
    <dd><%= @work_item.last_error.presence || "None" %></dd>
  </dl>
</section>

<section class="panel">
  <div class="panel-header">
    <div>
      <h2>Execution history</h2>
      <p>Every recorded attempt, in chronological order.</p>
    </div>
  </div>

  <% if @attempts.any? %>
    <div class="table-wrapper">
      <table>
        <thead>
          <tr>
            <th>Attempt</th>
            <th>Status</th>
            <th>Started</th>
            <th>Duration</th>
            <th>Error</th>
          </tr>
        </thead>

        <tbody>
          <% @attempts.each do |attempt| %>
            <tr>
              <td>#<%= attempt.attempt_number %></td>

              <td>
                <span class="status-badge status-<%= attempt.status %>">
                  <%= attempt.status.humanize %>
                </span>
              </td>

              <td><%= l(attempt.started_at, format: :short) %></td>

              <td>
                <%= attempt.duration_ms ?
                      "#{attempt.duration_ms} ms" : "—" %>
              </td>

              <td>
                <%= attempt.error_message.presence || "—" %>
              </td>
            </tr>
          <% end %>
        </tbody>
      </table>
    </div>
  <% else %>
    <div class="empty-state">
      No execution attempts have been recorded yet.
    </div>
  <% end %>
</section>
```

---

# 16. Styling the entire web interface

Open:

`app/assets/stylesheets/application.css`

Replace the file contents with:

```css
:root {
  --navy: #14213d;
  --navy-light: #243553;
  --background: #f4f6fa;
  --white: #ffffff;
  --text: #172033;
  --muted: #778197;
  --border: #e6eaf0;
  --blue: #2563eb;
  --green: #15803d;
  --red: #b91c1c;
  --orange: #c2410c;
  --purple: #6d28d9;
}

* {
  box-sizing: border-box;
}

body {
  margin: 0;
  background: var(--background);
  color: var(--text);
  font-family: -apple-system, BlinkMacSystemFont, "Segoe UI",
    sans-serif;
  font-size: 14px;
}

a {
  color: inherit;
  text-decoration: none;
}

button,
input,
textarea,
select {
  font: inherit;
}

.app-shell {
  display: flex;
  min-height: 100vh;
}

.sidebar {
  width: 245px;
  background: var(--navy);
  color: white;
  padding: 28px 18px;
  display: flex;
  flex-direction: column;
  flex-shrink: 0;
}

.brand {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 0 10px 34px;
}

.brand-mark {
  width: 38px;
  height: 38px;
  border-radius: 11px;
  background: #3b82f6;
  display: grid;
  place-items: center;
  font-weight: 800;
  font-size: 19px;
}

.brand strong,
.brand small {
  display: block;
}

.brand strong {
  font-size: 16px;
}

.brand small {
  color: #aebbd0;
  margin-top: 3px;
}

.nav-label {
  display: block;
  color: #9aa9bf;
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 1.2px;
  margin: 12px 10px;
}

.sidebar-nav {
  display: flex;
  flex-direction: column;
  gap: 6px;
}

.nav-link {
  padding: 12px;
  border-radius: 8px;
  color: #cbd5e1;
  transition: background 0.15s ease;
}

.nav-link:hover,
.nav-link.active {
  color: white;
  background: var(--navy-light);
}

.sidebar-footer {
  margin-top: auto;
  padding: 14px 10px;
  color: #aebbd0;
  font-size: 11px;
}

.environment-dot {
  display: inline-block;
  height: 7px;
  width: 7px;
  border-radius: 50%;
  background: #4ade80;
  margin-right: 7px;
}

.main-area {
  flex: 1;
  min-width: 0;
}

.topbar {
  min-height: 94px;
  background: white;
  border-bottom: 1px solid var(--border);
  padding: 20px 38px;
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 20px;
}

.topbar h1 {
  margin: 4px 0 0;
  font-size: 20px;
}

.eyebrow {
  color: var(--muted);
  font-size: 10px;
  font-weight: 700;
  letter-spacing: 1.2px;
}

.page-content {
  max-width: 1450px;
  padding: 32px 38px 60px;
  margin: 0 auto;
}

.page-heading {
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 20px;
  margin-bottom: 24px;
}

.page-heading h2 {
  margin: 0;
  font-size: 24px;
}

.page-heading p,
.panel-header p {
  color: var(--muted);
  margin: 7px 0 0;
}

.button {
  border: 0;
  border-radius: 8px;
  padding: 11px 16px;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  cursor: pointer;
  font-weight: 650;
  font-size: 13px;
}

.button-primary {
  background: var(--blue);
  color: white;
}

.button-primary:hover {
  background: #1d4ed8;
}

.button-secondary {
  background: white;
  border: 1px solid var(--border);
  color: var(--text);
}

.metrics-grid {
  display: grid;
  grid-template-columns: repeat(5, minmax(0, 1fr));
  gap: 15px;
  margin-bottom: 24px;
}

.metric-card {
  background: white;
  border: 1px solid var(--border);
  border-radius: 12px;
  padding: 20px;
}

.metric-label {
  display: block;
  color: var(--muted);
  font-size: 12px;
}

.metric-value {
  display: block;
  margin-top: 12px;
  font-size: 30px;
}

.metric-blue .metric-value { color: var(--blue); }
.metric-purple .metric-value { color: var(--purple); }
.metric-orange .metric-value { color: var(--orange); }
.metric-green .metric-value { color: var(--green); }
.metric-red .metric-value { color: var(--red); }

.panel,
.form-panel {
  background: white;
  border: 1px solid var(--border);
  border-radius: 12px;
  margin-bottom: 22px;
  overflow: hidden;
}

.panel-header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  padding: 22px 24px;
  border-bottom: 1px solid var(--border);
}

.panel-header h2 {
  margin: 0;
  font-size: 16px;
}

.table-wrapper {
  overflow-x: auto;
}

table {
  width: 100%;
  border-collapse: collapse;
  text-align: left;
}

th,
td {
  padding: 15px 22px;
  border-bottom: 1px solid var(--border);
  white-space: nowrap;
}

th {
  background: #fafbfd;
  color: var(--muted);
  font-size: 11px;
  text-transform: uppercase;
  letter-spacing: 0.5px;
}

td {
  font-size: 13px;
}

tr:last-child td {
  border-bottom: 0;
}

.text-link {
  color: var(--blue);
  font-weight: 650;
}

.status-badge {
  display: inline-flex;
  padding: 6px 9px;
  border-radius: 20px;
  font-size: 11px;
  font-weight: 700;
}

.status-queued {
  background: #dbeafe;
  color: #1d4ed8;
}

.status-processing,
.status-running {
  background: #ede9fe;
  color: #6d28d9;
}

.status-retry_scheduled {
  background: #ffedd5;
  color: #c2410c;
}

.status-succeeded {
  background: #dcfce7;
  color: #15803d;
}

.status-dead_lettered,
.status-failed {
  background: #fee2e2;
  color: #b91c1c;
}

.empty-state {
  text-align: center;
  padding: 55px 20px;
  color: var(--muted);
}

.empty-state h3 {
  color: var(--text);
}

.form-panel {
  max-width: 720px;
  padding: 28px;
}

.form-group {
  margin-bottom: 22px;
}

.form-group label {
  display: block;
  font-weight: 700;
  margin-bottom: 9px;
}

.form-group input,
.form-group textarea,
.form-group select {
  width: 100%;
  padding: 12px;
  border: 1px solid #d7deea;
  border-radius: 8px;
  background: white;
}

.form-group input:focus,
.form-group textarea:focus,
.form-group select:focus {
  outline: 2px solid #bfdbfe;
  border-color: var(--blue);
}

.form-group small {
  display: block;
  margin-top: 7px;
  color: var(--muted);
}

.form-actions,
.heading-actions {
  display: flex;
  gap: 10px;
  flex-wrap: wrap;
}

.detail-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 16px;
  margin-bottom: 22px;
}

.detail-grid .panel {
  padding: 22px;
}

.detail-label {
  display: block;
  color: var(--muted);
  font-size: 12px;
  margin-bottom: 12px;
}

.detail-value {
  display: block;
  font-size: 22px;
}

.metadata-list {
  display: grid;
  grid-template-columns: 180px minmax(0, 1fr);
  gap: 16px;
  padding: 24px;
  margin: 0;
}

.metadata-list dt {
  color: var(--muted);
}

.metadata-list dd {
  margin: 0;
  overflow-wrap: anywhere;
}

.code-value {
  font-family: monospace;
}

.flash {
  padding: 13px 16px;
  border-radius: 8px;
  margin-bottom: 20px;
}

.flash-notice {
  background: #dcfce7;
  color: #166534;
}

.flash-alert {
  background: #fee2e2;
  color: #991b1b;
}

@media (max-width: 1100px) {
  .metrics-grid {
    grid-template-columns: repeat(3, minmax(0, 1fr));
  }
}

@media (max-width: 760px) {
  .app-shell {
    display: block;
  }

  .sidebar {
    width: 100%;
    padding: 15px;
  }

  .brand {
    padding-bottom: 15px;
  }

  .sidebar-nav {
    flex-direction: row;
    flex-wrap: wrap;
  }

  .sidebar-footer {
    display: none;
  }

  .topbar {
    padding: 18px;
  }

  .page-content {
    padding: 22px 16px;
  }

  .metrics-grid {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }

  .detail-grid {
    grid-template-columns: 1fr;
  }

  .metadata-list {
    grid-template-columns: 1fr;
    gap: 7px;
  }

  .metadata-list dd {
    margin-bottom: 12px;
  }
}
```

---

# 17. Configure Solid Queue for the test environment

The test environment should not require a separate running worker process.

Open:

`config/environments/test.rb`

Inside the configuration block add:

```ruby
config.active_job.queue_adapter = :test
```

This allows tests to inspect enqueued jobs without actually running Solid Queue.

Keep the development environment configured to use Solid Queue.

---

# 18. Fixtures

Open:

`test/fixtures/work_items.yml`

Replace the contents with:

```yaml
successful_task:
  name: Successful task
  payload: Generate a test report
  status: queued
  failure_mode: succeed
  attempts_count: 0
  max_attempts: 3
  idempotency_key: successful-task-key

fail_once_task:
  name: Temporary failure task
  payload: Simulate one failure
  status: queued
  failure_mode: fail_once
  attempts_count: 0
  max_attempts: 3
  idempotency_key: fail-once-task-key

always_fail_task:
  name: Permanent failure task
  payload: Simulate repeated failure
  status: queued
  failure_mode: always_fail
  attempts_count: 0
  max_attempts: 2
  idempotency_key: always-fail-task-key
```

---

# 19. Automated tests

## 19.1 Retry policy tests

Create:

`test/services/retry_policy_test.rb`

Ensure `test/services` exists:

```bash
mkdir -p test/services
```

File contents:

```ruby
require "test_helper"

class RetryPolicyTest < ActiveSupport::TestCase
  test "first retry waits five seconds" do
    assert_equal 5.seconds, RetryPolicy.delay_for(1)
  end

  test "second retry waits ten seconds" do
    assert_equal 10.seconds, RetryPolicy.delay_for(2)
  end

  test "third retry waits twenty seconds" do
    assert_equal 20.seconds, RetryPolicy.delay_for(3)
  end

  test "delay is capped at sixty seconds" do
    assert_equal 60.seconds, RetryPolicy.delay_for(10)
  end
end
```

## 19.2 Background job tests

Create:

`test/jobs/process_work_item_job_test.rb`

File contents:

```ruby
require "test_helper"

class ProcessWorkItemJobTest < ActiveJob::TestCase
  test "successful task completes on first attempt" do
    item = work_items(:successful_task)

    assert_difference -> { item.execution_attempts.count }, 1 do
      ProcessWorkItemJob.perform_now(item.id)
    end

    item.reload

    assert item.succeeded?
    assert_equal 1, item.attempts_count

    attempt = item.execution_attempts.last

    assert attempt.succeeded?
    assert_not_nil attempt.finished_at
  end

  test "temporary failure schedules another attempt" do
    item = work_items(:fail_once_task)

    ProcessWorkItemJob.perform_now(item.id)

    item.reload

    assert item.retry_scheduled?
    assert_equal 1, item.attempts_count
    assert_equal 1, item.execution_attempts.count

    assert_enqueued_with(
      job: ProcessWorkItemJob,
      args: [item.id]
    )
  end

  test "temporary failure eventually succeeds" do
    item = work_items(:fail_once_task)

    ProcessWorkItemJob.perform_now(item.id)

    ProcessWorkItemJob.perform_now(item.id)

    item.reload

    assert item.succeeded?
    assert_equal 2, item.attempts_count
    assert_equal 2, item.execution_attempts.count
  end

  test "permanent failure reaches dead letter state" do
    item = work_items(:always_fail_task)

    ProcessWorkItemJob.perform_now(item.id)

    item.reload

    assert item.retry_scheduled?

    ProcessWorkItemJob.perform_now(item.id)

    item.reload

    assert item.dead_lettered?
    assert_equal 2, item.attempts_count
    assert_equal 2, item.execution_attempts.count

    assert item.execution_attempts.all?(&:failed?)
  end

  test "duplicate execution does not process an already completed task" do
    item = work_items(:successful_task)

    ProcessWorkItemJob.perform_now(item.id)

    assert_no_difference -> { item.execution_attempts.count } do
      ProcessWorkItemJob.perform_now(item.id)
    end
  end
end
```

The tests invoke the job directly with `perform_now` when we need deterministic execution.

The scheduled retry assertion checks that a follow-up job was enqueued.

## 19.3 Model tests

Create:

`test/models/work_item_test.rb`

```ruby
require "test_helper"

class WorkItemTest < ActiveSupport::TestCase
  test "requires a name" do
    item = WorkItem.new(name: nil)

    assert_not item.valid?
    assert_includes item.errors.attribute_names, :name
  end

  test "requires a positive maximum attempt count" do
    item = WorkItem.new(
      name: "Invalid task",
      max_attempts: 0
    )

    assert_not item.valid?
  end

  test "generates an idempotency key" do
    item = WorkItem.create!(
      name: "New task",
      max_attempts: 3
    )

    assert item.idempotency_key.present?
  end

  test "identifies dead lettered tasks as manually retryable" do
    item = work_items(:always_fail_task)

    item.update!(status: :dead_lettered)

    assert item.can_manually_retry?
  end
end
```

## 19.4 Controller integration tests

Create:

`test/controllers/work_items_controller_test.rb`

```ruby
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
```

## 19.5 Browser system test

Open:

`test/system/work_items_test.rb`

Replace the generated file with:

```ruby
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
```

If the generated test environment cannot find a browser driver, inspect the Rails-generated `test/application_system_test_case.rb` and install/configure the browser driver required by that setup.

---

# 20. Run the tests

First prepare the test database:

```bash
bin/rails db:test:prepare
```

Run the entire test suite:

```bash
bin/rails test
```

Run only the job tests:

```bash
bin/rails test test/jobs/process_work_item_job_test.rb
```

Run only the retry policy tests:

```bash
bin/rails test test/services/retry_policy_test.rb
```

Run the integration tests:

```bash
bin/rails test test/controllers/work_items_controller_test.rb
```

Run the browser system tests:

```bash
bin/rails test:system
```

Do not move on until the normal test suite passes.

---

# 21. Start the application

You need two terminal windows.

Both must be opened in the `retry_lab` directory.

## Terminal 1: Start Rails

```bash
bin/rails server
```

Open:

http://localhost:3000

## Terminal 2: Start Solid Queue

```bash
bin/jobs
```

Keep this process running.

The first terminal serves the web application.

The second terminal processes background jobs.

If the web application is running but the worker is not, tasks may remain queued.

This is intentional: the web server and worker are separate processes.

---

# 22. Manual end-to-end test plan

Use the browser to run the following scenarios.

## Scenario A: Successful execution

1. Open the dashboard.
2. Click Create task.
3. Name it `Successful PDF report`.
4. Choose `Succeed`.
5. Set maximum attempts to 3.
6. Submit.
7. Open the task detail page.
8. Wait for the worker to process it.

Expected result:

- Status: Succeeded.
- Attempts: 1.
- One successful execution record.
- No retry scheduled.
- No error message.

## Scenario B: Temporary failure

Create a task:

- Name: `Temporary email failure`.
- Mode: Fail once.
- Maximum attempts: 3.

Expected behaviour:

1. First execution fails.
2. Attempt history records the exception.
3. Task becomes retry_scheduled.
4. A delayed retry is enqueued.
5. Second execution succeeds.
6. Task becomes succeeded.

Expected final state:

- Status: Succeeded.
- Attempts: 2.
- One failed execution.
- One successful execution.

## Scenario C: Permanent failure

Create a task:

- Name: `Permanent API failure`.
- Mode: Always fail.
- Maximum attempts: 2.

Expected behaviour:

1. First execution fails.
2. Retry is scheduled.
3. Second execution fails.
4. Retry limit is reached.
5. Task becomes dead_lettered.

Expected final state:

- Status: Dead lettered.
- Attempts: 2.
- Two failed execution records.
- Last error visible.

## Scenario D: Manual recovery

1. Open the dead-lettered task.
2. Click Retry task.
3. Confirm it returns to queued.
4. Watch the worker process it.
5. Confirm the old execution history remains visible.

Because this task is configured to always fail, it will eventually become dead-lettered again.

This is expected.

## Scenario E: Worker unavailable

1. Stop the Solid Queue worker with Ctrl+C.
2. Create a successful task in the browser.
3. Refresh the dashboard.

Expected:

- Task remains queued.
- No execution attempt exists yet.

Start the worker again:

```bash
bin/jobs
```

Expected:

- Task gets processed.
- Status becomes succeeded.

This demonstrates why background processing is separate from web requests.

---

# 23. Console inspection

Rails console is useful for debugging and inspecting state.

Start:

```bash
bin/rails console
```

Count tasks:

```ruby
WorkItem.count
```

Inspect statuses:

```ruby
WorkItem.group(:status).count
```

Inspect recent tasks:

```ruby
WorkItem.order(created_at: :desc).limit(10)
```

Inspect a task:

```ruby
item = WorkItem.last
```

Inspect its attempts:

```ruby
item.execution_attempts
```

Inspect the latest attempt:

```ruby
item.latest_attempt
```

Check the retry delay:

```ruby
RetryPolicy.delay_for(1)
RetryPolicy.delay_for(2)
RetryPolicy.delay_for(3)
```

Exit:

```ruby
exit
```

---

# 24. Documentation files to create

Create the following directory:

```bash
mkdir -p docs
```

The project should contain:

```text
docs/
├── ARCHITECTURE.md
├── BUILD_PLAN.md
├── TEST_PLAN.md
├── ENGINEERING_DECISIONS.md
└── BLOG_OUTLINE.md
```

## docs/ARCHITECTURE.md

Document the main architecture:

- Browser sends a request to Rails.
- WorkItemsController creates a WorkItem.
- ProcessWorkItemJob is enqueued through Active Job.
- Solid Queue persists and executes the job.
- DemoTaskProcessor simulates the business operation.
- ExecutionAttempt stores each execution result.
- RetryPolicy calculates delays.
- ProcessWorkItemJob schedules retries.
- DashboardController reads persisted state.
- The browser displays operational information.

Include a simple architecture diagram:

```text
Browser
   |
   v
Rails Controllers
   |
   v
WorkItem
   |
   v
Active Job
   |
   v
Solid Queue
   |
   v
Background Worker
   |
   v
DemoTaskProcessor
   |
   +------ Success ------> WorkItem: succeeded
   |
   +------ Failure ------> ExecutionAttempt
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
```

## docs/BUILD_PLAN.md

Record the build stages:

1. Environment and Rails application.
2. Solid Queue configuration.
3. Database schema.
4. Domain models.
5. Retry policy.
6. Simulated processor.
7. Background job.
8. Manual retry service.
9. Controllers and routes.
10. Web interface.
11. Automated tests.
12. End-to-end verification.
13. Documentation.
14. Final review.

For every stage, record:

- What was implemented.
- Commands executed.
- Files changed.
- Tests passed.
- Outstanding issues.

## docs/TEST_PLAN.md

Record the five manual scenarios in section 22, plus the automated tests in section 20.

Include the expected state transitions and the evidence observed.

## docs/ENGINEERING_DECISIONS.md

Record these decisions:

| Decision | Reason |
|---|---|
| Rails Active Job | Standard abstraction for background jobs in Rails. |
| Solid Queue | Database-backed queue integrated with Rails. |
| PostgreSQL | Persistent relational storage and row-level locking. |
| Separate ExecutionAttempt model | Preserve historical execution data. |
| Application-level retry policy | Learn and control the retry lifecycle explicitly. |
| Exponential backoff | Avoid repeatedly retrying failing operations immediately. |
| Maximum retry limit | Prevent endless processing. |
| Dead-letter state | Preserve tasks requiring operator intervention. |
| Database locking | Prevent concurrent workers from starting the same task simultaneously. |
| Minitest | Use the Rails default test framework. |

Also document the limitations of the educational implementation.

## docs/BLOG_OUTLINE.md

Suggested title:

**Building a Background Job Failure Recovery System in Ruby on Rails**

Sections:

1. Introduction: Why background jobs matter.
2. The problem: What happens when asynchronous tasks fail?
3. Existing approaches: Sidekiq, Solid Queue and Mission Control Jobs.
4. Architecture: Active Job and Solid Queue.
5. Modelling task lifecycle states.
6. Recording execution attempts.
7. Implementing exponential backoff.
8. Handling exhausted jobs.
9. Idempotency and duplicate execution.
10. Database locking and concurrency.
11. Building the operational dashboard.
12. Testing failure scenarios.
13. Limitations and lessons learned.
14. What I would improve for production.

---

# 25. Git checkpoints

Commit after each major milestone.

Initial application:

```bash
git add .
git commit -m "Set up RetryLab Rails application"
```

Database and models:

```bash
git add .
git commit -m "Add work items and execution history models"
```

Retry logic:

```bash
git add .
git commit -m "Implement background processing and retry policy"
```

Web interface:

```bash
git add .
git commit -m "Build background job monitoring dashboard"
```

Tests:

```bash
git add .
git commit -m "Add retry lifecycle and integration tests"
```

Documentation:

```bash
git add .
git commit -m "Document architecture and engineering decisions"
```

---

# 26. Final project directory

The important files we create or modify should look like this:

```text
retry_lab/
│
├── app/
│   ├── controllers/
│   │   ├── dashboard_controller.rb
│   │   └── work_items_controller.rb
│   │
│   ├── jobs/
│   │   └── process_work_item_job.rb
│   │
│   ├── models/
│   │   ├── work_item.rb
│   │   └── execution_attempt.rb
│   │
│   ├── services/
│   │   ├── retry_policy.rb
│   │   ├── demo_task_processor.rb
│   │   └── manual_work_item_retry.rb
│   │
│   ├── views/
│   │   ├── dashboard/
│   │   │   └── index.html.erb
│   │   │
│   │   ├── layouts/
│   │   │   └── application.html.erb
│   │   │
│   │   └── work_items/
│   │       ├── index.html.erb
│   │       ├── new.html.erb
│   │       └── show.html.erb
│   │
│   └── assets/
│       └── stylesheets/
│           └── application.css
│
├── config/
│   ├── database.yml
│   ├── routes.rb
│   ├── environments/
│   │   ├── development.rb
│   │   └── test.rb
│   ├── queue.yml
│   └── recurring.yml
│
├── db/
│   ├── migrate/
│   │   ├── create_work_items.rb
│   │   └── create_execution_attempts.rb
│   ├── queue_schema.rb
│   └── schema.rb
│
├── test/
│   ├── controllers/
│   │   └── work_items_controller_test.rb
│   ├── fixtures/
│   │   └── work_items.yml
│   ├── jobs/
│   │   └── process_work_item_job_test.rb
│   ├── models/
│   │   └── work_item_test.rb
│   ├── services/
│   │   └── retry_policy_test.rb
│   └── system/
│       └── work_items_test.rb
│
├── docs/
│   ├── ARCHITECTURE.md
│   ├── BUILD_PLAN.md
│   ├── TEST_PLAN.md
│   ├── ENGINEERING_DECISIONS.md
│   └── BLOG_OUTLINE.md
│
├── Gemfile
├── Gemfile.lock
├── README.md
└── ...
```

Rails will generate some of these files and directories automatically. The exact migration filenames will have timestamps.

Do not manually create a second copy of a file already generated by Rails.

---

# 27. Definition of done

The project is complete when all of the following are true.

## Application

- [ ] Rails application boots.
- [ ] PostgreSQL connects successfully.
- [ ] Solid Queue is configured.
- [ ] The dashboard loads.
- [ ] The task creation form works.
- [ ] The task list works.
- [ ] Task detail pages work.

## Background processing

- [ ] Tasks are enqueued asynchronously.
- [ ] Solid Queue processes them in a separate process.
- [ ] Successful tasks reach succeeded.
- [ ] Temporary failures are retried.
- [ ] Retry delay follows exponential backoff.
- [ ] Permanent failures reach dead_lettered.
- [ ] Attempts are persisted individually.
- [ ] Manual retry works.
- [ ] Previous execution history is retained.

## Testing

- [ ] Retry policy tests pass.
- [ ] Model tests pass.
- [ ] Job tests pass.
- [ ] Controller integration tests pass.
- [ ] Browser system test passes.
- [ ] All five manual scenarios pass.

## Documentation

- [ ] Architecture documented.
- [ ] Build plan documented.
- [ ] Test plan documented.
- [ ] Engineering decisions documented.
- [ ] Blog outline prepared.
- [ ] Known limitations documented.

---

# 28. Possible future improvements

Do not start these until the first version is working.

1. Authentication and operator accounts.
2. Search and filtering by status.
3. Pagination.
4. Real-time dashboard updates.
5. Job execution duration charts.
6. Failure-rate metrics.
7. Structured logging.
8. Error notifications.
9. Stale-processing recovery.
10. Transactional enqueueing and stronger failure recovery.
11. More rigorous idempotency for external side effects.
12. Concurrency stress tests.
13. Production deployment.

These are possible extensions, not requirements for version one.

---

# 29. The engineering standard

Do not treat a green dashboard as proof that the system is reliable.

The important evidence is:

- What happens when the worker is stopped?
- What happens when a job fails?
- What happens when the same job is enqueued twice?
- What happens when multiple workers attempt the same task?
- What happens when the maximum attempts are exhausted?
- Can an operator understand why the task failed?
- Can the task be recovered without deleting its history?

Those are the questions this project is meant to explore.

**The objective is not to build the biggest application. It is to build a small system whose behaviour you can explain, test and defend in a technical discussion.**
