# Sweet tenancy design

[Architectural review](requirements.md#architectural-review)

Draft under S1/N1 for Mojo 1.3.0.

## Origin and lifetime

Construct TenantContext only after AUTH-06 verification. Check issuer pinning
even on a valid signature. Reject mismatches with tenant selectors including
X-Tenant headers and tenant claims in baggage. Ignore opaque trace IDs for
authority. Establish endpoint identity from verified webhook bytes before
opening an inbox. Public routes have no implicit tenant.

Before suspension detach verified state into AuthSlotPool. PendingSlot holds a
ParkSafe SlotHandle[ParkedAuthContext] with expected generation. Transfer the
WideEventHandle linearly, wipe secrets and reset RequestArena at park. Retain
no StringSpan or pointer into it. Drop stale wakes before dereference.
Across SPSC or durable boundaries copy bounded owned identity bytes and
authenticate the binding per [AUTH-21](../sweet-auth/design.md). Rebuild
context per message, release on every exit including cancellation, and scope
WS/SSE topic membership and publication separately.

## TenantScope

Encode domain/version then each component in fixed schema order as canonical
unsigned shortest-form LEB128 byte length followed by exact authenticated bytes.
Reject missing required fields, overlong lengths, overflow, truncation and trailing
bytes. Tag identity variants and distinguish absent from empty. Use distinct domains
for rate, credential, claim, cache, queue, inbox and topic keys. Compare canonical
scope before granting access even on a digest hit. Never put mutable authorization
versions in effect uniqueness keys. Validate them at release instead.
A pre-auth IP perimeter remains separate from tenant quotas.

Per-tenant background fairness is a capacity decision independent of isolation.
[Tasks Req 8](../sweet-tasks/requirements.md) owns the service guarantee. One candidate for shared queues under contention is deficit round-robin over
bounded tenant lanes with declared work costs, positive quanta and per-lane
admission caps. Reject overflow without borrowing another tenant's identity or
dropping durable work. Require scheduler and tasks owner review of cost accounting
and starvation bounds before promising fairness.

## Database boundary

Freeze rejects bare references and alternate parent-tenant selectors. Require
`FOREIGN KEY (tenant_id, folder_id) REFERENCES folder(tenant_id, id)` using the
child's own tenant and a matching unique parent key. Include tenant in all
tenant-scoped uniqueness checks. Require non-null nonempty tenant values.

At production startup and reconnect verify the effective application role is
non-owner with rolsuper and rolbypassrls false. Require relrowsecurity and
relforcerowsecurity true on each tenant table. Fail readiness on unknown or
unsafe policy composition. Require applicable permissive grants intersected
with AS RESTRICTIVE tenant checks for USING and WITH CHECK on every relevant
command. An additional permissive OR must never broaden tenant visibility.

Inside DbTxHandle bind `SELECT set_config('app.tenant_id', $1, true)` with a
parameter before scoped SQL. For text identifiers compare
`tenant_id = NULLIF(current_setting('app.tenant_id', true), '')` so absent
or empty state denies. Keep the bound application predicate and AUTH-14 filters.
On pool return PgPoolLedger rolls back open work then runs DISCARD ALL outside
the transaction or a verified equivalent under Req 8.8. Invalidate prepared
statement bookkeeping. Poison and close on uncertain cleanup.
