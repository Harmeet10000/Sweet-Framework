# sweet-webhooks delivery plan

[Architectural review](requirements.md#architectural-review)

Draft for Mojo 1.3.0. [N1](../sweet-api-framework/native-migration.md) applies.
All implementation work waits for [S1](../sweet-api-framework/mojo-stability.md)
admission of the entire dependency closure, including generated operations.
Unavailable crypto, transport or durable-store capabilities fail closed.

- [ ] Bind provider profiles to authenticated endpoints and exercise published signing vectors against exact bytes including whitespace changes (WH-01–03).
- [ ] Integrate transactional workers, effect keys and version guards. Exercise stale lease rollback and ambiguous downstream outcomes (WH-04–06).
- [ ] Integrate egress checks, rotation, deadlines and redacted telemetry. Inspect logs and dumps for seeded secrets (WH-07–08, WH-10). Use WH-09 as an application example.
- [ ] Revoke the originating principal between attempts and forge a tenant on redrive. Assert zero unauthorized sends or mutations even with valid worker credentials (Durable authority).

## Required acceptance scenarios


1. **Post-commit / pre-ack & worker crash matrix:** Kill process (a) after `WH-03` DB
   commit before HTTP `2xx` write, (b) during `WH-04` worker lease before effect commit,
   and (c) between outbound domain commit and worker HTTP send: redelivery/recovery
   yields `2xx` re-ack, exactly one inbox row, and **exactly one** business effect.
2. **Concurrent duplicate delivery:** Parallel identical `(provider, tenant_scope,
   event_id)` deliveries during active processing produce one visible effect and `2xx`.
3. **Crypto, bounds & rotation:** Reject expired past timestamps, future-skewed
   timestamps (`> now + future_skew_s`), unsigned-timestamp tampering, invalid MACs
   (`ct_eq` constant-time check), `> max_signature_candidates` headers, and
   `> max_webhook_body_bytes` (`413` pre-DB); accept valid active and non-expired
   retiring secrets during overlap (`WH-02`/`WH-08`).
4. **SSRF, DNS-rebinding & redirect refusal:** Outbound endpoint resolving publicly at
   registration then rebinding to `127.0.0.1`, `169.254.169.254`, `::ffff:169.254.169.254`,
   `64:ff9b::a9fe:a9fe`, or `fd00:ec2::254` at dial time fails pre-`connect()` with
   `SW323`; `301`/`302`/`307`/`308` responses are never followed and leak zero
   signature/`Authorization` headers; `10 MiB` / gzip-bomb receiver responses abort
   within `max_response_capture_bytes` (`SW318`/`SW319`) with bounded RSS (`INV-M8`).
5. **Application example — out-of-order entitlement statechart (`sweet-state`):** Deliver `v3` (`revoke`)
   before `v2` (`renew`): `v2` recorded `ignored_stale`, entitlement remains `revoked`.
6. **Payload tampering on duplicate ID:** Same `(provider, tenant_scope, event_id)`
   with mutated body bytes preserves original inbox row, emits `WARNING+` security
   `WideEvent`, rejects (`409`/`422`), and never applies the second payload.
7. **Replay/tooling safety:** Offline/AX replay disables live outbound webhook dispatch
   unless an explicit local test sink is configured
