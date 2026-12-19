# sweet-events delivery plan

[Architectural review](requirements.md#architectural-review)

Draft for Mojo 1.3.0. [N1](../sweet-api-framework/native-migration.md) applies.
All implementation work waits for [S1](../sweet-api-framework/mojo-stability.md)
admission of the entire dependency closure, including generated operations.
Unavailable crypto, transport or durable-store capabilities fail closed.

- [ ] Define the projection and release validator. Exercise additive defaults, two live majors, secret rejection and deterministic upcasting (EVT-01–05, OBX-06).
- [ ] Integrate transaction, claim and inbox paths with the task lease store. Inject clock skew, rollback, concurrent sequence allocation and stale completions (OBX-01–05, OBX-07).
- [ ] Bound retained bytes and storage. Saturate the DLQ, suppress notifications and check alarms, polling progress and admission refusal (OBX-08–09).
- [ ] Revoke the originating principal between attempts and forge a tenant on redrive. Assert zero unauthorized sends or mutations even with valid worker credentials (Durable authority).

## Required acceptance scenarios


1. **Crash recovery across boundaries:** Kill worker (a) after `OBX-01` commit before
   relay claim, and (b) mid-lease before publish completion: store-clock lease lapse
   recovers the row and consumer applies **exactly one** effect.
2. **Relay lease expiry + split-brain race (`OBX-03`/`OBX-04`):** Pause Relay 1 past
   `lease_until` while Relay 2 claims `lease_epoch + 1`: (a) against a fencing-capable
   target, Relay 1's stale `lease_epoch` send is rejected (`0` duplicate publishes);
   (b) against an unfenced target, Relay 1's late DB update fails `WHERE lease_epoch`
   CAS (`SW501`) and duplicate delivery produces **exactly one** consumer effect via
   `OBX-04`.
3. **Ambiguous ack loss (`OBX-07`):** Publish succeeds, ack lost -> row marked
   `ambiguous`, redriven with identical `(source, id)`, deduplicated by `OBX-04` with
   one effect.
4. **Commit-order gap (`OBX-02`):** Tx A allocates `id = 101` and commits *after* Tx B
   (`id = 102`) has already been claimed and published: relay still claims and
   publishes `101` (never skipped).
5. **Cross-producer / cross-tenant dedupe & tamper anomaly (`OBX-04`):** Services `A`
   and `B` both emit `id = "42"` (and Tenants `T1` and `T2` emit matching local IDs):
   all four apply without collision; re-sending `(A, "42", T1, C)` with mutated
   `data` bytes logs `WARNING+` anomaly without overwriting or applying.
6. **Poison-pill HoL isolation (`OBX-05`):** In `CausalSeq` mode, poisoning `order_1`
   `seq = 2` quarantines `seq = 2` after `N` full-jitter attempts, pauses `order_1`
   `seq = 3` without burning `seq = 3`'s attempt counter, and leaves `order_2`
   `seq = 1..M` and other tenants flowing at full throughput; redriving immutable `seq = 2` after repairing the consumer
   unblocks `seq = 3` in order.
7. **Freeze & wire gates (`EVT-02`/`EVT-04`/`EVT-05`/`OBX-06`/`OBX-09`):** Freeze
   rejects `Secret[T]` or `extra = "allow"` in published event schemas and breaking
   field changes without a `.v<n+1>` bump; runtime rejects mismatched `type` suffix vs
   `data_schema_version`, unknown `envelope_version`, and `> max_event_data_bytes`
   payloads; `> 8 KiB` outbox payloads still commit cleanly under `NOTIFY` wake hints;
   `PendingSlot` park byte-scan (`P-M8`) finds zero `RequestArena` views.
