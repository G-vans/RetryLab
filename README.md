# RetryLab

A small Rails 8 application for learning **application-level** background job retries: execution history, exponential backoff, dead letters, crash recovery, and an operator dashboard.

Solid Queue runs the jobs. RetryLab records what happened and decides what should happen next.

This is a teaching system. It is not a replacement for Sidekiq, Solid Queue, or Mission Control, and it is not a production payment processor.

## Requirements

- Ruby 3.2+ (developed with 3.4)
- Rails 8.1
- PostgreSQL
- Bundler

## Setup

```bash
bundle install
bin/rails db:prepare
```

## Run (two processes)

The web process accepts work. The worker process executes it. They are not the same thing.

```bash
bin/rails server    # http://localhost:3000
bin/jobs            # Solid Queue worker + recurring recovery/outbox jobs
```

If the worker is stopped, tasks stay `queued` (or sit in the outbox until a worker can publish them). That is expected.

## Try these scenarios

1. **Succeed** — status becomes succeeded, one attempt.
2. **Fail once** — first attempt fails, retry is scheduled, second attempt succeeds.
3. **Always fail** with max attempts 2 — task becomes dead-lettered; history is kept.
4. **Retry** a dead-lettered task — a new cycle starts; old attempts remain.
5. **Stop `bin/jobs`**, create a task, confirm it does not complete, then start the worker.
6. **Ambiguous** — task moves to `unknown` and is not retried automatically.
7. **Permanent** — dead-lettered on the first failure, no retry.

Optional: submit twice with the same idempotency key. The second request should reuse the first task.

## Tests

```bash
bin/rails db:test:prepare
bin/rails test
bin/rails test:system
```

## Architecture in one page

See `docs/ARCHITECTURE.md` and `docs/ENGINEERING_DECISIONS.md`.

```text
Browser → WorkItemsController → WorkItem + OutboxMessage (primary DB)
                                      ↓
                             OutboxDispatcher
                                      ↓
                          Active Job / Solid Queue (queue DB)
                                      ↓
                           ProcessWorkItemJob
                                      ↓
                           DemoTaskProcessor
                                      ↓
                    success | retry | dead letter | unknown
```

Recurring worker jobs:

- `DispatchOutboxJob` — publishes pending outbox rows to Solid Queue
- `RecoverStaleWorkItemsJob` — fails tasks whose processing lease has expired

## What this project does *not* guarantee

- A lease timeout assumes the original worker is dead. A stuck-but-alive worker can still finish after recovery has started another attempt.
- The idempotency key prevents duplicate **task rows** for the same client key. It does not make an external side effect (for example a card charge) safe to retry.
- There is no authentication. Do not expose the dashboard on the public internet.
- Payment models exist as unfinished domain sketches. They are not part of the running workflow.

## Payments

`PaymentTransaction` / `PaymentAttempt` / `Payments::CreateTransaction` are not wired to jobs or the UI. They are a possible next story, not this demo.
