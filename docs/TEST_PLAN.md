# Test plan

## Automated

```bash
bin/rails test
```

Covered:

- Retry delays and cap
- Success, fail-once, always-fail, permanent, ambiguous, unexpected
- Duplicate `perform` on a completed task
- Concurrent claim of one task (two threads, PostgreSQL row lock)
- Stale lease recovery (retry and dead letter)
- Outbox publish and enqueue failure (message stays pending)
- Submit idempotency key reuse
- Manual retry for dead-lettered and unknown tasks
- Controller create / duplicate key / retry
- ExecutionAttempt validations

## Manual (needs `bin/rails server` and `bin/jobs`)

| ID | Action | Expected |
|---|---|---|
| A | Create succeed | `succeeded`, 1 attempt |
| B | Create fail once | fail, then `succeeded`, 2 attempts |
| C | Create always fail, max 2 | `dead_lettered`, 2 failed attempts |
| D | Retry a dead-lettered task | new cycle; old attempts remain |
| E | Stop worker, create task, start worker | stays queued until worker runs |
| F | Create ambiguous | `unknown`, no automatic retry |
| G | Create with the same idempotency key twice | one task |
| H | Leave a task processing and wait for lease (30s) if you simulate a kill | recovery schedules retry or dead-letters |

## Environment used for the reliability pass

- Ruby / Rails / PostgreSQL as in the local machine
- `config.active_job.queue_adapter = :test` in the test environment
