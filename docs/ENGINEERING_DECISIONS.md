# Engineering decisions

| Decision | Reason |
|---|---|
| Active Job | Standard Rails job API |
| Solid Queue | Database-backed queue that ships with Rails 8 |
| Separate queue database | Solid Queue default; forces an explicit outbox because one transaction cannot cover both databases |
| Primary-database outbox | Records “must enqueue this job” next to the work-item write |
| `ExecutionAttempt` rows | History is queryable, not buried in logs |
| Unique `(work_item_id, attempt_number)` | Two workers cannot persist the same attempt number |
| `with_lock` on claim | Serialises concurrent claims for one task |
| Processing lease (`lease_expires_at`) | Detects workers that died after claiming a task |
| Recurring recovery job | Sweeps expired leases without requiring the original worker |
| Exponential backoff, 60s cap | Avoid hammering a failing operation |
| Max attempts + dead letter | Bound work; operator intervention |
| Caller-supplied idempotency key | Duplicate HTTP submits can resolve to one task |
| Typed processing errors | Retryable / permanent / ambiguous / unexpected are different risks |
| `unknown` status | Ambiguous and unexpected failures must not be retried blindly |
| Minitest | Rails default |
| No authentication | Acceptable only as a local learning app |

## Honest limitations

1. **Lease recovery is an assumption.** If a worker is alive but paused longer than the lease, recovery may start another attempt while the first is still running.
2. **Outbox dispatch still talks to a second database.** The outbox makes loss of an enqueue recoverable. It does not make enqueue atomic across both databases.
3. **Task idempotency ≠ side-effect idempotency.** A recovered attempt can run `DemoTaskProcessor` again. A real payment provider needs its own idempotency key and reconciliation.
4. **No operator auth.** The dashboard must not be public.
5. **Payments are unfinished.** Do not describe this repository as PayOps Labs.

## What we would still do for production

- Heartbeats during long work, not only a fixed lease
- Provider-level idempotency and state reconciliation
- Authentication and audit of manual retries
- Stronger transactional outbox publishing (dedicated publisher process, at-least-once with dedupe)
- Concurrency and crash tests in CI against PostgreSQL on every change
