# RetryLab architecture

## Processes

1. **Web** (`bin/rails server`) — creates work items and records outbox intentions.
2. **Worker** (`bin/jobs`) — publishes the outbox, executes `ProcessWorkItemJob`, recovers stale leases.

Solid Queue uses a **separate PostgreSQL database**. A normal Active Record transaction cannot cover both the primary database and the queue database. That is why enqueue intentions are stored in `outbox_messages` on the primary database first.

## Task lifecycle

```text
queued → processing → succeeded
queued → processing → retry_scheduled → processing → succeeded
queued → processing → retry_scheduled → processing → dead_lettered
queued → processing → unknown
dead_lettered|unknown → queued  (manual retry; history kept)
```

`processing` is claimed with a row lock and a time-limited lease (`lease_expires_at`).

## Important objects

| Object | Role |
|---|---|
| `WorkItem` | Business task and current cycle |
| `ExecutionAttempt` | One execution of that task |
| `OutboxMessage` | Intention to enqueue `ProcessWorkItemJob` |
| `RetryPolicy` | Exponential backoff (5s, 10s, 20s… cap 60s) |
| `DemoTaskProcessor` | Simulated success / failure |
| `WorkItems::Claim` | Lock, lease, increment attempts, open an attempt row |
| `WorkItems::HandleFailure` | Retry via outbox or dead-letter |
| `WorkItems::MarkUnknown` | Ambiguous or unexpected errors; no automatic retry |
| `WorkItems::RecoverStale` | Treat expired leases as failed attempts |
| `WorkItems::Submit` | Create-or-return by idempotency key |

## Failure classes

| Error | Behaviour |
|---|---|
| `ProcessingErrors::Retryable` | Backoff retry until `max_attempts` |
| `ProcessingErrors::Permanent` | Dead-letter immediately |
| `ProcessingErrors::Ambiguous` | `unknown`; operator must decide |
| Other `StandardError` | `unknown`; operator must decide |
| `ProcessingErrors::StaleLease` | Retryable failure raised by recovery |

## Duplicate work

- **Client retry of HTTP submit:** same `idempotency_key` returns the existing `WorkItem` and does not enqueue again.
- **Duplicate jobs for one task:** `with_lock` skips claim if the item is `processing` or terminal.
- **External side effects:** not solved. A second attempt can still perform the simulated work again after a crash.
