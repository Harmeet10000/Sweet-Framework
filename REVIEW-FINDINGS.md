# Sweet session review packet

Date captured: 2026-12-15  
Workspace: `/home/harmeet/Desktop/Projects/sweet`  
Purpose: hand-off facts for a later, larger-model review. This file collects the session context, edits already made, reviewer findings, current auth-spec decisions, open cross-spec blockers, and verification limits. It is not a claim that any implementation exists.

## 0. Operating constraints and facts

- The work in this session is specification/design work only. Implementation is held by S1/N1.
- `mojo: command not found` in this environment; no Mojo compile/test verification was possible.
- User constraint from the swarm phase: “only touch our own work, not adjacent agents’ concurrent session work.” In practice, later patches were limited mainly to `.kiro/specs/sweet-auth/`. Cross-spec findings below were reported/recorded, not fixed in adjacent files.
- No commits were made in this session segment.
- At capture time:
  - `.kiro/specs/sweet-auth/requirements.md`: 119 lines, modified.
  - `.kiro/specs/sweet-auth/design.md`: 697 lines, modified.
  - `.kiro/specs/sweet-auth/authorization-research.md`: 140 lines.
- Verification run after auth edits: relative-link check and `git diff --check -- .kiro/specs/sweet-auth` passed.

## 1. Original objective and adopted auth direction

Original task: expand `.kiro/specs/sweet-auth/` with an authorization layer inspired by Casbin, OpenFGA/Zanzibar, OPA, Cedar, Cerbos, Permify, Oso, and Better Auth. The user explicitly said to port ideas, not products. Casdoor was excluded. Better Auth was treated as ergonomics inspiration, not an identity provider to port.

Adopted constraints:

- Keep normal request authentication/authorization in self-hosted Mojo; login/OAuth/passkey flows may delegate to an external IdP only for rare flows.
- External PDPs are optional HTTP adapters only. No C FFI or foreign policy runtime under the N1 direction.
- Use one typed frozen authorization model: relationship tuples + rewrite rules + compiled ABAC predicates.
- Lower RBAC roles/statements into the same core at `AppPlan.freeze()`; do not keep a second role engine.
- `Authenticator` proves identity and returns a principal/context.
- `Authorizer` owns `snapshot()`, total `check()`, and total `filter()`.
- `check()` returns `Allow | Deny | Indeterminate`. Default is deny. Deny overrides. Indeterminate never allows; an errored or indeterminate deny guard forces deny.
- `filter()` returns `AlwaysAllow | AlwaysDeny | Conditional(FilterExpr, Exact|Superset) | Unsupported`.
- A filter may over-approximate (`Superset`) but must never under-approximate. Superset candidates must be post-checked before rows, counts, aggregates, exports, or streams are released.
- Route role/scope checks are early rejection only; they do not replace object-level authorization.
- Every protected operation declares one `AuthzContract` with one canonical resource binding. Mismatched path/query/body IDs are freeze errors.
- `sweet-guard` remains responsible for rate limiting, IP rules, security headers, CORS/CSRF at the transport layer, and idempotency; object authorization belongs in auth/authz. Later review found several guard/auth seams needing tightening.
- Snapshot consistency is a security invariant, not a performance knob. A stale authorization snapshot must not authorize a fresher resource row.

Key auth documents:

- `.kiro/specs/sweet-auth/authorization-research.md` — research synthesis and citations.
- `.kiro/specs/sweet-auth/requirements.md` — `AUTH-01`..`AUTH-04A`, `AUTH-05`..`AUTH-18`.
- `.kiro/specs/sweet-auth/design.md` — auth pipelines plus authorization core, filter compiler, snapshot rules, contracts, engines, invariants.

Diagnostics added earlier in the session:

- `.kiro/specs/sweet-agent-experience/diagnostic-catalog.md` gained `SW510`, `SW511`, `SW512` for missing/invalid/unsound authorization contracts.
- At that time the catalog was confirmed to contain `SW101`..`SW503`; there was no `SW599`.
- Later reconciliation found many more canonical codes used by specs but absent from or colliding in the catalog. See §7.

## 2. Parallel spec work already present before the adversarial swarm

These were completed earlier and are context, not newly fixed here:

- `.kiro/specs/sweet-server/`: `.config.kiro`, `research.md`, `requirements.md`, `design.md`, `tasks.md`.
- README/TODO were updated for the server spec.
- Many other specs exist under `.kiro/specs/`, including `sweet-http2`, `sweet-http3`, `sweet-websocket`, `sweet-sse`, `sweet-http-client`, `sweet-resilience`, `sweet-logger`, `sweet-state`, `sweet-validator`, `sweet-scheduler`, `sweet-debugging`, `sweet-memory`, `sweet-observability`, `sweet-guard`, and `mojo-orm`.
- The user later instructed not to edit adjacent/concurrent-session specs; findings in those trees are recorded below as cross-spec blockers.

## 3. Adversarial swarm launched: 12 read-only reviewers

Launched after the auth expansion: 6 SubQ Savant, 4 Muse Ember, 2 Hy4 Flash. All reviewer briefs said read-only, do not edit files, and do not touch the adjacent session’s work.

Completed and captured:

1. Auth implementation realism and debt — completed; findings initially lost at a server-restart/context boundary, then restated by the child.
2. Reconcile diagnostic IDs and links — completed; verdict BLOCK, 10 findings.
3. Auth security and authorization semantics — completed; 10 findings.
4. HTTP client resilience and memory review — completed; full 10 findings restated and captured in §12.
5. Guard and edge security threat model — completed; 10 findings.
6. Verification evidence and testability review — completed; 12 findings.
7. Wisdom Engineer cross-cutting review — completed; 5 top issues plus terse findings.
8. HTTP/3 WebSocket SSE review — completed; 10 findings.
9. State / validator / scheduler review — completed; 10 findings (see §17).
10. Server runtime and HTTP/2 review — completed without an assistant result; no findings captured in parent context. Treat as missing output, not as a clean review.
11. Logger / observability / debugging review — completed; 10 findings (see §19).
12. Operation IR / philosophy / perf review — completed; **BLOCK**, 5 × P1 + 7 × P2 (see §20).

Still outstanding at capture time: none of the 12. (Server/HTTP/2 completed without a result; see §18.)

## 4. Auth patches applied in this session

These patches were applied only to the auth specs. They incorporate reviewer findings where the auth documents owned the defect.

### 4.1 Snapshot, principal, and query lifetime

- `AuthzSnapshot` is now a pure immutable value (schema epoch, monotonic version, store identity, optional consistency token), not a lease, pointer, cursor, database connection, or arena borrow.
- Adapter-local read views are segment-scoped:
  - Local engine pins an immutable snapshot under RCU/hazard or append-only reclamation for one bounded segment.
  - SQL opens/reuses a `REPEATABLE READ` transaction for one bounded segment, never holds a PostgreSQL transaction across a `PendingSlot` park, and re-validates `AtLeast` after resume.
- `VerifiedPrincipal` borrowed spans were separated from the ParkSafe value:
  - `subject_span`, `tenant_span`, and `claims_res` are view-only fields.
  - The cross-park value uses interned subject identity, `tenant_id`, `auth_ver`, role/scope masks, and a bounded/owned claims handle.
  - A 64-bit hash may be used for revocation/telemetry, not as authorization identity.
- Any SQL or remote adapter that parks must copy canonical IDs/attributes into a bounded pending slot; it must not send request-arena pointers after `RequestArena.reset()`.
- JWKS snapshot publication was tightened to release/acquire ordering and deferred reclamation. Child finding called out a relaxed load as a P2; the auth text now requires acquire/release and no torn/retired copy.

### 4.2 Consistency and cross-store rules

- `AtLeast(token)` is valid only for a commit-visible token. An allocated sequence value is not a freshness floor.
- v1 collections require tuples and rows in one PostgreSQL database under one `REPEATABLE READ` transaction/read snapshot.
- Separate-store collection filters are `Unsupported` in v1. The earlier watermark/`MAX(authz_token)` scheme was explicitly rejected because sequence allocation, commit order, and MVCC visibility are different clocks.
- Single-row separate-store checks may use a commit-visible token floor.
- Migration rules were added:
  - Null/missing `authz_token` fails closed until backfill; null is not version 0.
  - Backfill snapshots legacy grants into tuples and assigns `token = backfill_version` in the same transaction while writes are fenced.
  - Dual-read uses tuple-wins with a reconciliation report.
  - Rollback freezes/exports tuples; never silently drops state.
  - A store-birth epoch prevents token comparison across deployments.

### 4.3 Filter soundness

- Removed the `AlwaysAllow` fallback for unrepresentable subtrees under negation.
- `AlwaysAllow` is now allowed only when the permission is provably unconditional: no deny guard and no attribute leaf.
- A widening fallback must emit `Unsupported` or `Conditional(Const(true), Superset)` with mandatory post-check.
- `TupleMember` lowering must include bounded reverse userset expansion and explicit public-grant disjuncts when the relation admits them. If unsupported, force `Superset` or `Unsupported`; direct-membership-only `Exact` plans that omit allowed rows are forbidden.
- v1 SQL filter subset:
  - Attribute compares and direct-tuple `EXISTS` only.
  - Computed/TTU recursion, nullable expressions under negation, or unprovable constructs force `Superset` or freeze-reject `SW512`.
  - Recursive CTEs are not in v1. A future addition requires cycle/visit limits and `statement_timeout`.
  - A plan must not be labelled `Exact` until NULL-corpus differential execution passes.
- Tenant/domain/soft-delete predicates remain conjoined even for `AlwaysAllow`.

### 4.4 Check evaluation

- Positive recursion is a true least fixed point.
- Values computed under an in-progress DFS assumption must not be memoized. Relation SCCs are evaluated to convergence (e.g. semi-naive iteration) before memo publication.
- This fixes the order-dependent example: `a: b | owner`, `b: a`, checked as `b` after `a`, must not retain a false memo for `b` when a base grant exists.

### 4.5 Operation contracts, tenant, and default-deny

- Sensitive-field writes (`owner`, `tenant`, `parent`, `visibility`, sharing scope, role/membership, schema equivalents) require a distinct action/contract; a coarse `update` grant does not imply transfer, escalation, or self-grant.
- Tuple/role administration is itself a protected operation with a bootstrap `system` singleton; self-grant and last-admin removal are denied by default unless explicitly permitted.
- Audit for tuple writes must be in the same transaction; an outbox does not justify returning a token before audit is durable.
- `CheckQuery` and `FilterQuery` now carry mandatory `tenant_id`, derived from the verified principal/session. Engine rejects tenant mismatches; tuple indexes and filters include tenant.
- `AuthPolicy.Strict` is now the freeze default; unauthenticated/public operations require explicit `PublicRoute`.
- Credentialed WebSocket/SSE upgrades are state-changing establishment operations: origin validation plus CSRF-equivalent proof when cookies are present; mutating frames/messages keep their operation-level auth/authz/CSRF/idempotency requirements.
- Freeze text was downgraded honestly: freeze validates the declared contract and generated seam; it is not a whole-program taint analysis. The guarantee comes from the framework-owned `Authorized[T]` load-check-return seam plus canonical binding checks.

### 4.6 Revocation, signer, and PASETO details

- `RevocationFilter` watermark table is bounded: global/tenant floor plus bounded per-subject cache; evict only after TTL expiry or fail closed.
- Replication must use release/acquire epoch publication or SPSC delta with a declared `max_stale`; emergency key blocklist takes a synchronous/fail-closed path.
- Multi-instance revocation must not be called “instant” unless every accepting instance has received the update, a shared revocation store is used, or the operation fails closed.
- Remote PDP decision caching requires a PDP-returned verifiable policy/consistency version in the cache key; otherwise remote caching is disabled.
- itsdangerous subkey contradiction fixed: both normative texts now use `HMAC-SHA256(secret, salt || sep || purpose)`, with `sep` frozen/default `'.'`, and a pinned compatibility vector.
- PASETO prefix bug fixed: `"v4.local."` is 9 bytes and `"v4.public."` is 10 bytes; compare the literal, not a shared hard-coded length.
- Fixed the requirements heading to include `AUTH-04A` (`AUTH-01`..`AUTH-04A`, `AUTH-05`..`AUTH-18`).

### 4.7 Module boundary and implementation honesty notes

- Added one-way module boundary: authorization consumes `VerifiedPrincipal`/`TenantId`; identity code does not import the authorization engine. This permits separate crypto/policy gates.
- Added an implementation-honesty note: trait/ADT illustrations in the design are not claims that Mojo 1.2 admits every construct literally. Implementation direction is concrete/generic engine selection at freeze, one `Outcome[AuthResult]` return, flat tagged compiled tables with `UInt32` indices, and no borrowed `Span` across a park.
- Earlier line count after patches: design 697 lines, requirements 119 lines, research 140 lines.

## 5. Auth implementation realism findings (P0/P1/P2-10) and disposition

Source: “Auth implementation realism and debt,” restated after restart.

| ID | Finding | Disposition in auth specs | Still open / decision needed |
|---|---|---|---|
| P0-1 | ADTs/traits not admitted in Mojo 1.2: recursive payload enums/`Span` children, trait by value, `out auth_ctx` plus `Outcome`; operation-ir holds sum-type storage pending `@stable` admission. | Partially addressed: design now says illustrative authoring surface; concrete/generic engine; one outcome; flat tables; no span across park. | Needs an S1 spike/admission record per remaining ADT/trait used in code. |
| P0-2 | `AuthzSnapshot` cannot simultaneously be SQL lease, ParkSafe, ≤256 B, cross-core valid. PostgreSQL txn lives on one core connection. | Addressed: snapshot is pure value; SQL txn segment-scoped; local RCU/hazard; reacquire/revalidate after park. | Future reviewer should check whether any text still implies lease-held SQL snapshots. |
| P0-3 | Watermark/`AtLeast` assumes scalar versions order MVCC visibility. Cross-store collections need a distributed transaction. | Addressed for v1: cross-store collections `Unsupported`; shared PG required for collections; commit-visible token only. | Single-row cross-store semantics still need a proof/test plan. |
| P0-4 | `SqlFilterCompiler` is a second query planner; unbounded recursive CTEs; NULL semantics mismatch; polarity under `Not`/`Difference` undetectable after lowering. | Addressed for v1: direct subset only; recursive/nullable-negation → `Superset` or `SW512`; no `Exact` claim without NULL differential. | Need NULL-corpus differential harness. |
| P1-5 | No migration path for existing rows; null token, backfill ordering, dual writes, rollback, store birth unspecified. | Addressed: fail-closed null, same-txn backfill, fencing, tuple-wins dual-read, rollback export, store-birth epoch. | Needs concrete migration tooling/task in implementation roadmap. |
| P1-6 | Tuple-write administration, audit atomicity, invalidation, backpressure missing. | Mostly addressed: protected tuple admin, bootstrap singleton, audit in txn, local replica `max_stale` fail-closed. | Snapshot-publication churn bounds/write-rate policy still unspecified. |
| P1-7 | Freeze-time contract derivation cannot detect handler data-flow bypass; no taint edge in `CanonicalOpIR`; `Authorized[T]` absent from operation-ir. | Auth text downgraded honestly; contract is declared/required and seam-owned. | Cross-spec: `operation-ir.md` still needs `authz_contract` and freeze pass. See §8. |
| P1-8 | Three implementations of one semantics; two role authorities; remote PDP = second compiler. | Partially addressed: bitsets are derived hints only; tuple state wins; remote v1 does not parse foreign ASTs. | Decide whether to delete remote PDP entirely (see §10). |
| P2-9 | AUTH-10/AUTH-18 gates unfalsifiable as priced; circular differential tests; no deterministic race harness. | Partially: property/filter/race tests named; external gates remain aspirational until harness defined. | Add cheap falsifiers first: property `check(r)=Allow ⇒ filter admits r`, generated NULL SQL corpus, record/replay interleaving scheduler. |
| P2-10 | Constant-time barriers, zeroization, exact 128 B layout unadmitted; spans contradict Law L6. | Lifetime issue addressed; barriers/zeroization still need S1 spike and disassembly evidence. | Replace exact layout claim with `sizeof`/layout assertion or drop “exact” marketing. |

Reviewer’s single simplification: delete cross-store machinery (remote PDP, decision cache, watermark/`AtLeast` collection path, `Superset` post-check apparatus) and mandate one PostgreSQL `REPEATABLE READ` topology, v1 filters limited to attribute compares plus direct-tuple `EXISTS`. The parent session did not adopt wholesale deletion; it adopted a restricted v1 subset above. A future reviewer should decide whether full deletion is preferable.

## 6. Auth security/semantics findings and disposition

| # | Severity | Finding | Auth disposition |
|---|---|---|---|
| 1 | P1 | §9.3 allowed an unrepresentable subtree under negation to collapse to `AlwaysAllow`, silently dropping deny guards/conditions. | Fixed: `Unsupported` or `Conditional(Const(true), Superset)` with mandatory post-check; `AlwaysAllow` only unconditional. |
| 2 | P1 | Guard idempotency lease steal has no fencing (see §9). | Cross-spec; not edited. Auth now notes replay/upgrade concerns generally. |
| 3 | P2 | `TupleMember` lowering omitted userset expansion and public grants → false negatives. | Fixed: include expansion/public or force superset/unsupported. |
| 4 | P2 | DFS in-progress memoization is not LFP and is order-dependent. | Fixed in requirements/design. |
| 5 | P2 | JWKS relaxed load for epoch publication. | Fixed: acquire/release and deferred reclamation. |
| 6 | P2 | Signer subkey derivation contradicted across requirements/design. | Fixed: both use `salt || sep || purpose` with pinned vector. |
| 7 | P2 | Guard IP tarpit before auth but must exempt authenticated principals (see §9). | Cross-spec; not edited. |
| 8 | P2 | `OperationSpec` and freeze pipeline never include `AuthzContract`. | Cross-spec blocker; auth text demands it, operation-ir still lacks it. |
| 9 | P2 | `RevocationFilter` replication has no consistency contract. | Auth fixed: bounded replication, `max_stale`, fail-closed key kill, bounded table. |
| 10 | P3 | “Exact 10-byte prefix” wrong for `v4.local.` (9 bytes). | Fixed. |

Reviewer also confirmed the three-valued Kleene truth tables and Cedar-style deny override were correct, and PASETO CMT-4 / Ed25519 cofactored verification matched the cited specs in substance.

## 7. Diagnostic/link reconciliation — verdict BLOCK

Source: “Reconcile diagnostic IDs and links.” All cited line numbers verified; review was read-only.

| # | Sev | Location | Defect |
|---|---|---|---|
| 1 | P0 | `diagnostic-catalog.md:22-24` | `SW401/402/403` AX meanings collide with production detectors; canonical table relocated them to `SW451/452/453` (`sweet-debugging/design.md:285`), and `DBG-I10` (`:421`) calls colliding `SW401` a build failure. |
| 2 | P0 | `diagnostic-catalog.md:15-16` | `SW105/SW106` contradict `operation-ir.md:262`: SW105 = undeclared capability, SW106 = non-`ParkSafe`; “duplicate route shape” is `SW203`. |
| 3 | P1 | `diagnostic-catalog.md:8-30` | Catalog omits ~28 canonically assigned codes (`SW203-214`, `SW310-324`, `SW404-409`, `SW451-453`) while claiming to define product requirements. |
| 4 | P1 | `sweet-logger/design.md:181` | Claims `verification/registry/invariants.json` maps `INV-LOG-1..10`; registry has zero `INV-LOG` entries. |
| 5 | P2 | `README.md:39` | `INV-LOG-1..7` vs owning spec `INV-LOG-1..10`. |
| 6 | P2 | `http-client-and-logger-enhancement/design.md:315-321` | Competing logger namespaces `INV-L1..L6` vs `INV-LOG-1..10`, no mapping. |
| 7 | P2 | `sweet-http2/design.md:288-289`, `sweet-state/requirements.md:71` | `SW303/SW304` multi-way meaning divergence. |
| 8 | P2 | `sweet-server/tasks.md:8` | Broken anchor `typed-config` vs heading `Typed Configuration` at `sweet-server/requirements.md:49`. |
| 9 | P3 | `.../history/implementation-roadmap.md:859` | Broken relative link to `.kiro/docs/supported-environments.md`; frozen history, follow-up only. |
| 10 | P3 | `sweet-auth/requirements.md:28` (old) | Heading said `AUTH-01..AUTH-18` but there were 19 items due to `AUTH-04A`. Fixed in auth. |

Clean checks from that reviewer: no catalogued code unused; range endpoints are placeholders; `INV-AUTH-*` and `INV-L1..L6` each have a single defining site; README-referenced spec files resolve.

Highest-risk inconsistency: `SW401` dual definition — “stale snapshot/edit” in catalog vs “ephemeral-port/`TIME_WAIT` saturation” in debugging — because `DBG-I10` makes colliding `SW401` meanings a build failure that current specs trigger.

## 8. Wisdom Engineer top issues and relevant terse findings

### 8.1 Top 5

1. **Generation/epoch width specified four ways.** `request-lifecycle-perf.md:45` uses 16-bit generation; `execution-model.md:16` mandates 32-bit and explicitly rejects 16-bit due to 655 ms wrap; `operation-ir.md:227` uses 32-bit non-zero generation; `sweet-http-client/design.md:396` uses 48-bit; `sweet-server/design.md:220` uses `UInt32`; `sweet-state/requirements.md:69` uses 64-bit scope epoch. Recommendation: `sweet-memory` owns exactly one `GenerationalHandle`; candidate simplest design is `user_data` is the 64-bit handle, op-kind/slab/index in slab header. Parent disposition: cross-spec, not edited.
2. **`VerifiedPrincipal` borrows `RequestArena` but must survive park.** Evidence: `sweet-auth/design.md:46-47`, `execution-model.md:18`, `operation-ir.md:149`; object-check flow authenticates → DB park → authorize. Auth disposition: partially fixed by view/ParkSafe split; future reviewer should verify no borrowed principal path remains.
3. **`OUT-5` linear `Outcome` non-drop not enforceable in Mojo 1.2.** `operation-ir.md:95` promises rejection of implicit copy/silent drop; Mojo 1.2 ASAP destruction and lack of linear types prevent a freeze pass from proving consumption through fields/arrays/`PendingSlot`. Recommendation: downgrade to “no silent loss” via `consume_or_report()` seam and metrics; keep decidable `SW201` wire-mapper check. Cross-spec, not edited.
4. **Two request pipelines.** Guard fixes 8 stages (`TrustedProxy → IP Shield/OPTIONS → CORS/Headers → Auth → CSRF → GCRA → Body → Idempotency`), while `operation-ir.md:122` makes `middleware_ids` an ordered per-operation list. Composition undecidable. Recommendation: declare guard stages as fixed perimeter in operation-ir; restrict `middleware_ids` to declared inner/pre/post position; freeze rejects duplicate perimeter responsibilities. Cross-spec, not edited.
5. **`sweet-auth` is two products.** `AUTH-01..10` crypto vs `AUTH-11..18` authz engine share one package/gates. Recommendation: split `sweet-auth` vs `sweet-authz`, or enforce one-way dependency and separate S1 exit checklists. Auth disposition: added one-way boundary note; package split remains an open decision.

### 8.2 Terse findings captured

- Header budget three owners/values: requirements 8 KB vs operation-ir/execution-model 16 KiB default / 65,535 cap.
- `SW406` means three different things across guard/state/client specs. One registry, one meaning.
- `ClientReqSlot` claimed 128 B but listed fields sum to 120 B (reserved should be 31 B, not 23).
- `.rodata` `TransitionRow.entry_mask` patched at runtime contradicts immutable table claim.
- `RevocationFilter` watermark table unbounded/replication unspecified — auth text now bounded; replication still needs implementation proof.
- Egress canonicalization only handles well-known NAT64 prefix; network-specific NAT64 prefixes may pass as global IPv6.
- Durable idempotency key stability across crash replay was flagged (details truncated in captured summary).

## 9. Guard threat-model findings (cross-spec; recorded, not edited)

| # | Sev | Finding | Owner / next action |
|---|---|---|---|
| 1 | P0 | Idempotency lease-stealing and `5xx` release permit duplicate side effects. No fencing token on `Completed`; ambiguous external commit + lost response released as retryable. | `sweet-guard`: add lease epoch/fencing token; treat ambiguous external outcomes as `Indeterminate`; heartbeat only with proven deadline. |
| 2 | P0 | WebSocket/SSE upgrades bypass stated CSRF/per-operation perimeter. GET upgrade and Extended CONNECT not covered; per-message GCRA/idempotency absent. | `sweet-guard`/`sweet-server`; auth now states credentialed upgrades are state-changing establishment ops. |
| 3 | P1 | `NodeExact` and `FailToLocal` multiply quotas across processes/nodes (`SO_REUSEPORT` workers, multinode failure). | `sweet-guard`/`sweet-server`: freeze-fail or divide quota; require `FailClosed` for strict gates. |
| 4 | P1 | Account-keyed login throttling impossible at specified pipeline position; body parse after auth/GCRA; distributed stuffing bypasses IP-only limits. | `sweet-guard`/`sweet-auth`: add pre-auth bounded login stage. |
| 5 | P1 | Idempotency replay can bypass current object authorization and cross-issuer identity. Scope hash omits issuer/scheme/API-key identity. | `sweet-guard` + authz contract: include issuer/scheme/API-key identity; re-run authz or bind replay to authz version. |
| 6 | P1 | Core authorization types omit tenant → cross-tenant tuple matches. | Auth: mandatory `tenant_id` added to queries. Verify all adapters/indexes in implementation. |
| 7 | P1 | Default-deny opt-in under `AuthPolicy.Strict`, not actual default. | Auth: Strict is now freeze default; framework example in `sweet-api-framework/design.md` must be aligned. |
| 8 | P2 | Distributed GCRA clock domain and limit-key composition undefined. Monotonic timestamps incomparable across hosts; `canonical_key_bytes` undefined. | `sweet-guard`: remote stores return deltas; define limit-key tuples. |
| 9 | P2 | CORS preflight exits before matcher latched; port normalization ambiguous. | `sweet-guard`: run `OriginMatcher` before preflight exit; canonicalize serialized origin. |
| 10 | P2 | Server framing/timeout/decompression budgets placeholders; `0 = unlimited`; wire vs decoded cap ambiguity. | `sweet-server`/`sweet-guard`: concrete defaults, forbid unlimited security limits by default, separate wire/decompressed caps. |

Additional auth-security finding in same area: guard IP tarpit at Stage 2 vs auth at Stage 4 cannot exempt already-valid principals. Suggested fix: Stage-2 penalty decision, post-Stage-4 enforcement only when no principal verified.

Highest-risk guard gap: slow external operation loses lease and is stolen, or provider commits then `5xx` releases claim; same mutation can execute twice.

## 10. Verification/testability findings (cross-spec; auth-relevant subset noted)

| # | Sev | Finding | Relevance |
|---|---|---|---|
| 1 | P0 | Contradictory `io_uring user_data` layout: perf blueprint mandates 16-bit generation that memory spec declares ABA hazard; client uses third 48-bit layout. | Cross-spec; canonical handle still undecided. |
| 2 | P1 | ORM regression gate enforces superseded thresholds 20–100× looser than requirements. | `mojo-orm` owner. |
| 3 | P1 | `< 15 ns` statecharts claim has no falsifiable timing gate. | `sweet-state`. |
| 4 | P1 | “Zero-copy validation for 90% of string operations” has no denominator/corpus. | `sweet-validator`. |
| 5 | P1 | Auth constant-time gate names no tool/threshold/reference implementation. | Auth owner: name harness/reference/threshold or downgrade wording. |
| 6 | P2 | Absolute “timing-indistinguishable” login claim with no statistical test. | Auth: restate as dudect-style thresholded claim. |
| 7 | P2 | ORM throughput requirement simultaneously normative and “aspirational”; `[est.]` used as SHALL. | `mojo-orm`. |
| 8 | P2 | Migration round-trip `~=` undefined. | `sweet-validator`. |
| 9 | P2 | README states unmeasured design targets as achieved capabilities (“hit 10 µs/req”, “~8–20 ns”, “`<15 ns`”). | Root README owner: use target/design-goal wording + measurement status. |
| 10 | P2 | Universal-quantification fuzz/property claims without bounded generator/seed/iteration budget. | Memory/observability owners. |
| 11 | P3 | `sweet-server` reload/rollback required but no failure-injection gate. | Server owner. |
| 12 | P3 | SSE idle-CPU number lacks hardware/denominator/method. | SSE owner. |

Most likely false marketing statement: `README.md:24` “How does Sweet hit its 10 µs/req lifecycle budget” while implementation is S1/N1-held and targets are `[design]`.

## 11. HTTP/3 + WebSocket + SSE findings (cross-spec; recorded, not edited)

| # | Sev | Defect | Owner |
|---|---|---|---|
| 1 | P1 | QUIC receive pipeline has no coalesced-packet loop; datagram may contain Initial+Handshake / Initial+0-RTT+Handshake. | `sweet-http3`: bounded per-packet loop using Length; account per logical packet. |
| 2 | P1 | No QUIC key-update state machine or AEAD limits; only contractual bullet/state item. | `sweet-http3`: epochs prev/current/next, key_phase, update bounds, §6.6 limits, `KEY_UPDATE_ERROR`, zeroize. |
| 3 | P1 | Stack-allocated per-stream frame header used with async `SEND_ZC`/io_uring → use-after-return. | WS/SSE: owned slot-pinned submission descriptor for async; stack only for synchronous `writev`. |
| 4 | P1 | WS-over-H2/H3 flow-control credit excludes WS header/mask bytes → window leak/deadlock. | WS/H3: credit all stream bytes consumed (header+mask+payload+control); debit DATA varint on egress. |
| 5 | P1 | `ReplayRing` entries can be overwritten while subscriber spans queued → corruption. | SSE: refcounted immutable slabs or copy at enqueue; overwrite only at refcount 0. |
| 6 | P2 | Connection migration lacks per-path reset rules and `disable_active_migration`. | H3: per-path cwnd/RTT/PMTU/PTO/anti-amp state; reset rule + port-only exception; CID retirement. |
| 7 | P2 | H3 has no GOAWAY lifecycle despite server design requiring H3 GOAWAY on drain. | H3/server: two-GOAWAY shutdown, last-processed stream ID, retry semantics, peer GOAWAY. |
| 8 | P2 | H1 upgrade hands post-header bytes to `WsCodec` without rejecting request body → smuggling/desync primitive. | WS: require no body/`Content-Length: 0`, no `Transfer-Encoding`; define layer ownership after `101`. |
| 9 | P2 | One `timer_handle`/`deadline_ms` cannot represent concurrent WS deadlines (pong, write-stall, close grace, shutdown). Same shape in SSE. | WS/SSE: deadline multiplexer or multiple timer nodes; no unrelated cancellation. |
| 10 | P2 | SSE `id:` NUL handling contradicts WHATWG and Sweet client parser; server strips NUL and emits mutated id, replay keyed by original. | SSE: omit `id:` line on NUL or make sanitized id canonical everywhere; reconcile 256 B vs 128 B field. |

Most likely deadlock/leak: WS over H3 Extended CONNECT (`Http3Tunnel` + `WsCodec` + shared `HeadroomSlab`) — inbound QUIC credit withheld until WS consumption while outbound gated on same connection window; combined with stack-header lifetime and payload-only credit leaks.

## 12. HTTP client resilience/memory review (full text restated)

Review was read-only; no files edited. Full findings restated by the child after the parent captured only a summary.

| # | Sev | Defect | Evidence / fix |
|---|---|---|---|
| 1 | P0 | Replayable request bodies have no survivable owner across retry park/hedge. `RetryState` must never hold raw arguments, yet owned input is compacted into a 256 B `PendingSlot` after `RequestArena` reset; hedge assumes `tx_refcount` quarantine absent from HTTP layouts, no epoll decrement owner. | `sweet-resilience/requirements.md:56`; `design.md:41,119-122`; `sweet-http-client/requirements.md:237`; `design.md:397-400`. Fix: generation-stamped connection-tier replay-slab handle charged as `BudgetedPark`; separate epoll/io_uring release; freeze-reject unmaterialised streaming bodies. |
| 2 | P0 | `RetryIfResult` conflicts with “no replay after response bytes delivered.” Resilience permits retrying `Ok` but also says `Ok` returns immediately; neither drains/discards/retires HTTP `BodyLease` before parking. | `sweet-resilience/requirements.md:55`; `design.md:36-41`; `sweet-http-client/requirements.md:219`. Fix: exclude delivered HTTP responses from `RetryIfResult`, or require HTTP terminal disposition + connection-sync proof before budget charge/park by one named finalizer. |
| 3 | P0 | `SingleFlight` lacks coalescing key and extends deadlines. No canonical key over method/path/query/headers/body; `effective_deadline = max(active_waiters)` lets later waiter extend exchange beyond earlier waiter’s parent deadline. | `sweet-http-client/design.md:159`; `requirements.md:218,277,284`. Fix: key on canonical frozen request bytes excluding trace IDs; use `min(waiter deadlines)`; check each waiter before delivery. |
| 4 | P0 | Retry-budget floor, authority, charging point, and nesting cap contradict. Normative floor is `1`, task plans say `3`; HTTP charges next origin, resilience charges `budget_id`, HTTP FSM consumes before feasibility; `allowed` comparison unstated; `RES-12` only surfaces amplification `>4`. | `sweet-http-client/requirements.md:218`; `design.md:355`; `tasks.md:28`; `sweet-resilience/design.md:39-41,64`; `requirements.md:58,67`; `tasks.md:10`. Fix: one owner/key, floor `1`, charge once after feasibility, define `eff_retries < allowed`, enforce nested product cap. |
| 5 | P1 | Circuit-breaker probes are stale-prone, abort-renewable, and double-count hedge legs. `ProbeOk`/`ProbeFail` lack `(epoch, probe_id)`; `ProbeAbort` only decrements inflight; breaker per-leg inside Hedge; remote `Open` recomputes jittered `open_until_ns`. | `sweet-resilience/design.md:22,96-109`. Fix: bind completions to epoch/probe ID, count aborted probes toward reopening, one outcome per original, broadcast absolute `open_until_ns`. |
| 6 | P0 | ORM direct-to-wire projection bypasses cursor/session lifetime it still needs. PG bytes stream into HTTP slab bypassing Session/arena while `Pull[Row, SessionScope]` lives in `PendingSlot`; session/connection scope not ≤256 B `ParkSafe`; slow HTTP pins PG portal/connection; oversize rows/deadline binding unaddressed. | `mojo-orm/design.md:323,2351-2354`; `sweet-memory/requirements.md:110,129`; `design.md:265,427`. Fix: pointer-free cursor handle with charged `BudgetedPark`, `min(HTTP total, statement)` deadline, bounded spill, exactly-once `PortalClose`/poison-or-return. |
| 7 | P0 | ORM pool sketch violates per-core ownership and forcibly reclaims live connections. Global `MPMCQueue` + atomics contradict INV-M1/per-core ledger; checkout validates 1–3 ms despite `<500ns` claim and poll-waits without `Abort`; `force_reclaim` has no generation/cursor quiescence. | `mojo-orm/design.md:38,393-415,459-494,517-544`; `sweet-memory/design.md:336-338`. Fix: per-core async checkout under inherited absolute deadline; generation-checked quarantine after cursor close/kernel drain. |
| 8 | P1 | `PublicOnly` egress confinement bypassed via forward proxy. Binary-IP gate validates proxy `sockaddr`; proxy resolves/connects to CONNECT target, reaching private/metadata targets; H3-over-CONNECT semantics absent. | `sweet-http-client/requirements.md:246-247`; `design.md:136-140,380-381`. Fix: attested egress-filtering proxy, reject private/metadata literals, forbid H3 race through HTTP CONNECT absent admitted mechanism. |
| 9 | P1 | `BodyLease` chunk ownership across park/pause has competing finalizers and no stall timer. Lease lacks rx-slab handle/epoch/consumer generation; `ReadingBody` arms no total/read-stall deadline, no paused state; HTTP client, `PendingSlot`, consumer drop all claim finalization. | `sweet-http-client/design.md:357-369,400`; `sweet-memory/requirements.md:110`; `design.md:248,265`. Fix: `(rx_handle, epoch, consumer_gen)`, copy out or transfer lease into parked state, arm deadlines on entry/pause, HTTP client sole idempotent finalizer. |
| 10 | P1 | H3/H2 race may pool Alt-Svc authority under wrong origin and lacks bounded race configuration. Winner installs in original `OriginPool` despite authority change; candidates × addresses unbounded; `protocol_race_delay_ms` no default/range; `loser_refs==0` no per-transport decrement owner. | `sweet-http-client/design.md:122-124,379-386`; `requirements.md:275`. Fix: pool by negotiated authority/TLS profile, bound delay/total candidates, specify loser-ref decrement per transport. |

Most likely UAF: Finding 9 — streamed HTTP consumer waits holding a chunk view into receive slab; arena resets and slab reused; resumed code reads stale view because `BodyLease` has no epoch/generation to reject it.

## 13. Auth-related patches made after the HTTP/3 completion

After the H3/WS/SSE completion, auth was patched for the credentialed-upgrade seam that overlaps auth/guard:

- Requirement: credentialed WebSocket/SSE upgrades require origin validation + CSRF-equivalent proof; mutating frames/messages remain under operation auth/authz/CSRF/idempotency.
- Design: transport CSRF gate now explicitly treats credentialed WS/SSE upgrade as state-changing establishment, not exempt `GET`.

No H3/WS/SSE files were edited.

## 14. Open decisions for the future big-model review

1. **Canonical generational handle.** Decide one owner/definition. Candidates: (a) 48-bit generation + 16-bit slot with op-kind recovered from slab header; (b) 32-bit generation + 24-bit slot + 8-bit op-kind in `user_data`. The 16-bit layout in `request-lifecycle-perf.md` is explicitly unsafe under stated memory requirements.
2. **Delete vs restrict cross-store machinery.** Options: (a) adopt reviewer’s wholesale deletion (no remote PDP, no decision cache, no cross-store watermark, no Superset post-check apparatus; shared PG only); (b) keep current restricted v1 (shared PG for collections, direct SQL subset, remote only canonical/decision). Decide based on product intent.
3. **Split `sweet-auth` vs `sweet-authz`.** Current auth specs added a one-way boundary note only. Decide whether package split is required now.
4. **Diagnostic registry ownership.** Create one normative registry and repair collisions (`SW401`, `SW105/106`, `SW303/304`, `SW406`), add omitted codes, and decide whether `SW510-512` remain auth-owned.
5. **`operation-ir.md` integration.** Add `authz_contract: Optional[AuthzContract]` to `OperationSpec` and an explicit authorization validation pass emitting `SW510-SW512`; resolve where guard’s 8 stages compose with `middleware_ids`; decide `Outcome` linearity wording and whether a consume seam replaces `OUT-5`.
6. **Auth verification gates.** Downgrade or operationalize: dudect threshold/sample budget, named reference implementations, LLVM verifier tool/path, NULL-corpus differential, interleaving scheduler.
7. **Guard idempotency.** Add fencing token/lease epoch and ambiguous-outcome handling; bind replay to current authorization decision or version; include issuer/scheme/API-key identity in scope.
8. **Request pipeline.** Decide single effective order for proxy/IP/CORS/auth/CSRF/GCRA/body/idempotency vs app middleware; freeze should reject duplicate perimeter responsibilities.
9. **Header/timeout/body budgets.** Pick one header budget owner/value; freeze concrete timeouts; forbid unlimited security limits by default; separate compressed vs decompressed caps.
10. **QUIC/WS/SSE correctness.** Coalesced packets, key-update/AEAD limits, GOAWAY, migration resets, async header ownership, flow-control byte accounting, replay refcounts, multi-deadline timers, SSE NUL semantics.

## 15. Files a future reviewer should inspect first

Auth core:

- `.kiro/specs/sweet-auth/requirements.md`
- `.kiro/specs/sweet-auth/design.md`
- `.kiro/specs/sweet-auth/authorization-research.md`

Cross-spec blockers:

- `.kiro/specs/sweet-api-framework/operation-ir.md`
- `.kiro/specs/sweet-api-framework/request-lifecycle-perf.md`
- `.kiro/specs/sweet-api-framework/execution-model.md`
- `.kiro/specs/sweet-agent-experience/diagnostic-catalog.md`
- `.kiro/specs/sweet-guard/requirements.md`
- `.kiro/specs/sweet-guard/design.md`
- `.kiro/specs/sweet-server/design.md`
- `.kiro/specs/sweet-http3/design.md`
- `.kiro/specs/sweet-websocket/design.md`
- `.kiro/specs/sweet-sse/design.md`
- `.kiro/specs/sweet-http-client/design.md`
- `.kiro/specs/sweet-memory/requirements.md`
- `.kiro/specs/sweet-state/requirements.md`
- `.kiro/specs/sweet-logger/design.md`
- `.kiro/specs/mojo-orm/requirements.md`
- `.kiro/specs/mojo-orm/design.md`
- `README.md`

## 16. Bottom line

The auth design now has a coherent v1 security posture: pure-value snapshots, shared-PG collections, direct SQL subset, sound filters, LFP check semantics, mandatory tenant, sensitive-field authority, fail-closed migration/revocation, and honest freeze limits. The largest remaining risks are not local auth wording; they are cross-spec ownership failures: diagnostic collisions, handle/generation divergence, unenforceable `Outcome` linearity, pipeline-order ambiguity, missing `AuthzContract` in `operation-ir.md`, guard idempotency fencing, and protocol lifetime/flow-control defects in H3/WS/SSE.

## 17. State / validator / scheduler findings (added after first capture)

Source: “State validator scheduler review.” Read-only; no repo files edited by reviewer. Toolchain probes in `/tmp/opencode/mojochk/` on pinned Mojo 1.2.0 `2016d0cd`: `defer`, `InlineArray`, `cttz`, and `count_trailing_zeros` all failed with unknown-declaration errors. This corroborates the auth review’s warning that several spec idioms are not admitted by the pinned toolchain as written.

| # | Sev | Defect | Minimal fix direction |
|---|---|---|---|
| 1 | P0 | Bit iteration conflated with SCXML document/depth order. `exited_mask`/`entered_mask` claim leaf-to-root/root-to-leaf order, but bits are indexed by pinned `@state_id`; `cttz(active_mask)` yields ascending ID order, unrelated to depth/document order. Conflict preemption uses leaf-scan order, not `priority_order`. | Freeze must assign IDs in document order and prove it, or store depth/document-rank permutations and iterate those. Falsifier with deliberately permuted `@state_id`s. |
| 2 | P0 | Pure kernel commits next snapshot before fallible effects run; scopes cancelled before exit actions. If entry/invoke spawn fails or abort fires, actor sits in a snapshot claiming states entered whose scopes were never armed; no rollback/compensation/terminal rule. | Single commit point (stage effects → commit → publish), per-phase abort/rollback semantics, exit actions before scope cancellation per SCXML. |
| 3 | P0 | One global `history_mask` cannot represent per-compound history; nested compounds overwrite each other; shallow restore on parallel drops all but lowest-ID child via `cttz`. Stale bits can satisfy `saved != 0`. | One saved configuration per history pseudo-state/compound slot; restore all active direct children for shallow-on-parallel; define save timing per microstep. **Hardest post-release bug:** persisted `@durable` snapshots already lost bits; repair needs migration + digest change + upcasters. |
| 4 | P1 | Internal completions share 16-slot reject-on-full mailbox; rejected invoke completion deadlocks silently. `after`/`invoke` singular per state with sentinel collision (`after(0)` ≡ none) contradicts claimed XState-v5 parity. | Dedicated per-`ScopeSlot` pending completion slot (coalescable, never rejectable); ring overflow only for external `send()`. Support multiple `after`/`invoke` rows or freeze-reject/document subset. |
| 5 | P1 | Durable hydration re-arms scopes with new epochs → new idempotency keys → duplicate charges; timers restart; `machine_digest` omits guards/targets/`after_ms`/flags so different topologies collide. | Persist per-slot epochs + entry deadlines; hydrate without incrementing; hash full `MachineTable`. |
| 6 | P0 | Validator shared node budget makes acceptance order-dependent: failed smart-union/`AliasChoices` branches permanently consume budget; valid last-variant input can be rejected. Pass-0 tape hard-capped at 4096 slots rejects schema-valid 10k-element lists. | Per-attempt budget restored on branch failure + cumulative amplification budget; size tape from schema maxima. |
| 7 | P1 | Validator never resolves runtime-descriptor vs compile-time-specialization execution; `InlineArray[UInt64, W]` sized by schema field count cannot be stack-allocated from runtime descriptor; custom ELF section placement unnamed; `InlineArray` probe-fails on pinned toolchain. | Pick explicitly: interpreter + width-bucketed bitsets, or freeze-time codegen with bounded instantiations; re-derive L1i/stack claims. |
| 8 | P1 | Scheduler admission rejects satisfiable rare triggers; bounded 1,024-step/8-year search cannot prove unsatisfiability (Feb-29 ∩ Monday recurs over decades). Impossible-date check ignores cron DOM/DOW OR semantics (`0 0 30 2 1` satisfiable). | Symbolic satisfiability over Gregorian cycle at admission; never use bounded `next_fire` search as unsatisfiability proof. |
| 9 | P1 | DST fall-back/fold handling has no stored state; `JobSlot` lacks fold/civil watermark so “fire once fold=0, skip fold=1” unimplementable. Forward clock jumps bypass misfire policy. | Store last-fired civil time + fold; route jump-discovered missed windows through misfire evaluator. |
| 10 | P1 | Cross-core leadership/completion signalling neither atomic nor overflow-safe; `LeadershipCell` torn relaxed pair, rings may lose `RunFinished`, `in_flight` decrements at enqueue-commit not execution receipt; `InFlightGuard (defer)` names non-existent Mojo keyword. | Packed atomic leadership word or seqlock + bounded staleness; coalescable per-slot completion bits; decrement on execution receipt; specify admitted guard mechanism. |

Server runtime / HTTP/2 review note: the child completed with no assistant result. No findings were captured; do not treat the absence as approval. A future reviewer should re-run or read that child thread.

## 18. Pending reviewer outputs — append on completion

These are intentionally not filled in yet. Do not treat placeholders as findings.

- **Server runtime / HTTP/2 review:** completed without an assistant result. No findings are available to append; re-run or retrieve from the child thread before claiming coverage.

## 19. Logger / observability / debugging findings

Read-only review of six in-scope documents plus cited sibling contracts; nothing touched.

| # | Sev | Defect | Evidence / fix |
|---|---|---|---|
| 1 | P1 | Dynamic context redaction is key-blind and truncates secrets instead of omitting them. `log.bind`/`contextualize` redact only `Secret[T]`-typed values; a plain `String` under a credential key is written verbatim to `BoundContext`/`LogRecordFrame`/NDJSON/TTY. Denylist exists only in WideEvent `append_kv` and `diagnose`. `max_bound_context_bytes = 256` truncates overlong token to a prefix of the secret. | `sweet-logger/design.md:129`; `requirements.md:167` (R-LOG-16); contrast `sweet-observability/design.md:238`, `requirements.md:169` (R-LOG-18). Fix: apply credential-key blocklist at bind time, emit `VAL_KIND_REDACTED` with zero bytes, never truncate secret-classified values. **Most likely secret leak.** |
| 2 | P1 | Monotonic UTC floor is a feedback loop: one forward-skewed sample corrupts all later timestamps. `utc_ns = max(calibrated_ns, last_emitted_utc_ns)` with single process-wide floor and re-anchor only at `|delta| > 1 s`; no decay/epoch reset/per-ring scope. | `sweet-logger/design.md:157`; `INV-LOG-6` at `:175`. Fix: reset floor on calibration epoch/re-anchor; clamp only within `reorder_grace`; otherwise emit raw calibrated time + `clock_jump` marker. |
| 3 | P2 | Live Flight Recorder snapshot has no post-copy sequence validation (wrap TOCTOU). Reader pre-checks `head_seq_pre != write_seq` but never re-reads `slot_seq == expected_seq` after copy; at ~6.8 ms/revolution a multi-core 64 KiB copy can insert a complete fresher record `N+4096` into position `N`. Torn payload prevented by alignment; mis-ordered evidence is not. | `sweet-debugging/design.md:138`, `:252`; `DBG-I06` at `:417`. Fix: double-read sequence validation, abandon/mark incomplete on mismatch, recompute retention floor per core. Runner-up data race. |
| 4 | P2 | `sample_rate` is copied, never “effective”: head and exit decisions never reconciled. `trusted_upstream_rate` stamped verbatim; whether trusted `flags.sampled=01` suppresses local roll unspecified; honored head sample with absent `Upstream-Sample-Rate` (`0`) falls through to dynamic sampler ignoring head probability. Weighted SLI biased by unknown head factor. | `sweet-observability/design.md:284-286`; `INV-W4` at `:428`; `requirements.md:348` (W3.5), `:234` (T6.1). Fix: define `effective = head_factor × exit_rate`, stamp product, specify absent-header policy. |
| 5 | P2 | Scrape seqlock has no writer-side sequence update, contradicting “no atomics” record path. `CoreMetrics.seq` read/re-read by scrape, but record path is plain adds never touching `seq`; histogram/`_count` can be observed mid-update violating `Σ buckets == _count`. | `sweet-observability/design.md:117,124`; `INV-M2` at `:415`; `P-M2` at `:442`. Fix: bump `seq` once per checkpoint and document bounded inconsistency, or drop seqlock claim for aligned atomicity + scrape consistency check. |
| 6 | P2 | 80% baseline shedding forces cross-core load of `read_pos` on every wide-event completion. Occupancy needs consumer-owned `read_pos` (release-stored by Flusher), causing MESI ping-pong the logger shadow-cursor design exists to eliminate. | `sweet-observability/design.md:241`; `INV-W5` at `:429`; cf. `sweet-logger/design.md:122`. Fix: producer-local `cached_read_pos` refreshed only on failure, or Flusher-published occupancy gauge/watermark. |
| 7 | P2 | Drop counters written by producer and read by Flusher as plain non-atomic words: formal data race (TSAN/Valgrind would flag; TLA+ model claim undermined). | `sweet-logger/design.md:106-108,115,287`; `INV-LOG-3` at `:172`; claim at `:182`. Fix: `Atomic[UInt64]` relaxed, or release-stored snapshot word acquired by Flusher. **Most likely data race.** |
| 8 | P2 | Invariant namespaces collide: observability `INV-M1..M4` (metrics) vs debugging/memory `INV-M1..M8`; `INV-L1..L6` (research-era logger) vs superseding `INV-LOG-1..10` with different content. Citations land on wrong contracts. | `sweet-observability/design.md:415-418,236,500,395`; `requirements.md:9`; `sweet-debugging/design.md:340-347`; `sweet-logger/requirements.md:160-177`. Fix: namespace by owner (`INV-OBS-M*`, `INV-LOG-*`); replace `INV-L1..L6` citations. |
| 9 | P2 | Declared config knobs unwired: `is_anomaly` hardcodes 5xx/Abort/stall/slow ignoring `promote_on_5xx`/`promote_on_abort`; `sli_good` hardcodes `http_status < 500` ignoring `slo_eligible_statuses`/`slo_good_statuses`; `Fail(Defect)` promotable in W3.2 but absent from predicate, so defect mapped to 4xx silently sampled out. | `sweet-observability/design.md:272-281,380-381,310`; `requirements.md:371` (W5.1). Fix: thread flags into predicate, derive sets from config, add `Fail(Defect)` to anomaly class. |
| 10 | P2 | Backpressure contradiction: requirements promise `DROP_NEWEST` or `DROP_OLDEST` by level, design `push_frame` only drops newest (refresh cached read pos, `return False`). `DROP_OLDEST` on SPSC would require producer advancing `read_pos`, violating single-consumer ownership. | `sweet-logger/requirements.md:41` (UC-LOG-01) vs `design.md:197-225`. Fix: amend to drop-newest-only (error reserve is level policy) or specify consumer-assisted discard protocol. |

## 20. Operation IR / philosophy / perf review — BLOCK

Verdict: **BLOCK** on five P1 items. No P0 (no runtime code in scope). 5 × P1, 7 × P2. Read-only; no files modified.

| # | Sev | Defect | Evidence / minimal fix |
|---|---|---|---|
| 1 | P1 | Two incompatible `user_data` layouts for the same 64-bit CQE tag; ABA/LA57 arguments in one doc false under the other. | `execution-model.md:16` `(op:8b \| gen:32b \| slab_idx:24b)` vs `request-lifecycle-perf.md:45` `(op_kind:8b \| generation:16b \| slab_index:40b)`; `operation-ir.md:227` and `request-lifecycle-perf.md:87` use 32-bit non-zero generation. Fix: `operation-ir.md` §6.1 owns one packing `(op:8 \| gen:32 \| slab:24)`, `gen==0` invalid; both docs cite it. |
| 2 | P1 | Stable diagnostic IDs mean different things; catalog violates “stable IDs belong to the rule” and `DBG-I10` uniqueness. | Catalog `SW105`/`SW106`/`SW202`/`SW401`/`SW403` vs `operation-ir.md:262`, `sweet-debugging/design.md:263,285`. Catalog omits `SW203–210`, `SW211–214`, `SW310–329`, `SW404–409`, `SW451–453`. Fix: generate catalog from `DBG-I10` partition, owner per row, CI scan that every `SW\d{3}` token resolves to exactly one row. |
| 3 | P1 | OpenAPI 3.0 required where every other doc says 3.1; 3.0 cannot project `SchemaNode` nullability or RFC 9457 `errors[]`. Secondary: “ONE comptime metadata source” vs one `CanonicalOpIR` frozen by `AppPlan.freeze()`. | `sweet-api-framework/requirements.md:259-260` vs `README.md:16`, `operation-ir.md:22`, `design.md:124`. Fix: Req 16.7 → 3.1 (3.0 only explicit lossy projection); Req 16.8 → “frozen `AppPlan` (OperationSpec + SchemaNode)”. |
| 4 | P1 | Three header budgets: 8 KB max vs IR default 16 KiB / cap 65,535 vs migration 8 KiB head+trailer inside 64 KiB framing. Effective limit depends on document read. | `requirements.md:305` vs `operation-ir.md:143` vs `native-migration.md:15`. Fix: one nested budget in operation-ir (head, trailer, total non-body framing); default head 8 KiB unless raised; `SW209` checks hard `UInt16` bound only. |
| 5 | P1 | `Pull.release` cannot both close a portal and be non-parking. `OUT-6` forbids finalizers suspending on network I/O; PG `PortalClose` is a socket write that can block; returning connection before `ReadyForQuery` lets next borrower consume close response. | `operation-ir.md:96` vs `:155`; `request-lifecycle-perf.md:97`. Fix: non-blocking `Close`+`Sync`; on `EAGAIN` poison + close socket instead of pooling; if queued keep leased until completion; `release` returns bounded retire action, not connection. |
| 6 | P2 | Header hot-index contract differs: ~10 headers/`UInt16` mask vs ~32/`UInt32`. A `UInt16` cannot represent 32; indexing 32 reopens PHF-paradox regression. | `operation-ir.md:142` vs `request-lifecycle-perf.md:65` vs `design.md:127`. Fix: operation-ir owns exact list/width (10/`UInt16`); design defers. |
| 7 | P2 | Zero-echo 422 vs “body echo ≤ 4 KiB”: if literal, credential reflection; if diagnostic entries, wording wrong everywhere. | `operation-ir.md:163` vs `requirements.md:117`, `design.md:143`, `request-lifecycle-perf.md:80`. Fix: 4 KiB caps total rendered `{pointer, code, expected}` entries; forbid raw values; align all sites. |
| 8 | P2 | `SchemaDesc[route_{i+2}]` prefetch cannot be issued: Stage 2 prefetch while routing is Stage 5 same single-pass loop; address doesn’t exist yet. | `request-lifecycle-perf.md:47,68-73`; `execution-model.md:16`. Fix: two-pass batch (frame+route all, then dispatch with lookahead) or drop prefetch and measure. |
| 9 | P2 | `MADV_HUGEPAGE` on executable text not a supported THP path: file-backed executable mapping; THP doesn’t back it; “1 iTLB entry” has no mechanism. | `operation-ir.md:213`; `design.md:131`. Fix: normative `hugetlbfs` or startup copy into 2 MiB-aligned anon mapping + `mprotect(RX)`; `madvise` best-effort probe with fallback metric. |
| 10 | P2 | Capabilities both declared and derived: `capabilities: BitSet` field vs §4.6 auto-derive; no reconciliation for manual `WsDuplex` on `Unary`; AX manifest separately carries feature IDs + availability states. | `operation-ir.md:124,180`; `operation-manifest.md:14`. Fix: derive only; manual declaration = freeze equality assertion with diagnostic; observed availability is runtime status, not snapshot. |
| 11 | P2 | Applicative accumulation has no representation in `Fail(E)` and no status precedence. `Fail` holds exactly one `E`; extraction promises all violations accumulate; no aggregate type, no 401/403/422/429 winner, no `Abort`-while-pending rule; `AbortCause` table incomplete. | `operation-ir.md:87-88,134,139,164`; `request-lifecycle-perf.md:80`; `sweet-validator/requirements.md:285`. Fix: bounded aggregate inside `E` (or `ValidationReport` payload), precedence `Abort > 401/403 > 429 > 422 > 400`, RFC 9457 `errors[]` projection, aggregate-aware `recover()`, `AbortCause`→status table. **Single biggest inconsistency.** |
| 12 | P2 | Three middleware orderings: Req 5.2 `on_request` before routing vs IR route→extractors→auth/derive vs design registration order. No pre-router hook class defined. | `requirements.md:98` vs `operation-ir.md:131` vs `design.md:110`. Fix: one phase list (`pre_router → route → parts → auth/derive → handler → response`); rename pre-router hooks or change Req 5.2. |

Checked clean / notes: all unique link targets in `.kiro/specs/README.md` resolve; no README claim overstates shipped behavior beyond its “Current evidence” paragraph except `README.md:13` omitting `verification/setup.sh tlc` prerequisite (`execution-model.md:107`). 10 µs budget arithmetic is disclosed (`implementation-roadmap.md:74`: former stage targets summed to 35 µs). Mojo 1.2 stdlib landmines are version-specific; each needs exact compiler build + regression fixture before S1 admission.

## 21. FV swarm: memory lifetimes (Ember)

Fidelity note (added on user audit): §§21–32 below are faithful compressions of each agent’s final report preserving severity, file:line evidence, defect, bounds, falsifier/mutant, and gate — connective prose is cut, no finding is dropped. They are not word-for-word verbatim transcripts; the child threads linked in §3/§23 hold the originals. Remaining agents (inventory, invariant extraction, C ports, night executor, silent-failure hunter) will be appended at full specificity on arrival.

Ground truth: Lean pilot (`Arena.lean:17`, `Lifetime.lean:33`) proves over `Nat`: epoch-match ⇒ live, reset invalidates, reuse invalidates, foreign `arenaId` rejected, `borrowers=0` guard, reverse-cleanup cost. It has **no wrap, no concurrency, no park, no kernel lifetime, no pointer semantics** (status index says so; 0/26 refinement). Production `arena.mojo:12` is single-block `BlockCursor`: `Reservation` has no `block_idx`, no storage/cleanup/wipe, trusts pool-distinct `arena_id`s (:29 — undischarged assumption). Mutation-control pattern exists in `check.py:379`.

| # | Property | Design decision |
|---|---|---|
| 1 | No borrow across park/reset: (a) park/reset only if `borrowers==0 ∧ ParkSafe`; (b) post-park `resolve(old_view)=Err(StaleEpoch)` even if range re-reserved. Checked `borrowers:UInt32` increment (fail at `MAX`; wrapping-to-0-while-borrowed is unnamed silent-unlock). View = pure ticket `(arena_id, epoch, block_idx, start, end)`; validity only via `resolve`. Borrower is stateful scoped lease, never copyable. `ParkSafe` is freeze-time assumption `hPS`, never an `axiom`. | TLC 1 arena/1 borrower/1 parker, 2 epochs; mutant deleting `borrowers=0` must counterexample. Lean park-action second. |
| 2 | ABA-safe handles: one canonical kernel packing `user_data=(op:8 \| gen:32 \| slab:24)`, `gen≠0`; kills 16-bit-gen (655 ms ABA) and client 48/16. In-core handles unpacked structs; single encode/decode at kernel boundary. `gen==0xFFFFFFFF ⇒ quarantine forever`. Wrap arithmetic (safety from quarantine, no rate assumption): 2³²−1 @10⁵/s LIFO = 11.9 h; @10⁶/s = 71 min; @10⁷/s = 7.1 min; diluted ≥512 slots ~255 d @100k — margin never the proof. | Lean `Nat` bound `1≤g≤MAX` (reuse gens `Nodup`, no push at MAX) + Z3 injectivity-unsat **and** sat wrap witness. Mutations: 32→16-bit gen; release without MAX quarantine. Cheapest: ~40-line Z3. |
| 3 | RCU/seqlock: accept iff `seq_pre==seq_post ∧ even ∧ slot_seq==expected`; every mutating path bumps `seq` (fixes §19.5). `UInt64` lap bound (≤2⁶³ bumps/copy) as recorded arithmetic assumption; finite model uses `seq mod 4`. | TLC 1W/1R/2 slots, seq 0..3. Mutations: drop post-copy re-read (fresher-record §19.3); one path without bump (torn `Σbuckets≠_count`). Cheapest of all 8; kills two P2s. |
| 4 | Stream-view invalidation: read iff `rx_gen ∧ slab_epoch ∧ consumer_gen ∧ state==Reading`; terminal disposition exactly-once by one finalizer. `BodyLease` pure token `(rx_slot, rx_gen, slab_epoch:UInt64, consumer_gen, stream_id)` — current 32 B layout has none of gen/epoch/consumer_gen (that absence *is* §12.9). Span never escapes call (runtime resolve check; escape-freedom stays documented assumption, Req 5.4). | TLC 1 slot/2 gens first; Lean `View` extension mechanical second. Mutations: drop `slab_epoch`; drop `consumer_gen`. |
| 5 | Retiring quarantine / two-phase `SEND_ZC`: `Free ⇒ inflight==0 ∧ pending==0 ∧ borrowers==0 ∧ gen<MAX`; only final `CQE_F_NOTIF`→0 releases (INV-M4). `Retiring` explicit state off free list. Missing NOTIF leaks budget (availability), never safety. | TLC 1 slab/2 ops, extend Jobs.tla alphabet by 2. Mutation: `CancelAck` releases early. |
| 6 | Reset ordering: latch `Resetting` → `epoch++` → reverse cleanups (handlers total/non-suspending assumption; any alloc from handler = Err) → wipe `[0..secret_dirty_end)` → surplus→pool → rewind. No pre-reset view `Live` during cleanup; wipe cost added; `secret_dirty_end=0 ⇒` no wipe step (theorem). | Lean `Owned` gains `phase`, sequential step relation. Mutations: epoch++ after cleanups; rewind before wipe. Cheapest gate: extend 11-goal pilot + `Audit.lean`. |
| 7 | Cross-arena spoofing: ticket from destroyed A (slot reused by C, both epoch 1) rejected by `arena_id=(core:16<<48)\|seq:48`; seq never reused across live/retired arenas/core; exhaustion (≈8.9 y @10⁶/s) quarantines minting, never wraps into core bits. Pool seq issuance in `arena.mojo:29` is comment-only — named assumption, no proof allocated to nonexistent symbol. | Lean 3-line witness + Z3 packing injectivity. Mutation: reissue A’s seq to C. |
| 8 | Checked layout arithmetic: accepted ⇒ 128-bit ref valid ∧ `start≥used` ∧ `end≤USABLE−pad` (−8 B canary debug); multi-block `block_idx<blocks_len ∧ owned` joins `Live`. Parameterize `allocation.smt2` over align {1..64}, `USABLE=65472`, pad 64, canary 8. | Z3 unsat + sat padded-success + sat overflow witnesses (3-block pattern). Mutations: naive `end≤cap`; forget pad (`end=65520≤65536` SIMD overread). |

Cross-cutting: Lean claims need empty `#print axioms` + concrete non-vacuity witnesses; TLC never suppresses deadlock, records bounds; Z3 needs sat+unsat pair; assumptions ledger names ParkSafe, handler totality, seqlock lap bound, exhaustion→quarantine, core confinement, NOTIF fairness (liveness only). Sequencing: §3 TLC + §8 Z3 first; §2 Z3 + §6/§7 Lean next; §4/§5 TLC after Jobs extension; §1 last (depends on freeze checker).

Madman idea: **delete the `borrowers` counter** — `borrow()` moves the arena `BlockHandle` token (linear, non-copyable) into a scoped lease; `reset()` requires presenting it, so reset-while-borrowed is uncallable, not refused. Cheapest experiment: ~30-line negative-compilation fixture on pinned Mojo 1.2.0 `2016d0cd` — compiler rejects ⇒ compile-time theorem candidate, Req 8.6–8.8 rewritten; accepts ⇒ madman dies, counter stands, S1 boundary measured.

Chosen-ones insight from reviewer: Sweet re-derives one theorem under four names (epoch, generation, seq, consumer_gen) and proves it zero times in the biting form (wrap + concurrency + park). Pilots prove the `Nat`/sequential/single-thread shadow; real UAFs live in reference-frame (park), width (wrap), and interleaving gaps. Formalize the gaps, not the shadow.

## 22. FV swarm: authz semantics (Ember, retry)

All gates labelled Specified / Model-checked (bound) / Theorem-proved / Implementation-validated; none claims refinement.

| # | Property | Method / domain / falsifier |
|---|---|---|
| 1 | Three-valued algebra: `Allow ⇔ allow=T ∧ ∀deny=F`; `deny∈{T,Indet,Error} ⇒ ¬Allow`; Kleene U/I/Diff tables exact (Diff `T ⇔ base=T∧sub=F`). | **Lean** induction on `RewriteRule`; exhaustive depth≤2 trees + 3^k deny tableau. Mutant: Cedar skip-on-error deny must fail. |
| 2 | Stratification: freeze rejects ⇔ negative (`Difference`) cycle exists; positive cycles pass. | **Lean** abstract strata theorem (reachability), **Z3** cross-check (pos `s_head≥s_tail`, neg `>`), n≤5; exhaustive signed graphs n=3 (3⁹=19,683, incl. self-loops). Minimal shapes `A−→A`, `A+→B−→A`. |
| 3 | LFP/SCC: SCC result = least fixed point, entry-order independent; memo only post-convergence; budget cut pre-convergence ⇒ `Indeterminate`. | **Lean** iterate-from-⊥ ≤n+1 steps for monotone F on `Fin n→Bool`; **TLC** entry nondeterminism. Domain: A↔B, 2 objects, 16 worlds × both orders; 3-cycle 8 worlds. Mutant: memoize in-progress DFS (must reproduce §7.2 counterexample). |
| 4 | Filter soundness/polarity: `check(r)=Allow ⇒ filter(r)=True` same snapshot/context; `Exact` adds converse. Widening: positive allow→`True`; dropped deny→superset; under-`Not` unrepresentable widens nearest positive encloser or degrades to `Conditional(Const true, Superset)`/`Unsupported`, never `AlwaysAllow` unless unconditional. | **Lean** polarity lemmas by induction; **Z3** bounded SAT (`check=Allow ∧ filter≠True`). Depth≤3 × {U,I,Diff,Pred,Deny} × rows {0,1,NULL,Missing}; TupleMember in User/Userset/Public kinds (the §6#3 shape). Mutants: drop userset/public; widen under Not to `AlwaysAllow`. |
| 5 | Superset post-check/pagination/counts: nothing released without same-snapshot `check`; window exhaustion ⇒ typed retryable error, never short page as end-of-results; counts never over superset. | **TLC only** (temporal; Lean cannot honestly carry it): 3 rows, page 1, 2 versions. Mutants: release-on-filter, SQL `COUNT(*)` over superset, post-check after pagination. Gate: model-checked at bound + interleavings replayed (not implementation-proved). |
| 6 | Filter→SQL NULL parity: interpreter Allow-set ≡ SQL WHERE admission for v1 ops; field states {value, NULL, **Missing**, wrong-type} distinguished (Missing≠NULL trap — SQL has no Missing). | **Z3** 3VL encoding (Lean untouched — dialect fact). Generated corpus: ops × {bare, NOT, AND/OR siblings} × {−1,0,1,NULL,Missing} × InSet variants, run vs **real PostgreSQL** (not SQLite), first mismatch minimized. Mutants: `<>` under NOT, `NOT IN` over nullable list. No `Exact` label until corpus passes. |
| 7 | Deny-guard lowering: lowered filter admits iff `allow=T ∧ ∀guards=F`; dropped guard sound only as `Superset`+post-check; `Indeterminate` from 3 sources (missing field, type error, budget/adapter) blocks identically. | **Lean** parametric widening lemma (`D=F ⇒ ¬lower(D)=T`). Domain 3³ × representability {Direct,Dropped,Unsupported} × 3 sources. Mutant: skip errored guard must admit a row. |
| 8 | Snapshot/new-enemy: row visible at commit c₂ checked only against snapshot ≥ commit-visible token(c₂); Bob@v10-removed/D@v11 ⇒ never D@v11 vs tuples@v9 Allow; unmet `AtLeast` ⇒ `Indeterminate`; cross-store collection ⇒ `Unsupported`. Domain separates **allocated seq ≠ commit-visible** (the ballgame, P0-3). | **TLC** primary; Lean only scalar floor `max(row,caller)`. Mutants: token=allocated seq, per-segment snapshot, MAX watermark — Bob trace reachable under each, unreachable under rule. PG visibility = stated assumption. Cross-store single-row = acknowledged open obligation. |

Madman idea: **proof-carrying filter plans** — at freeze, emit a Z3 UNSAT certificate (or Lean term) of `check=Allow ∧ filter≠True` per concrete schema, leaves + NULL/Missing tags as only free variables. Cheapest experiment: encode design’s own example (`read: owner | viewer | parent->read`, deny `archived & !admin`) + one `Not`-wrapped unrepresentable subtree in Z3 over symbolic 3VL leaves; if template proves UNSAT in seconds and mutant goes SAT, certificate-per-plan gate is viable before any Mojo exists.

## 23. Night-sprint log (orchestrator live run)

- Live check executed by orchestrator: `python3 .kiro/specs/formal/check.py ring` → **pass**, exit 0. Results: 9,841 bounded states, capacity 2, depth 8, 137 publication states, 9,841 sequential histories (`LogQueue(drop_on_full=True)`, sequential only). Controls detected: full/empty alias, early publication, missing release fairness (deadlock_control: detected). `refinement_proved: false` — model-checked at bound only, no refinement claimed. Tools: Java 25.0.5.1, Mojo 1.2.0 (2016d0cd), tla2tools 1.7.4.
- Four night alternates launched (2 Ember, 2 Hy4 Flash): 1-night sprint design, model-as-truth alternate universe, live-check executor, silent-failure pre-mortem. Their outputs append as §24+ on completion.
- FV swarm status at this log entry: memory lifetimes (§21) and authz semantics retry (§22) captured; remaining original agents plus night alternates still running.

## 24. FV swarm: TLA core invariants (Ember)

All proposals are bounded model-check claims, never refinement (0 components with checked refinement).

| # | Property | Model / bounds / mutation |
|---|---|---|
| 1 | One snapshot per request: all reads share `snapshotToken(r)` or fail closed `Unsupported` before any decision. | New `Snapshot.tla`: 2 stores × epochs {0,1,2}, 1 req, ≤1 intervening commit. Mutation `ReacquirePerRead` must violate `SingleToken`; twin passes with 2-read witness. Safety only, no fairness. |
| 2 | Commit-visible tokens: `Observed(reader,t) ⇒ commitIndex(t)≤readerToken ∧ committed`; alloc order ≠ commit order never conflated. | `CommitVisible.tla`: 3 txns, all commit permutations. Mutation `VisibilityByAlloc` must fail. Cheapest falsifier of the whole watermark design — run before implementation discussion. |
| 3 | Publication ordering granular + kernel commit point: `Published(snapshot) ⇒ ∀entered: armed ∨ compensated`; consumer never sees unpublished/uninitialized slot; head eventually retires. | Micro-stepped `Publication2.tla` (current bundles write/publish/observe atomically): cap 2, mo∈{SC,Relaxed}. Mutations `EarlyPublish`, `CommitBeforeArm`; Relaxed+unfenced must fail, SC/fenced pass. Liveness WF(Observe)∧WF(Release) only. |
| 4 | PendingSlot parks: `Park ⇒ view=ParkSafeCopy`; `Resume ⇒ epoch match ∨ Reacquired`; `Deliver ⇒ epoch=current`; exactly-once terminal (`consume_or_report`). | New `Park.tla`: 1 slot/arena, epochs {41,42}. Mutations `BorrowAcrossPark`, `IgnoreEpochOnResume`, `SilentDrop`. Existing `Request.tla` has no park events — gate does not exist yet. |
| 5 | `Pull.release`: non-parking one-step return; `Pooled ⇒ readyForQuery ∧ ¬unread`; `EAGAIN` ⇒ `Poisoned`, never pooled; next borrower never reads close response. | New `PullRelease.tla`: 1 conn, 2 borrowers. Mutations `PoolBeforeReady`, `ReuseOnEagain`. Fixed config: release returns bounded retire action, conn stays leased until SyncDone. |
| 6 | Handle width: injective decode, `gen≠0`, delivery only on gen+idx match; wrap only via explicit `RetireAll`. | Toy widths first (`wGen=2`, 2 slots): pass necessary, never sufficient for 32/64-bit (Z3/Lean). Mutations `GenZeroValid`, `OverlapPack`, `WrapWithoutInvalidate`. Rule: no width claim in docs until one packing passes toy + 64-bit instance Z3-checked. |
| 7 | Drain/retry fencing: `RetryAfterUnknown ⇒ sameKey ∨ provenRolledBack`; `Ack ⇒ currentLease`; `ReleaseProvider ⇒ active=0`; internal completions never reject-on-full (coalesce per-slot). | Merge Jobs+Lifecycle assumptions into `DrainRetry.tla` with `Recover` delayable environmental event. Mutations `ReuseUnknown`, `DestroyBusy`, `RejectCompletion`, `HydrateIncrementsEpoch`. Per-action fairness, never `WF(Advance)`. Deadlock checking ON. |
| 8 | Seqlock/torn pairs: accepted pair equals some written pair; `pre==post ∧ slotSeq==expected` after copy else abandon/retry. | New `Seqlock.tla`: two micro-step writes, seq mod 4. Mutations `NoPostValidation`, `SeqNeverBumped`, `UnpackedLeadership`. Passing = packed atomic OR bump+validate — model adjudicates. |

Flags on existing models (vacuous/mismatched — expanded verbatim-detail):

1. **`Publication.tla` — vacuous for its named bug class.** Write/Publish/Observe/Release are atomic actions under sequential consistency (`Publication.tla:19–40`); "producer writes before publishing" is true *by construction of the action definitions*, so the relaxed-reordering counterexample class (item 3) is unreachable. Only the action-level `EarlyPublish` mutation can fail. Mismatched: `LogQueue` in `queue.mojo` is plain non-atomic fields, single-threaded by its own docstring ("Cross-thread publication needs a separate adapter" — which does not exist).
2. **`Ring.tla` — sequential spec only.** Correctly, honestly scoped in `design.md:87`, but: the `drop_on_full=false` evict-oldest branch of `enqueue` is unmodeled (model assumes drop-only), and `LogWorker.__init__` **copies** the queue (`worker.mojo:18`, `queue.copy()`) — the shared-storage publication path has no model and no code. Do not cite Ring as concurrency evidence.
3. **`Request.tla` — property assumed via constants; no production symbol.** `jobOwner` is a constant input, `BorrowJob` mutation fails `Owned` by fiat; generation is an unbounded natural `41→42` — wrap/width unreachable; **there is no park/PendingSlot event at all**, so it says nothing about item 4. `server/http.mojo` contains no generation, waiter, or free logic — the model describes the replay fixture, not production (`verification-status.md:21` agrees).
4. **`Jobs.tla` — models a stub.** `tasks/queue.mojo` is one comment line. Worse, `Recover` is a model action and progress is `WF_vars(Advance)`: if recovery itself depends on the mailbox/lease machinery (item 7d), the assumed-fair `Advance` hides exactly the deadlock class §17-4 describes. The `ReuseUnknown`/`AcceptOld` mutations are genuinely good; the liveness claim is circular.
5. **`Lifecycle.tla` — assumptions do the work.** Two providers acquired in order, one caller, inherited deadline, `WF(Advance)` — all stated in `assumptions.json`, all unbound to a Mojo symbol (`HttpServer.stop` just calls `tcp_server.stop()`). Its four mutations are well-aimed; its `Progress` is assumed, not earned.
6. **`Timer.tla` — mutation is trivially fatal.** `SkipDispatch` disables `Fire` outright, so `Eventually` fails by construction; `Safe`'s `due+2` bound encodes the answer. Target source `timing_wheel.mojo` is a stub (status row 12 admits "confirm ownership…before binding a symbol").
7. **`Readiness.tla` / `Pipeline.tla` — sound but narrow abstractions.** Readiness genuinely replays against `progress.mojo`'s `current`/`WriteProgress.advance` (keep it); but epoch is fixed at 42 and `epoll.mojo`'s `interest(MODIFY)` failure paths and `retire()` are outside the model. Pipeline's "head is one token" and `WF(Advance)` mean EAGAIN-forever is assumed away — fine if recorded, dangerous if cited as drain evidence.
8. **`Deadlock.tla`** — a 5-line canary proving the harness *can* fail. Valuable as a tripwire; evidence for nothing else. `Headers.tla`/`HttpFraming.tla` similarly abstract whole headers/bodies into tokens — acceptable for framing-conflict claims, not parser-conformance claims.

Cross-cutting defect: four models use `WF_vars(Advance)` (whole-action-set fairness). That proves "something eventually happens," which is precisely the obligation under dispute for drain/retry/completion paths. New models above require per-action fairness with the fairness *mechanism itself* (who retries, who drains) modeled as environment events that can be delayed.

Madman: **counterexample-as-compiler** — every TLC counterexample mechanically compiles to a Mojo replay fixture against the named production symbol; gate requires mutant trace mismatches production, fixed trace matches. A model whose counterexample cannot replay against production is decorative and gets deleted. Cheapest experiment: `python3 .kiro/specs/formal/check.py ring` (already wired; orchestrator ran it green in §23).

## 25. FV swarm: protocol machines (Ember)

Ground truth: specified+model-checked (bounded, not refined): `HttpBoundary` 147st, `HttpFraming` 48st, `Headers` 7st, `Pipeline` 417st. Excluded: client responses, chunk coding, whole-head fragmentation. WS/SSE models planned/stub; sources are stubs; no H2/H3 model/source. House pattern: safety unconditional (fairness removed), liveness WF/SF per-stream/per-subscriber, mutant must fail for right reason, witness required.

| # | Target | Key property / gate |
|---|---|---|
| 1 | H1→WS upgrade desync (§11#8) | `WsOpen ⇒ cl=0 ∧ te=⊥ ∧ cursor=headEnd`; `cl=2` bytes same-read must not reach codec. Extend HttpFraming→`Upgrade.tla`, `need∈{0,2}`, mutant `StopAtHead`. Gate: `check.py http` + new module. |
| 2 | H2 sans-I/O core (RFC 9113) | No send beyond window; `window+inc≤2³¹−1` else `FLOW_CONTROL_ERROR` (arithmetic → Lean, TLC scaling lies); stream-state legality. Streams {1,3}, window 0..3. New `check.py h2`, mutants `WindowWrap`, `DataAfterEndStream`. |
| 3 | QUIC coalesced datagrams (RFC 9000 §12) | Each logical packet exactly once under own epoch; cursor advances by packet `Length`; anti-amp 3× per packet. ≤3 pkts/datagram. New `QuicCoalesce.tla`, mutant `DropTail`. |
| 4 | QUIC key update + AEAD limits (RFC 9001 §§5.3/5.5) | Phase toggles once; retired epoch never decrypts post-zeroize; `pktsUnderKey≤Limit` with forced rotate; nonce `(phase,pktNum)` injective. TLC updates≤2/pkts 0..3 × Lean unbounded counting. Mutant `IgnorePhase`. |
| 5 | H3 GOAWAY (RFC 9114 §5.2; do NOT copy H2 monotone-decreasing semantics) | `AcceptNewStream(id) ⇒ id<goAwayId ∨ processing`; `Retry ⇒ idempotent ∧ ¬delivered`. Streams {1,3,5}, GOAWAYs ≤2. New `check.py h3-goaway`, mutant `AcceptAfterGoAway`. |
| 6 | QUIC migration resets (RFC 9000 §§8.1/9.3/18.2/19.16) | Non-port-only migration resets cwnd/srtt/pmtu/ampCredit per-path; `sent(p)≤3×recv(p)` per path; `disable_active_migration` ⇒ error. Paths {0,1}. Mutants `CarryCwnd`, `GlobalAntiAmp`. |
| 7 | WS-over-H2/H3 byte accounting (§11#4/#3) | Conservation: `creditIssued = payload+header+mask+control+inFlight`; credit only on `WsConsumeComplete`; async ⇒ header slot-pinned. Both directions modeled (deadlock needs both, §11). Mutant `PayloadOnlyCredit`; deadlock checking stays ON. |
| 8 | SSE replay ring + NUL + multi-deadline (§11#5/#9/#10) | `Overwrite ⇒ refcount=0 ∧ no cursor∈slot`; `emit(id) ⇒ ¬NUL ∨ omitted` with replay key ≡ emitted id (pick omit-or-canonicalize once; reconcile 256B/128B); timer kinds never cancel each other. Mutant `OverwriteLive`. |

Madman: fuzz the abstraction boundary — random partitions predicted by `HttpBoundary`, replayed vs native `parser.mojo` (25-obs rig); every mismatch is an abstraction-refinement counterexample minimized into a TLC alphabet extension. Cheapest (~1h): copy `HttpFraming.tla`→`Upgrade.tla`, `need∈{0,2}`, `cl=0∧¬te` guard, `StopAtHead` mutant, register beside existing controls. Insider rule: make the mutant a CONSTANT and assert both polarities in one run — a model whose broken twin also passes manufactures confidence.

## 26. FV swarm: liveness & fairness (Ember)

| # | Point |
|---|---|
| 1 | Inventory: most “invariants” are safety; depended-upon claims are liveness stated loosely: drain completion (`◇Stopped` by deadline, not merely “never waits indefinitely”), timer dispatch, PendingSlot resume/misfire dispatch, leadership resumption, statechart completion delivery/microstep termination. Write each as `◇F` under named assumptions or TLC checks only the safety shadow. |
| 2 | Two-clock model mandatory: `mono` drives all waits; `civil=mono+offset` changed only by `Jump(Δ,epoch)`; occurrence identity = UTC instant `(namespace,job_id,scheduled_utc_ms)` + per-job `(last_scheduled, last_fired_utc, fold_done)`. Today `JobSlot` has no fold field → “skip fold=1” unrepresentable; recompute-from-now either refires or spins. Forward jumps route through misfire evaluator. |
| 3 | Misfire as trichotomy: `◇(Fired ∨ Skipped ∨ Coalesced)` per policy; completion channel coalescable, never reject-on-full mailbox (§17.4). Lost `RunFinished` ⇒ `in_flight` leak ⇒ deferred run never fires — pure liveness failure with safety-looking symptom. |
| 4 | Per-action fairness, strong where intermittently enabled, never `WF(Advance)`: `WF(Tick)`, `WF(AdvanceWheel)` (code obligation: bounded I/O batch then yield — currently unnumbered!), `SF(FireDue)`, `SF(ConsumeHead)`, `SF(RunFinishedDelivery)`, `SF(LeaderRenewCheck)`, `SF(ForceClose)` enabled purely by `mono≥drain_deadline` (never conditioned on peer EOF). |
| 5 | Bounded witnesses: tiny alphabets (2 due timers cap=1 + spam re-arm; busy-drip + idle under deadline=3; leader crash/partition with `renew_ttl_ms=5000`; fold transition with next-day still armed), TLC `PrintT` terminal-with-history witnesses, antecedent reachability per implication. Extend Timer (98 states), don't loosen. |
| 6 | Vacuity traps: `WF_vars(Advance)` disjunction; disjunctive properties satisfied by cancel branch; fairness presupposing conclusion (Jobs “eventual recovery” is environment assumption); terminal-stutter masking deadlock (keep deadlock checking ON); single-node `is_leader` vacuity (min N≥2 + partition); unconditional `◇□leader` false — conditional only, and torn relaxed leadership pair (§17.10) must be packed/seqlocked first. |
| 7 | `history_mask` is safety, but gate needs progress witness: exit→re-enter via history ⇒ `active_mask` equals pre-exit; persisted snapshots already lost bits → model must include upcaster. |
| 8 | Gate: property ID + exact `◇F`, per-action fairness list, clock/jump assumptions (finite jumps/eventual quiescence), bounds+state count, witness, one rejected mutation per fairness action. Safety without fairness, liveness with — separately reported. |

Madman: fairness as reactor debt — every turn emits tokens (`advance_called`, `head_consumed`, `renew_checked`); TLC checks `□(tokens_owed≤K)`, turning “be fair” into a bounded falsifiable invariant. Cheapest experiment: copy `Timer.tla` to /tmp, cap=1, two due timers with spam re-arm, expect starvation counterexample under disjunctive fairness in seconds; switch one action to `SF`, watch it pass. Deepest cut: deadline *existence* is safety; deadline *enforcement* rests on the reactor turn bound — max I/O batch per turn is named nowhere, yet every drain/retry/keepalive liveness claim rests on it.

## 27. FV swarm: bug-class taxonomy (Ember)

Ranked by blast radius (silent wrong-authz/exposure > memory unsafety/duplicate durable effects > availability). Each class: invariant → make unrepresentable at freeze → metric/assertion → smallest falsifier.

| # | Class | Prevention core |
|---|---|---|
| 1 | Split snapshots / lying version-clocks (§4.2, §5 P0-3) | `AuthzSnapshot` opaque value minted only by opener (no integer constructor); cross-store collections type-absent in IR (`Unsupported`/`SW512`); `Authorized[T].load(snapshot)` sole seam; txn segment-scoped, never across park. Metrics: epoch/birth mismatch counter, reacquire-after-park. Falsifier: 2 snapshots, 1 commit between check and release. |
| 2 | Effect-ordering / commit-point (§17-2, §20-5, §4.5, §12-9) | Phase-indexed `Stage→CommitToken→Publish` (publish takes token; staged value unpublished by construction); fallible effects vs total finalizers are different types; `release` returns `RetireAction`, never pooled resource; `EAGAIN` ⇒ only `Poison` constructor. Metric `committed_not_armed ≡ 0`. Falsifier: entry-spawn fails after commit. |
| 3 | ABA/UAF across park/reset/reuse (§8, §11, §12) | One `GenerationalHandle` in sweet-memory, one packing generated header; ParkSafe types structurally cannot hold borrows; async descriptors slot-pinned (freeze rejects stack-backed async); ring overwrite only at `refcount==0`. Post-copy revalidation; stale-reject metrics. Falsifier: reset-during-park + reuse + read old view; Z3 16-bit wrap witness. |
| 4 | Quota identity ambiguity (§9-3/4/5/8, §12-3) | `FailToLocal` for strict gates needs quota-division certificate (`q_i=Limit/N`) else only `FailClosed` constructible; branded canonical rate-limit key tuple; pre-auth bounded account-throttle stage; SingleFlight key = frozen canonical bytes, deadline `min(waiters)` by type. Metrics: `Σlocal/global>1` alert, `deadline_extension_ns≡0`. Falsifier: 2×`SO_REUSEPORT` workers → 200/min vs limit 100. |
| 5 | Unbounded/dishonest budgets (§17-6/8, §12-4, §9-10) | Every bounded loop/CTE/recursion threads `Budgeted` token (data-budget+deadline+fail-closed); security limits `NonZero` typed (`0=unlimited` unconstructible); per-attempt budget restored on backtrack + cumulative amplification budget; nested retry products computed at freeze; tape sized from schema maxima. Falsifiers: branch-1 burns budget, valid branch-2 rejected; `0 0 30 2 1` satisfiable under DOM/DOW-OR. |
| 6 | Memoization/replay under stale assumptions (§4.4, §4.6, §9-5, §17-5) | SCCs condensed at freeze, converge before publish; in-progress values typed `Assumed`, unstoreable in `MemoClosed[scc,epoch]`; cache key requires PDP policy version by type; idempotency records carry issuer+authz version, replay constructors only `VersionMatch`/`Reauthorize`. Falsifier: `a:b\|owner, b:a` false-memo (§4.4). |
| 7 | ID-namespace collisions (§7, §19-8, §20-2, §17-5) | Catalog/packing/budgets/registry **generated** from one registry (hand duplicates have no source file); branded per-owner ID types; full-table digest only; CI scan every `SW\d{3}` resolves to exactly one row; `DBG-I10` build-fails collisions. Falsifier: `SW401` two-row grep; guard-only-differing tables colliding digest. |
| 8 | Clock poisoning (§19-2, §9-8, §17-9, §12-5) | Three clock types (`MonotonicNs` host-local, `CalibratedUtc(epoch)`, `CivilTime(fold,watermark)`); floor scoped `(epoch,ring)`, resets on recalibration — global floor unconstructible; cross-host only `Delta<Duration>`; breaker `open_until_ns` single-authority absolute; `JobSlot` freeze-requires fold fields. Falsifiers: +10y sample poisons all later timestamps; fold fire/skip count. |

Madman: **capsule-or-perish** — every cross-boundary value (snapshot, memo, lease, handle, quota, clock floor, idempotency claim) is epoch-sealed; park/reset/recalibration/fallback/ambiguity burns the epoch and old capsules fail closed by construction. Cheapest experiment: ~60-line TLC (1 slot, 1 capsule, `{park,reset,reuse,read}`, 2 gens, `read-after-burn ⇒ rejected`); mutant without burn must produce §12-9 stale-read trace. Surviving mutant kills idea before Mojo; dying mutant ported to native replay decides six classes in one afternoon.

## 28. FV swarm: differential harness / Bun-style oracle (Ember Verifier)

Grounding: `verification/differential/pydantic/` is the one working template (pinned oracle, `--record` drift check); `native.py` compares ELF/link-maps not behaviour; `timer.py` is a 36-line toy; `replay/*.mojo` (147 lines) driven by TLC projections, sequential only; `simulation/` is good seed material (seeded `Random`, `shrink()`, 880 legal orders, SHA-256 traces) but a Python model, one scenario, two workers; `mutations/` is **empty**, controls live ad-hoc in `check.py`. §12 lifetime-across-park/hedge/retry is exactly the class this must kill, where no C oracle exists.

| # | Component | Catches / cost / gate |
|---|---|---|
| 1 | Sans-I/O trace driver, one driver two engines: feed chunks/events, record canonical trace `(callback-kind, consumed, ret/err, state-after)`; Engine A vendor C standalone (llhttp driver, yyjson harness, c-ares + scripted fake DNS, never live), Engine B Mojo port same seam; normalize pointers→indices, time→virtual ticks, maps→sorted. | Catches ABI/callback-order/partial-consume/error-code reality TLC alphabet defines away. ~1–2 d/lib (c-ares +1, uv/uring +2–3). Gate: trace-identical over pinned corpus; first divergence only failure mode; corpus hash stamped, never unbounded “identical”. |
| 2 | Content-addressed golden corpus `corpora/<lib>-<version>/` + `manifest.json` (SHA-256/case, upstream tag, compiler+flags, seed, licence); immutable once pinned, new version = new dir + diff report. Generalizes pydantic pattern. | Catches silent oracle drift + bug-for-bug upstream changes. ~½ d tooling. Gate: manifest hash mismatch ⇒ exit 2 inconclusive, never pass. |
| 3 | Seeded fuzz with novelty retention: structure-aware generators (HTTP/JSON/DNS/ops-seq) via `Random(seed)`; promote case on new `(trace-prefix, err-kind, consumed-len)` tuple. Tiers `--quick/--pr/--extended` (10k seeds). | Long tail TLC symbols never had (malformed, 0/255/256/64KiB±1, dup keys, NULs). 2–4 d/generator, fits 600 s PR envelope. Gate: deterministic replay reproduces; new failing novelty = red; novelty rate never a pass criterion. |
| 4 | Minimization + first-mismatch reporter: generalize `shrink()` to byte delta-debug, chunk-boundary simplification, event deletion; emit minimized input, divergence index, dual hexdump/diff, offset, err codes; auto-file to `verification/regressions/`. | Reproducible artifact vs abstract counterexample; unshrinkable ⇒ length-dependent (buffer boundary) signal. 2–3 d. Gate: any first-mismatch red; unminimized = incomplete evidence but still blocks promotion. |
| 5 | Deterministic interleaving scheduler on real Mojo (§12 killer): fake clock + jump injection, scripted reactor delivering seed-ordered legal completions, controllable park/resume at every `PendingSlot`, single-thread replay; exhaustive schedules ≤bound (`--quick`), sampled for `--pr`; SHA-256 event trace. | Compiled-artifact lifetime: `BodyLease` surviving reset (§12.9), hedge double-count (§12.5), SingleFlight extension (§12.3), epoll-vs-uring order, real atomics — invisible to TLC/Lean. 1–2 wk, needs reactor seams. Gate: zero `INV-*` violations over schedule with printed denominator (e.g. 880/880); sampled pass without denominator inconclusive. |
| 6 | Metamorphic relations (oracle-free): chunking invariance (every byte split identical trace — antidote to whole-head-token projection); round-trip parse→serialize→parse; idempotence; monotonicity (Mojo wheel vs heap); scheduler spec-text relations (Feb-29∩Monday); NULL-corpus 3VL identity across evaluators (`Exact` forbidden without it). | Undefined/optional/buggy-reference behaviours; tests production directly. 1–2 d/set, chunking is an afternoon. Gate: violation = red + minimized counterexample; chunking over full corpus. |
| 7 | Mutation-sensitivity registry (populate empty `mutations/`): each component ↦ deliberate mutants that MUST be caught through the *differential* harness (swap err codes, off-by-one consumed, stale-gen accept, ignore-epoch, early-release). | A harness that cannot fail manufactures green; today nothing proves differential harness can fail (circular-testing guard §5 P2-9). 2–3 d. Gate: surviving mutant ⇒ harness invalid, results inconclusive (exit 2), verdict suspended. |
| 8 | Evidence ledger + promotion rule: rows in `registry/targets.json` with corpus hash, seeds, counts, first-mismatch-or-none, versions, mutant-kill status; level 4 only, never silently 5 (today 0 proved). Differential beats proof when trusted reference exists, input byte-shaped/open-ended, behaviour de-facto, formalizing costlier; proof beats differential for universal-unbounded, intended deviations (authz Indeterminate), all-schedules claims. Compose both ways. | Category errors (wrong evidence kind) — §10 findings 5/6/10. 2–3 d + bureaucracy. Gate: release needs differential row OR proof row OR explicit unverified gap — never bare pass. |

Madman: **lockstep adversarial feeding** — oracle+candidate concurrently, byte-by-byte; adversary picks next chunk to maximize disagreement (header-internal split, UTF-8 straddle, NUL at consumed seam, completion delayed past park); feed candidate outputs back as oracle inputs (reverse differential). Cheapest (~1 afternoon): llhttp vs `parser.mojo`, whole vs 1-byte vs every-2-split over ~50 `project_http` headers; success = whether sweep finds divergence the 147-state tokenized TLC structurally cannot express, minimized <20 B. Even null result buys driver+normalizer+pinning.

## 29. FV swarm: P-stack toolchain/CI (Ember)

Baseline already strong: `setup.sh` (duplicated byte-identical in both trees) SHA-256-verifies tools into cache; registry (26 rows, `implementation_proved:false` forced), `bounds.json` hash registry (ARCH-008), `gate.py` schema-2 reports (fingerprint over src+verification+`pixi.lock`, closed status vocab, timeout⇒inconclusive exit 2), `evidence.py` artifact binding, `summarize.py` re-derivation. Holes: Java version recorded not enforced; evidence binding is substring markers in logs not parsed fields; fingerprint excludes `lake-manifest.json`; TLC state counts hard-coded (`==147`, `==417`) not read from `bounds.json`; CI never gates on `summarize.py` (reports trusted); duplicated trees with no sync check. Budgets tiered already (quick 10 s/changed 60 s/pr 600 s/extended+release 7200 s; per-TLC 60 s) — new tools slot in, don't invent tiers.

Evidence v3 record for every tool: `{id, artifact, artifact_sha256, argv[], tool{name,version,binary_sha256}, bounds{states,depth,scope,seed,timeout}, assumptions_sha256, source_sha256+symbol, control_expected{exit, parsed_field==value}}`; producers emit structured JSON; `evidence.py` compares parsed equality. Cache key = `sha256(setup.sh ‖ pixi.lock ‖ lean-toolchain ‖ lake-manifest.json ‖ tool shas)`; exact-key restore only, post-restore re-hash in `doctor`.

| # | Tool | Claim / gate |
|---|---|---|
| 1 | JDK pin + cache/evidence hardening (fix first) | Temurin JDK 21.x exact build via existing `fetch()`; canonical `verification/` tree, formal tree = shims or doctor diff-check; CI runs `summarize.py` check-only as final step; cache-invalidation proofs (touch `.cfg` ⇒ TLC miss; touch Lean import ⇒ `.lake` miss). Discharges reproducibility premise of all 26 claims. |
| 2 | Quint (ADD, PR tier) | Seeded fast simulation/trace generation TLC can't touch; generates replay interleavings. `changed` 60 s, seed in `bounds.json`, trace hashed. Pass = simulation evidence only, never `model_checked`. |
| 3 | Alloy 6 (ADD, PR tier, narrow) | Relational/config counterexamples ≤scope 6: effect-graph acyclicity, router precedence/shadowing (open task 11), provider order/LIFO, token uniqueness. Scope 3–5, expected-unsat + mutated-must-be-sat control, non-vacuity witness required. Label `model_checked(scope)`. |
| 4 | Apalache (ADD, nightly/extended only) | Only candidate for inductive invariants/BMC beyond TLC enumeration (Ring ∀capacity). 7200 s tier, 600 s/spec; unknown/timeout ⇒ inconclusive artifact; success = own class, never `theorem_proved`. |
| 5 | CBMC (ADD, nightly) | Bounded UB/OOB in vendor C (`vendor/*`) — only tool speaking C. Pixi conda-forge pinned preferred; harnesses under `verification/cbmc/` with mandatory `--unwind` + assertions (pass without = vacuous, gate fails). Optional PR smoke on vendor touch. |
| 6 | Hypothesis + libFuzzer/AFL++ (ADD, split tiers) | `implementation_validated` at scale, closes named 10M-input HTTP differential release gap. PR: derandomized Hypothesis in 60 s; extended/nightly: chunked 10M differential + libFuzzer 10 min/target with minimized artifacts; corpus SHA-256 in `bounds.json`; timeout/flake ⇒ inconclusive + minimize-before-rerun. |
| 7 | Dafny — REJECT/defer | Verifies a re-model (no Mojo extraction), duplicating Lean 4.22 with a second model↔model gap. Proof-to-proof theater risk. |
| 8 | Kani / MS P — REJECT | Kani verifies Rust (none in tree; C → CBMC). P verifies P/C# under Coyote (Mojo cannot run there); duplicates TLA+/Quint claims with another gap. |

Ordering: 1 prerequisite → 2+3 cheap disjoint PR tools → 6 closes release gap → 4+5 nightly unique-claim tools. Madman: **bound raid** — nightly job auto-escalates one dimension/target (depth+2, cap 2→3, values 2→3) under 60 s until timeout, publishes largest passing config + first timeout; claim = “verified to the affordable frontier,” bound shrink overnight = finding. Cheapest: copy `Ring.cfg` to /tmp, depth 8→12, cached TLC 60 s, compare vs 9,841 baseline.

## 30. FV swarm: cheap falsifiers (Hy4 Flash)

Ranked by decisiveness ÷ cost. Pass proves only the stated bound/corpus; every pass needs a must-fail control (§28#7).

| # | Falsifier | Signature / cost |
|---|---|---|
| 1 | Permuted `@state_id` SCXML order (§17#1) | IDs permuted vs document order (root=3, child=0); log order ascending-ID (`cttz`) instead of leaf-to-root/preemption by `priority_order`. ~5 min Python, no Mojo needed (`cttz` absent per §17). Suspect-pass = weakened oracle. |
| 2 | NULL-corpus SQL differential (§4.3/§5 P0-4) | Seeded NULLs in attrs+guards; `attr!=x`, NOT, Difference, nullable ABAC; `filter()` vs SQL admitted sets differ → `check=Allow` dropped by filter = authz bypass shape. ~30 min Python+PG/SQLite; pin corpus hash, minimize first mismatch; 2-valued-translation control must be caught. |
| 3 | Wrap-around churn at reduced gen width (§8.1/§20) | 4–8-bit model: hold stale, free, churn to wrap, deref; mint `gen==0`; three layouts decode differently. Z3 ms / Python loop. Control: remove monotonic guard must fail. |
| 4 | DFS in-progress memoization LFP (§4.4/§6#4) | `a:b\|owner, b:a`; evaluate `b` after `a`, permute order; `Deny` one order, `Allow` other. ~2 min unit test. |
| 5 | Record/replay interleaving scheduler (§9#1/§5 P2-9) | Enumerate `auth→snapshot→revoke/grant→park/resume→check→publish` with 3 independent clocks (alloc/commit/visibility). Stale-snapshot Allow / stale replay / cross-tenant match. ~1 h TLA/Python. Control: drop re-validation must fail. |
| 6 | Lease-steal live-but-stalled worker (§9#1/§14#7) | A claims, provider commits, response lost, A stalls past TTL, B steals+retries; submit `Completed` sans fencing. Two charges / stale Completed accepted / ambiguous auto-released. ~1 h sim. Control: remove fencing must fail. |
| 7 | DST fold injection (§17#9) | Fake clock fold repeat + forward jump; fire-count/fold tag wrong (double/zero, no watermark). ~15 min Python. Control: remove watermark must double-fire. |
| 8 | Nested history-mask / commit-point (§17#2/#3) | Nested compounds + permuted IDs + spawn-failure after commit: history overwrite, shallow-on-parallel lowest-child only, committed-not-armed. ~2 h Python model; hardest (persisted bits already lost). |

Run tomorrow morning: **#1 first** (10-min script, zero implementation dependency, already suspect from absent `cttz` + no ID-order freeze rule; cascades into effects-ordering/projection claims), then #2. Chosen-ones tell: `cttz` order and document order coincide only by unproven freeze convention — decisive mutation changes nothing semantically, everything observationally.

## 31. FV alternate: model as truth (Ember, night alternate)

Thesis: prose specs already contradict (§20: capabilities declared+derived, 3 middleware orders, `Fail(E)` one-vs-accumulated, 3 header budgets, 2 user_data layouts) because nothing forces agreement. One sans-I/O kernel per component as the only hand-written semantics; everything else is a projection that fails loudly on disagreement.

| # | Mechanism | Kills / pilot |
|---|---|---|
| 1 | Pure `step: State×Input→State×Output×Effects` kernels (clocks/alloc/EAGAIN/PG-visibility are inputs); other formalism = derived checker, never second source; temporal wrappers generated from effect lists. | §17#2 commit-before-effects unexpressible; §17#5 epoch restore as input; §20#10 capabilities one pure derive. Pilot: Ring kernel.json, 1 d. |
| 2 | Generated Mojo stubs/adapters: structs, `step()` sig, observable encoding emitted; holes return `Abort(Defect)`; `// GENERATED …@hash`, CI rejects hand edits. | Adapter drift; proof-to-nonexistent-symbol. Pilot: arena stub vs current `BlockCursor`. |
| 3 | Kernel IS the differential oracle: exhaustive (Ring 9,841) or seeded+minimized histories vs adapter every step incl. stuttering; C libs validated kernel↔C first (C stays initial oracle), then kernel replaces it. | Ticked-box-without-proof; §22#6 NULL corpus generated from kernel vs PG; §17#1 document-order observables. Pilot: authz-filter vs PostgreSQL. |
| 4 | Freeze checks generated from kernel tables: one packing, nested header budget, hot-header list, generated diagnostic catalog (CI scan every token = 1 row), `AuthzContract` presence; Lean/Z3 decidable over same tables. | Entire §20 table as a class. Pilot: diagnostics generator must fail today on SW401/SW105, pass after regen. |
| 5 | Error algebra + middleware as kernel composition: phases `pre_router→route→parts→auth/derive→handler→response`; bounded aggregate `ValidationReport∈E`, precedence `Abort>401/403>429>422>400`, total `AbortCause→status`, OpenAPI 3.1 only. | §20#11 biggest inconsistency; §20#7 zero-echo by construction (`{pointer,code,expected}` only). Pilot: operation-ir OpenAPI31 projection diff. |
| 6 | Refinement obligations emitted, labels computed: mappings ledger (init/step/stutter/observables/fairness/assumptions); generator has no path to print “proved” without checked simulation; stale evidence = build failure. | Refinement inflation; fixture→production promotion. Pilot: Request mapping labelled validated, not proved. |
| 7 | Docs are projections; numbers forbidden in prose (tables/budgets/lists generated with hash stamps; CI `generate --check`). | Doc drift class (§7, §19#8); targets-as-achieved (§10#9). Pilot: statechart order/rank table. |
| 8 | Honesty layer: admitted-subset profile pinned to Mojo 1.2.0 `2016d0cd` probes (`defer`/`InlineArray`/`cttz`/recursive ADTs/trait-by-value/Span-across-park/linear Outcome all fail §17/§5 P0-1); generator emits only admitted constructs (flat UInt tables, owned values, `consume_or_report()`). Generation lies at: Nat→UInt64 wrap (explicit transition or Z3 witness), atomicity (memory-order as input or shadow proof), circular oracle (kernel≠intent §5 P2-9), monoculture (one generator bug = all green wrong). Non-projectable: wall-clock budgets, constant-time, THP, allocator/socket truth, `PortalClose` blocking, PG visibility — labelled Assumption/Environment forever. | Non-compiling idioms as class; shadow-proof mass production. Pilot: `mojo run tests/probes/admitted_profile.mojo`. |

Strongest objection (self-attack): at Mojo 1.2 there is no refinement checker, so “model as truth” collapses to “model as hope,” and generation makes failure *worse*: code+tests+docs from one kernel agree tautologically while real bugs live in park/width/interleaving gaps (§21), blocking `PortalClose` (§20#5), PG clocks (§5 P0-3), non-compiling idioms (§17). One smuggled assumption (atomic publication, Nat arithmetic, fairness) projects green everywhere, wrong the same way, retraining reviewers to trust the projection. Plan honest only if assumptions ledger + never-print-“proved” survive schedule pressure — the exact pressure that produced three header budgets in prose.

## 32. FV night beast: 1-night sprint plan (Ember alternate)

Thesis: formalize the gaps (wrap/concurrency/park), not the Nat shadows. Every row gate: focused exit 0 **and** every mutant exit 1 for the named reason **and** non-vacuity witness **and** exact counts recorded. Serial total ≈550 min; execution serial through integrator (`check.py` reuses report names), builds parallel on 3 tracks.

| # | Artifact | Property / bound / falsifier | Min |
|---|---|---|---|
| 1 | `tla/ParkSafety.tla` + `check.py park` — **build first** | Park/reset iff `borrowers==0 ∧ ParkSafe`; post-reset resolve = `Err(StaleEpoch)` even if re-reserved; checked `UInt32` increment fails at MAX. 1 arena/borrower/parker, 2 tickets, epochs {0,1,2}. Mutants: delete guard, epoch-after-cleanups, wrapping increment. | 90 |
| 2 | `tla/Seqlock.tla` + `check.py seqlock` | Accept iff pre==post ∧ even ∧ slot_seq==expected; every mutating path bumps seq. 1W/1R/2 slots, seq mod 4. Mutants: drop post-copy re-read; path without bump. Cheapest; kills §19.3+§19.5. | 45 |
| 3 | `smt/AuthzFilter.smt2` + `check.py authz` | `check=Allow ∧ filter≠True` UNSAT same snapshot; widening rules §22#4; `TupleMember`∈{User,Userset,Public}; design example as template. Mutants (drop disjuncts; widen under Not→`AlwaysAllow`) must go SAT. | 60 |
| 4 | `smt/Handle.smt2` + `check.py handle` | Canonical `(op:8\|gen:32\|slab:24)`, gen≠0, injective, MAX-quarantine; folds `arena_id` seq packing (§21#7). Mutants: 32→16-bit, release-at-MAX, seq reissue. Settles width dispute by construction. | 40 |
| 5 | `lean/Sweet/AuthzLFP.lean` + `tla/AuthzOrder.tla` | SCC=LFP, order-independent, memo only post-convergence (≤n+1 from ⊥); pre-convergence cut ⇒ `Indeterminate`. TLC 16 worlds × both orders. Mutant: in-progress memo (§4.4 trace must appear). | 75 |
| 6 | `lean/Sweet/AuthzAlg.lean` + `smt/Stratify.smt2` | (a) 3VL tables + Allow characterization; (b) stratification ⇔ no negative cycle. Exhaustive depth≤2/3^k; n=3 signed graphs 19,683. Mutants: skip-errored-deny; ignore neg edge. | 60 |
| 7 | `tla/AuthzSnapshot.tla` + `check.py snapshot` | Row@commit c₂ checked ≥ commit-visible token(c₂); alloc≠visible; unmet ⇒ `Indeterminate`; cross-store collection `Unsupported`. Mutants: alloc-seq token, per-segment, MAX watermark — Bob trace reachable under each only. | 60 |
| 8 | `tla/BodyLease.tla` + `check.py bodylease` | Read iff rx_gen∧slab_epoch∧consumer_gen∧Reading; exactly-once finalizer. 1 slot/2 gens/stale consumer. Mutants: drop slab_epoch; drop consumer_gen. | 60 |
| 9 | Extend `smt/allocation.smt2` (existing `smt`) | Accepted ⇒ 128-bit valid ∧ no-overlap ∧ `end≤USABLE−pad`; multi-block ownership joins Live. Update `check.py:462` expectations atomically or extension breaks gate. Mutants: naive cap; forget pad. | 30 |
| 10 | `replay/ParkLease{Accept,Reject}.mojo` pair | §21 madman made executable: borrow moves linear token, reset requires presenting it; Reject must fail compile (named copy/move error; tool error ≠ rejection). Pinned Mojo 1.2.0 `2016d0cd` via pixi. | 30 |

Deliberately cut: §21#5 retiring TLC (availability), §21#6 reset-ordering Lean (night 2 if #1 passes), §22#5 post-check TLC (moot until #3), §22#6 NULL-vs-PG corpus (morning-after #1; no `Exact` label until it passes). Build #1 first: its failure invalidates VerifiedPrincipal split, BodyLease, ORM cursor/pool, snapshot reacquire, ReplayRing at once (production `arena.mojo:12` is single-block, pool-distinct IDs merely trusted — tonight tests whether the spec kernel is even coherent). Runner-up: #3 (failure collapses `Exact`/SQL subset/Superset apparatus).

Schedule (3 tracks, serial execution): 22–23 #1 skeleton mutant-first + #4; 23–00 Gate 1 (15 min, pivot if mutant silent) + #3 + #10; 00–01 #2 + #5 start + #9; 01–02 #8 + #6 + finish #5; 02–03 #7 + #3 mutants + clean reruns; 03–04 buffer/minimize (original bound inconclusive on timeout, never loosen); 04–05 freeze artifacts; 05–06 single coherent final `all` + publish. Method: mutation controls + `summarize.py` publish with v3 evidence rows (property, hashes, tool versions, exact command/exit, bounds, counts, witness, mutant+CE, assumptions ledger, verdict CLEAN/BLOCKED/INCONCLUSIVE).

Staked claim: by 06:00 ParkSafety+Seqlock pass TLC at bounds with every mutant counterexampling for the named reason, and AuthzFilter template UNSAT with both widening mutants SAT — park-validity and filter-widening kernels sound *as specified*, refinement still 0/26. Falsified if: guard-deletion mutant silent at bound (vacuous — night dead); any TLC >60 s at original bound (inconclusive); any axiom/sorry/drift in Lean audit; unmutated AuthzFilter SAT; Reject fixture compiles; baseline `all` breaks from wiring (no publish).

## 33. FV swarm: invariant extraction (Hy4 Flash)

Sources: all 29 `.kiro/specs/*/{requirements,design}.md` ID grep, skill, §§5–32. Variants merged; aliases listed per row.

Collision hot-spots (read first):

- **`INV-M1..M8` worst collision.** Canonical in `sweet-memory/design.md:336`; same IDs redefined differently in observability (`:414`: M1 no-alloc/M2 core cell/M3 comptime names/M4 series cap), debugging (`:340`), HTTP/2 (`:216`), HTTP/3 (`:267`), HTTP client (`:214`), logger (`:170`), guard, api-framework. `INV-M1` 81×, `INV-M8` 68×. Bind owner first (`INV-OBS-M*`, `INV-MEM-M*`).
- **`INV-L1..L6` vs `INV-LOG-1..10`** competing logger namespaces, no mapping (§7#6); `INV-L1` bleeds into memory/observability.
- **One generational-handle theorem under ≥5 names:** `INV-M5`, `INV-M2`, `INV-S7`, `INV-SRV-5`, `INV-SSE-5`, client `design.md:396` (48-bit), execution-model 32-bit, perf 16-bit — widths contradict (§20#1).
- `INV-W1..W6`/`INV-T1..T6` unique to observability; `AUTH-*`, `GRD-*`, `DBG-*`, `INV-S*`, `INV-SRV-*`, `INV-TK*`, `INV-SSE-*`, `INV-WS-*` single-owner — low ID collision, high semantic overlap (§27).

| # | ID(s) | Property | S/L | Method / bounds | Collision |
|---|---|---|---|---|---|
| 1 | `INV-M2,S7,SRV-5` | Reset only if `borrowers==0∧ParkSafe`; epoch latched+bumped before cleanup; stale view ⇒ `Err(StaleEpoch)`. | S | TLC+Lean; 1 arena/borrower/parker, epochs {0,1,2} | Very high (≥5 redefinitions) |
| 2 | `INV-M5/S7/SRV-5` §21#2 §32#4 | One packing `(op8\|gen32\|slab24)`, gen≠0, injective; wrap only via MAX-quarantine. | S | Z3 sat+unsat + Lean Nat; toy then 32/64-bit | Very high (≥5 IDs, 3 widths) |
| 3 | `INV-M5,AUTH-1,W2,SSE-4,TK1,SRV-4` | No Span/Pointer/Reservation survives park/reset; cross-park value pure ticket. | S | TLC; 1 slot/arena, 2 epochs | High (6 specs) |
| 4 | `DBG-I06`, obs `INV-M2`, `INV-LOG-6` §21#3 §32#2 | Accept iff pre==post∧even∧slot_seq==expected; every mutating path bumps seq. | S | TLC; 1W/1R, seq mod 4 | Moderate |
| 5 | `INV-M4,SRV-1,SSE-5` | Storage outlives terminal CQE + all `CQE_F_NOTIF`; `Free⇒inflight0∧pending0∧borrowers0`; CancelAck never releases. | S+L | TLC; 1 slab/2 ops | Moderate |
| 6 | `INV-M8` §21#8 | Accepted ⇒ 128-bit valid ∧ no-overlap ∧ `end≤USABLE−pad`; multi-block ownership in Live. | S | Z3; align 1..64, USABLE 65472, pad 64, canary 8 | High (8 specs) |
| 7 | §21#7/`INV-M5` | Cross-arena spoof rejected; `arena_id=(core16<<48)\|seq48`, seq never reused, exhaustion quarantines. | S | Lean witness + Z3; 2 arenas | High (folds into #2) |
| 8 | `INV-AUTH-12` §22#1 | Kleene algebra exact; `Allow⇔allow=T∧∀deny=F`. | S | Lean induction; depth≤2, 3^k tableau | Low |
| 9 | `INV-AUTH-16` §22#2/#3 | LFP order-independent, memo post-convergence; negative cycles rejected; pre-convergence cut ⇒ Indeterminate. | S | Lean+TLC; A↔B 16 worlds ×2 orders | Low |
| 10 | `INV-AUTH-13` §22#8 §24#2 | One snapshot/request; commit-visible only; alloc≠commit; unmet ⇒ Indeterminate. | S | TLC+Lean floor; 2 stores, 3 txn perms | Low ID |
| 11 | `INV-AUTH-14` §22#4–7 | `check=Allow⇒filter=True`; Exact converse; widening never `AlwaysAllow` unless unconditional. | S | Lean+Z3+PG NULL corpus; depth≤3, {0,1,NULL,Missing} | Low ID |
| 12 | `INV-AUTH-5`/AUTH-9/15 | Default-deny, mandatory tenant, object check required, sensitive/tuple-admin distinct action. | S | TLC/replay; 2 tenants | Moderate (guard overlap) |
| 13 | `INV-GRD-2` | GCRA one cache line; saturating debt; `tat` not advanced on 429/eviction. | S | Z3+TLC; {0,1,MAX} | Low |
| 14 | `INV-GRD-3` | Strict gates default NodeExact/Distributed; no N× quota under REUSEPORT. | S | TLC; N=2, limit 1 | Moderate |
| 15 | `INV-GRD-8` §24#7 §30#6 | Fencing/lease epoch; ambiguous ⇒ Indeterminate; `Ack⇒currentLease`. | S+L | TLC; recover delayable | Moderate |
| 16 | `INV-GRD-7/10` | Cookie mutations need Fetch-Metadata/Origin + `__Host-` token `ct_eq`; zero secret telemetry. | S | replay; 2 origins | Low |
| 17 | `INV-LOG-6` §19#2 §27#8 | Monotone UTC without poisoning floor; scoped `(epoch,ring)`, re-anchored. | S | TLC; +jump sample, epochs {0,1} | Moderate |
| 18 | `INV-LOG-3,W5,M4` | Every drop counted/surfaced; explicit overflow per queue. | S | TLC; cap 2 | High (`INV-M4` overloaded) |
| 19 | `INV-W4` §19#4 | `sample_rate≥1 = head×exit`; no 0; unbiased weighted aggregation. | S | Z3/Lean; rates {1,2,MAX} | Low |
| 20 | `INV-LOG-5,W6,SSE-2` | Escaping total: RFC8259 UTF-8, U+2028/29, no SSE CR/LF/NUL injection, UTF-8-safe truncation. | S | differential; 1-byte splits | Low–moderate |
| 21 | `DBG-I10` §7 §20#2 | One registry: every `SW*` = exactly one row; build fails duplicates; causal slices clamp wrap/negative TSC. | S | CI scan; 100–599, >4096 transitions | Detector itself (`SW401` dual today) |
| 22 | `INV-SSE-5/WS-10` §25#7/#8 | Overwrite only refcount0/no-cursor; credit conservation incl. hdr/mask/control. | S+L | TLC deadlock ON; 2 directions | Moderate |
| 23 | `INV-SSE-8,WS-1` §28#6 | Chunking invariance under every byte split; budget before alloc. | S | differential; 1..N splits, `2^62` hdr | Moderate |
| 24 | `INV-S4,S8` §26#2 §30#7 | Two clocks + fold/watermark; fire-once-per-fold; jumps via misfire; `next_fire≤1024`. | S+L | TLC fake clock+Jump; fold+jump, 8-yr | Low ID |
| 25 | `INV-T6,W1..W3` §19#1/#3 | Zero heap/locks record path; key-blind redaction zero-bytes never truncate; trusted-peer sampling only. | S | replay+differential | Moderate |

Top 5 first: **#4 seqlock** (cheapest ~45 min, kills §19#3+§19#5); **#2 handle width** (~40-line Z3 settles 16/32/48 dispute by construction, propagates to 5 components); **#1 park/reset** (keystone — failure invalidates principal/BodyLease/ORM/snapshot/ReplayRing, §32#1); **#11 filter soundness** (highest semantic blast radius: silent unauthorized release); **#10 commit-visible snapshot** (alloc≠visible ballgame; decides keep-vs-delete cross-store, §14#2). Sequence: #4+#2 (minutes) → #1 → #11+#10 pillars. Reuse `check.py:379` mutation harness + green `ring` baseline (§23); every pass is model-checked-at-bound only (0/26 refined).

Chosen-ones: four FV swarms independently found one shape — Sweet has an **epoch problem**, not separate memory/authz problems. Generation, arena_id, seq, slot_generation, consumer_gen, sample_rate, authz_token are all capsules to burn on park/reset/recalibration/fallback, asserted as plain integers in ≥6 contradictory widths. `cttz`-vs-document-order (§30#1) matters because freeze ID assignment is an unproven convention: semantics-preserving relabeling changes observables where a bounded TLC pass manufactures confidence. Formalize the burn, not the integer.

## 34. FV swarm: artifact inventory (Hy4 Flash)

Read-only scan. Legend: `S<n>` = `verification-status.md` row; `T<n>` = methodology `tasks.md`.

**Corrections to earlier sections:** (1) `Publication.tla` **is run** (`check.py:222-228`, via `ring()`) — §24's vacuity critique stands methodologically (atomic SC actions), but "not run" would be wrong. (2) Published status snapshot digest `c2d372…` **matches `release.json`** — not stale.

| Component | Specified | Model-checked | Proved | Replayed | Missing |
|---|---|---|---|---|---|
| SPSC ring + publication (6) | ✓ Ring, Publication | ✓ 9841 seq + 137 pub, 3 controls | ✗ | ✓ seq on `LogQueue` | Producer/consumer atomics, concurrent impl — S10; T6.4 [ ] |
| HTTP parser/pipeline (7) | ✓ Boundary, Framing, Headers, Pipeline | ✓ 147/48/7/417 + 3 controls | ✗ | ✓ native 25 obs | Response, chunk+full fragmentation, parser mapping — S11; T7.1–7.4 all [ ] |
| Memory arena+allocation (8) | ✓ Sweet.Arena, Lifetime, Z3 | ✓ Z3 u64 witness | ✓ 11 Lean thms axiom-audited | ✗ | Backing alloc, cleanup, block pools, Mojo correspondence — S12; T8.2–8.4 [ ] |
| Radix trie router (11) | ✓ Sweet.Router | n/a | ✓ 4 Lean goals | ✗ | Compressed router, precedence/conflicts, mapping — S14; T11.1–11.4 [ ] |
| Background task queue (19) | ✓ Jobs.tla | ✓ 22 states, 2 controls | ✗ | ✗ (impl null, stub) | Retry/backoff, durable-ack binding — S20; T19.1–19.4 [ ] despite passing artifact |
| E2E request/lifecycle/readiness (20) | ✓ Request, Readiness, Lifecycle | ✓ 278/21/48 | ✗ Effects.lean planned | ✓ 278 fixture; 5 symbols mapped | Bind provider/txn/ack + worker events — S21; T20.1–20.4 [ ] |
| Timing wheel (12) | ✓ Timer + Lifetime dispatch | ✓ 98 states | ✗ | ✗ | No own symbol (stub, ownership unconfirmed), wrap/cancel/stall — S15; T12.1–12.4 [ ] |
| WebSocket, SSE, io_uring, linearizability, Redis (10,14,15,16,18) | ✗ planned names only | ✗ | ✗ | ✗ | All five first models absent — S13, S16–S19; T10.x–T18.x all [ ] |

Registered totals (S28–S48): 26/26 contracts, 18/26 TLC, 4/26 Lean, 1/26 Z3, **5/26 named symbols (all five verified present in `src/sweet/`)**, 5/26 replay, **0/26 refinement**; release `blocked`, 9 gaps. `simulation`/`effects`/differential run only via `gate.py` (`verify --quick`/`--pr` pass, `--release` blocked) — outside the 12-row index.

Stale claims: (a) **Checked, no artifact:** T22.1/T22.2/T22.4 guides marked [x] — `docs/guides/getting-started.md` is one line, no TLA+/Lean content in `docs/`; `formal/README` failure section is generic triage, not the claimed guide. (b) **Checked, overstated:** T2.1/T3.2 separate [x] but only one workflow exists (`.github/workflows/verification.yml`; `ci.yml`/`release.yml`/`benchmarks.yml` comment-only stubs) — job does run both via `verification/sweet verify --pr`, so evidence exists, two-workflow claim does not. (c) **Artifact, unchecked:** T7.1–7.4, T11.1–11.4, T19.1–19.4 remain [ ] though models/checks pass — `tasks.md` unreliable as ledger both ways. (d) **Runner/artifact asymmetry:** `verification/mutations/` **empty** (skill requires stored deliberate mutation per claim); controls inline in `check.py` with logs in `reports/`, no persisted fixtures; `regressions/` holds only `stale-confirmation.json`. (e) **Not stale:** all 12 `.tla` artifacts have runners; published digest matches `release.json`.

Highest-value missing model: **`tla/History.tla` — linearizability of the concurrent ring (task 16).** S10 delivers 9,841 sequential histories; S18 states "No concurrent ring here"; ring is the one component with both implementation symbol and replay existing. Only missing model testing actual producer/consumer atomics — the gap behind lifetime/ABA, split snapshots, effect ordering — rather than another stub transport.

## 35. FV night hunter: silent-failure pre-mortem (Hy4 Flash)

Ground truth: 0/26 implementation-proved; `doctor` = tools exist; every pass is model-checked at a bound. "Verified" currently means a bounded model with a working mutant passed. Each path exploits distance to a running server.

| # | Path | Why gates pass / earliest detector |
|---|---|---|
| 1 | Model/reference mismatch — proof certifies a system that never runs (`Request.tla` no park events; `server/http.mojo` no generation/waiter/free logic; gate green, production `BodyLease` survives reset). | Evidence binds hashes+symbols, but symbol is fixture/stub (`queue.mojo`, `timing_wheel.mojo`); anti-pattern "proof to unlocated symbol" fails no check. Detector: mapping ledger resolving every action to a named `src/` symbol + counterexample-as-compiler replay (§24); CI fails unresolved `source_symbol`. Formalization: checked simulation (level 5). |
| 2 | Compiler/hardware semantics gap — exact model, early-exit compare leaks token; relaxed load reorders on aarch64 while SC model passes. | TLA abstracts SC, Lean Nat, Z3 no compiler correspondence; wall-clock/constant-time/THP/socket/PG named non-projectable (§31#8). Detector: disassembly + dudect with declared budget; HW litmus on deploy CPU; `sizeof` assertion. Formalize: asm constant-time proof + herd/cat axiomatic check; rest permanently Assumption. |
| 3 | Clock/domain mismatch — one +skewed sample poisons floor forever; cross-host monotonic incomparable → quota ×2 under REUSEPORT. | Models use single `now`/`Jump` finite events; no DST fold (`JobSlot` lacks field §17#9). Detector: typed clocks (`MonotonicNs`/`CalibratedUtc(epoch)`/`CivilTime(fold,watermark)`), +10y and fold-injection falsifiers (§30#7). Formalize: two-clock model, `◇(Fired∨Skipped∨Coalesced)`. |
| 4 | Persisted-state corruption — hydrate mints new epochs/keys duplicating charges; lost `history_mask` bits; partial digest accepts wrong topology (§17#3/#5). | Models start clean-init; migration/upcaster + historical corpus outside every model; digest collisions unchecked. Detector: serialize→migrate→hydrate→compare differential over real snapshots, key stability across crash replay. Formalize: store as state var + explicit upcaster steps + full-table digest. |
| 5 | Multi-instance divergence — key blocked on A, accepted on B inside `max_stale`; simultaneously valid/invalid. | All models single-node; single-node `is_leader` vacuous (§26#6). Detector: 2-instance partitioned revoke/accept race; `accepted⇒¬revoked_visible∨fail_closed`; quota-division certificate (§27#4). Formalize: N≥2 TLC, delayable replication, per-instance safety quantifiers. |
| 6 | Fairness assumed but absent — drain hangs (one I/O batch eats whole turn) though `◇Stopped` proved under `WF_vars(Advance)`. | Whole-action fairness proves “something happens”; mechanism unmodeled; max-I/O-batch constant unnamed (§26). Detector: reactor-debt tokens `□(tokens_owed≤K)` + freeze-enforced batch bound; one rejected mutation per fairness action. Formalize: per-action `WF/SF` incl. `SF(ForceClose)` by deadline alone. |
| 7 | Bound too small — 2³² wrap inside uptime (71 min @10⁶/s, 11.9 h @10⁵/s); Feb29∩Monday declared unsatisfiable by 1024-step search (§17#8). | Bounds never translated to `events/s×uptime`; finite search treated as UNSAT. Detector: nightly bound raid publishing largest passing config + first timeout (§29); explicit uptime assertion; symbolic cron satisfiability. |
| 8 | Corpus bias — pinned corpus byte-identical, mid-UTF8 split/NUL seam diverges → smuggling (§11#8). | Drift prevented, discovery prevented; no adversary, no universal chunking gate; NULL-corpus `Exact` rule proposal not gate. Detector: every-byte-split metamorphic + novelty fuzz (§28#3/#6) + lockstep adversarial feeding. Quantify claims as corpus-hash/seeds/bounds only. |
| 9 | Generated-code drift — generator off-by-one from one source; stub+decoder+tests agree wrong, CI green. | Circular differentials (§5 P2-9); nothing proves differential harness can fail (§28#7); registry empty. Detector: independent foreign oracle + mutation registry (survivor ⇒ inconclusive exit 2); proof-carrying generation (§31#6). |
| 10 | Spec-ID collisions — dashboard resolves `SW401` to port exhaustion while freeze meant stale snapshot; on-call chases wrong incident (§7, §33). | Link resolution checked, semantic uniqueness not; `DBG-I10` prose; ~28 codes omitted. Detector: CI scan every `SW\d{3}` = exactly one row, catalog generated from partition. Formalize: decidable uniqueness theorem over generated registry. |

The failure nobody mentions: **deployment identity**. Every spec binds evidence to source hashes/bounds/simulated symbols; none binds to the artifact actually running. Stale rollout/rollback/cached layer/flag injection keeps serving the old ABA-buggy build while gates report green on new source. No spec models promotion (rollout/canary/rollback/config/flags) as a state machine, and nothing asserts live `(binary_sha256, config_sha256, flag_set)` equals the evidence tuple. Closure: promotion burns an epoch, process attests tuple at startup, gate fails closed on mismatch. Until then "verified" is a property of a repository, not a server — the two highest-leverage bridges are deployed-identity assertion + counterexample-replay gate.

## 36. FV night executor: live check run (Hy4 Flash)

All three checks ran fresh and passed; artifacts gitignored, tracked status unchanged. Full report: `.kiro/specs/formal/reports/beast-executor-20261215.md`.

| # | Command | Wall | Exit | Result |
|---|---|---|---|---|
| 1 | `python3 .kiro/specs/formal/check.py doctor` | 2.594 s | 0 | pass — tools only (java 25.0.5.1, tla2tools 1.7.4, mojo 1.2.0, lean 4.22.0, z3 4.15.4) |
| 2 | `timeout 240s python3 .kiro/specs/formal/check.py ring` | 9.759 s | 0 | pass — 9841 bounded/sequential histories, 137 publication states, cap 2/depth 8, deadlock detected |
| 3 | `timeout 240s python3 .kiro/specs/formal/check.py arena` | 6.387 s | 0 | pass — 11 axiom-free theorems, 2 controls (stale-epoch, live-borrow), `implementation: null` |

Verbatim control failures (stack bites): `Ring.log: 16402 generated, 9841 distinct, 0 left`; `Deadlock.log: Error: Deadlock reached.`; `Ring-AliasFull.log: Invariant Agreement violated / State 2: <Attempt …>`; `Publication.log: 261 generated, 137 distinct` + temporal finished; `Publication-EarlyPublish.log: Invariant Published violated / State 2: <Publish …>`; `Publication-Unfair.log: Temporal properties violated / State 2: <Write …>`; `queue.log`: 9841 replay rows all matched; `audit.log`: all 11 goals axiom-free; `live-borrow.log`: `a.borrowers=a.borrowers` vs `=0` mismatch; `stale-epoch.log`: `(reset a).epoch` vs `a.epoch.succ` mismatch. No bound loosened, deadlock never suppressed. `inputs_sha256` identical across all three (`b0a44596…984782`) — one coherent run; `refinement_proved: false` throughout.

What numbers prove: doctor = availability only. ring = at cap2/depth8 no Agreement violation/deadlock, publication liveness at 137 states, `LogQueue(drop_on_full=True)` matches model over 9841 sequential histories — not refinement, other bounds, concurrency, crash/retry. arena = 11 lifetime/handle theorems zero-axiom, both mutations rejected; nothing about production (`implementation: null`). Evidence class: specified + model-checked (ring) + theorem-proved (arena); implementation-proved = 0.

Next cheapest: `python3 verification/check.py smt` (Z3-only overflow witness, fastest); TLC alternatives `jobs` (22 states, fencing) or `timer` (98 states, missing dispatch), both cheaper than ring.


## 37. FV swarm: C port boundaries (Hy4 Flash)

Framing correction (load-bearing): there are **no C-library FFI wrappers** in `src/sweet/`. `check.mojo`/`architecture.py` treat llhttp/yyjson/c_ares/libuv/liburing as **forbidden** (SW301). Only live FFI is `std.ffi.external_call` in `platform/linux.mojo` (16 enumerated syscalls). Mojo modules are **reimplementations**; C trees are **latent oracles**; boundary is policy, not linkage — differential testing must be out-of-tree. Also `differential/native.py` is a link-map/loader-trace comparator, **not** an oracle comparator.

| # | Boundary | Preserved contract / method / gate / residual risk |
|---|---|---|
| 1 | llhttp 9.2.1 (`b0b279f`) → `http/parser.mojo` | Contract: accept/reject + status identity (400/413/414/431/501), cursor, completion, framing (chunked vs CL, HEAD/204/304, interim ≤8, trailers), limits (100 hdr/8192 head/65536 overhead/10 MiB), byte-exact grammar. Method: out-of-tree C oracle CLI (`llhttp_execute`, 4-byte lenient prefix per `fuzz_parser.c`) emitting `(status, err, consumed, trace)`; Mojo replay; seeded corpus from `test/{request,response}` + generated delimiters; delta-debug; first mismatch `(seed, offset, 16B hex)`. Gate: 10M differential already registered release gap — require pinned commit+corpus SHA+Mojo `2016d0cd`+must-fail mutant. Risk: current replay compares 25 abstract obs (whole head one token) — cursor/chunk/error invisible; lenient modes accepted by oracle, rejected by Mojo → intersect domain + allowlist or every mismatch is noise. |
| 2 | yyjson 0.8.0 (`e01ae9d`) → `json/serializer.mojo` | Contract: RFC8259 at `YYJSON_READ_NOFLAG`, byte-exact `quote` (`\u00xx` lowercase, no slash escape), surrogates, budgets (1 MiB/65536 nodes/depth 64/1024 digits/65535 keys). Method: oracle `yyjson_read→write` per `fuzzer.c` NOFLAG; 557 files `test/data/{json,num}` + generated escapes; compare (accept, canonical bytes, err). ASan/UBSan on oracle; Z3 on `quoted_size` sum + `unsigned()` wrap check. Gate: break-escaper mutant must fail. Risk: yyjson **allows duplicate keys** (`yyjson.c:1743,1798`), Mojo `value()` rejects — intentional divergence, allowlist not fix; numbers parsed syntactically, never projected → no numeric equivalence claim; `String(Int)` vs FP emission uncompared. |
| 3 | c-ares (`3ac47ee4`) → `client/dns_wire.mojo`, `dns.mojo` | Contract (wire only): QNAME labels/pointers ≤16 hops, forward-ban, target≥12, echo, flags `0xF840==0x8000`, TC→TCP, rcode3 negative, CNAME ≤8, TTL cap (`2^31→0`), A/AAAA len 4/16, UDP 4096/TCP 16384. Method: oracle `ares_parse_*_reply` over 74 fuzzinput seeds + fuzznames; C side ASan/UBSan+CBMC bounded lengths; Mojo deterministic replay CLI; compare (accept, addrs, ttl, negative). Gate: pinned 74-seed SHA+versions; corrupted-pointer control rejected by both; parser-only, no network. Risk: c-ares async resolver (search/`resolv.conf`/retries/0x20-ID) vs single IPv4 peer — only parser comparable; `SW302` excluded from mismatch accounting. |
| 4 | libuv → `reactor/epoll.mojo`, `outbound.mojo` | Contract: EINTR/EAGAIN transient→retry, `MSG_NOSIGNAL`, `O_NONBLOCK\|O_CLOEXEC`, EINPROGRESS+`SO_ERROR`, deadline clamp `INT32_MAX`, one owner closes fd+ep, one snapshot across park. Method: TLC readiness (48 histories)/boundary/pipeline; out-of-tree `uv_poll/uv_run` oracle on scripted socketpair; Mojo replay errno/deadline. Gate: readiness green + witness + mutation; control EAGAIN storm + EPOLLERR edge. Risk: close callbacks/reentrancy/`uv_cancel` no counterpart; `Channel.ready()` collapses EPOLLERR/HUP into generic Error vs libuv status codes — follow-up, not merge block. |
| 5 | liburing → `reactor/io_uring.mojo` | Contract: **none implemented** (one comment line). Pin before code: SQ/CQ ownership, opcodes, cancel before/after terminal CQE, reuse only after drain, GETEVENTS deadline, errno→Error. Method: planned `Completion.tla`+cfg (2 values non-vacuity), Z3 ring indices/wrap, CBMC only if C shim appears. Gate: model+cfg+mutation must exist first; refuse stub-as-checked. Risk: status already **planned** — any proof claim = allocating proof to unlocated symbol. Specified/planned only. |
| 6 | Live C ABI — `platform/linux.mojo` | Contract: 16-call allowlist; `Address=sockaddr_in` 16B manual htons; `Event`=packed `epoll_event` 12B (flags\|slot\|epoch); errno via `__errno_location`. **Probe executed (scratch, repo untouched): glibc `sizeof(epoll_event)=12`, align 1, `data@4` (`__EPOLL_PACKED`) — Mojo 3x u32 layout correct, no ABI bug.** Real UB: `send_bytes/some` if `sent>len`, `len−sent` negative→size_t huge to `send` + `unsafe_offset` OOB — Z3-witnessable wrap. Gate: `sizeof/offsetof` harness asserts + `sent≤len` at seam. Risk: x86-64/glibc-specific, packing non-general, no compile proof today. |
| 7 | No-C-FFI law (SW301) | Contract: no vendor name/`dlopen`/`DLHandle`/`std.python` in `src/sweet`; only `linux.mojo`+16 symbols. Method: lexical tripwire + ELF link-map/loader comparator. Gate: `check.mojo` JSON + ARCH-008 fingerprint + `native.py` equality (4 binaries). Risk: enforcement **lexical** ("do not resolve types or transitive aliases") — renamed wrapper smuggles FFI; loader trace is "CLI check only" so error-path `dlopen` unobserved; vendor HEADs pinned in practice (`b0b279f`/`e01ae9d`/`3ac47ee4`) but **no `.gitmodules`** — provenance undeclared, pin SHAs in manifest or "pinned oracle" is fiction. |
| 8 | Bun-style harness + evidence gate | Claim = (oracle commit, corpus SHA, bounds, observation shape, first mismatch, mutation control), never unbounded "identical". Method: length-prefixed oracle CLI + Mojo replay + delta-debug minimizer + intentional-divergence allowlist; record versions. Gate: `targets.json` names 10M HTTP differential but **no oracle harness exists**; reject skipped/stale/admitted; refinement 0/26. Risk: replay 5/26 bounded; 10M pass validates compared corpus only; without allowlist harness dies on known divergences (dup keys, lenient hdrs, SW302). |

Madman: stop *searching* for equivalence, *synthesize* the distinguishing input — bit-blast C routine + modeled Mojo machine into one relation, CEGIS loop with Z3 requesting a disagreeing input, replay witness natively, pin as next seed. Endgame: generate Mojo parser state table from llhttp's generated `llhttp.c` at build time (structural equivalence; harness audits transpiler only). Insight: all five C deps ship fuzz targets — expensive part is deciding contract-vs-policy divergences; whoever writes the allowlist first controls what "port" means. Cheapest experiment (~half day, no installs): ~100-line C oracle CLI (length-prefixed JSON stdin → `(accept, canonical, err)` via NOFLAG read/write) + ~30-line Mojo replay over `quote`/`validate_json`; feed 557 `test/data/{json,num}` files + hand-built 30-case escape/surrogate/budget set; record first mismatch (offset, hex, corpus SHA-256). Extend to llhttp only after shape proves out.

---

## 38. Resolution Ledger — Fixed, In-Place Reconciled & Verified (2026-12-15)

> **Honesty Boundary:** All formal proofs and TLC models below are **model-checked / SMT-proved at their stated bounds** with verified must-fail mutation controls, zero TLC warnings, zero `Mutant*` tokens in invariants, explicit `PrintT` non-vacuity witnesses, and live `verification/check.py` (`smt` & `phase0`) + `ARCH-008` `bounds.json` enforcement (`refinement_proved: false` until Phase 1 S1-admitted Mojo runtime symbols exist).

### A. Cross-Spec Reconciliation & Architecture Blockers (`[x] DONE IN-PLACE`)

- [x] **DONE — §7 Diagnostic Registry & Link Collisions (P0/P1):** Rebuilt `.kiro/specs/sweet-agent-experience/diagnostic-catalog.md` as the sole `DBG-I10` registry (`73` unique codes across `SW101–SW609`, `0` duplicates): aligned `SW105`/`SW106`/`SW202`/`SW203`/`SW204`, relocated AX codes `SW401–403 -> SW451–453` across `diagnostic-catalog.md`, `semantic-change-analysis.md`, and `experiments/{editor,ax}.py`, disambiguated H2 config/admission as `SW305`/`SW306` (preserving `SW303`/`SW304` for `operation-ir`), separated static freeze `SW208` from runtime `SW406` and `@secret` `SW205`, registered `SW504–SW507` + `SW510–SW512` (`sweet-auth`) and `SW600–SW609` (`sweet-style`), widened `DBG-I10` to `SW101–SW699`, fixed `.kiro/specs/sweet-server/tasks.md` anchor, and updated `.kiro/specs/README.md` (`bash verification/setup.sh tlc`, `INV-LOG-1..10`, `[design]` wording).
- [x] **DONE — §8.1 / §10 #1 / §20 #1 Canonical Handle Packing:** Unified `(op:8b | gen:32b | slab_idx:24b)` (`gen != 0`, `gen == 0xFFFF_FFFF => permanent quarantine`) in-place across `operation-ir.md`, `execution-model.md`, `request-lifecycle-perf.md`, `sweet-memory/design.md`, and `sweet-http-client/design.md` (including §14 & §18.3, fixing `ClientReqSlot` `128 B` and `BodyLease` `56 B` with `decompressed_bytes`).
- [x] **DONE — §8.1 / §20 `operation-ir.md`, `design.md`, `execution-model.md` & `requirements.md` P1/P2 Blockers:** Added `authz_contract: Optional[AuthzContract]` + `SW510–SW512` freeze pass; unified ONE 7-phase request pipeline (`pre_router/guard -> route -> parts -> auth/CSRF/GCRA/authz -> body/idempotency -> middleware_ids -> handler -> response`); downgraded `OUT-5` honestly to `consume_or_report()` + `SW201`; resolved `OUT-6` non-parking `Pull.release` (`EAGAIN -> poison+close`); unified nested header budget (`8 KiB` head / `16 KiB` framing / `65,535` `UInt16` cap) + exact 10-header `UInt16` mask + zero-echo Applicative `ValidationReport` (`errors[] <= 4 KiB`, `Abort > 401/403 > 429 > 422 > 400`) across `operation-ir.md`, `design.md`, and `requirements.md`; corrected `.text.sweet.hot` (`hugetlbfs`/2 MiB `PROT_READ | PROT_EXEC` anon copy); updated Req 16.7 to OpenAPI `3.1`.
- [x] **DONE — §9 Guard Threat-Model Closures (In-Place):** Integrated `lease_epoch` fencing on `Idempotency-Key` `Completed`, `Indeterminate` ambiguous external outcomes, `(tenant_id, issuer_id, auth_scheme, subject/api_key)` scope + authz-version replay re-validation, credentialed WS/SSE upgrade CSRF perimeter, Stage-2 `tarpit_candidate` -> post-Stage-4 unauthenticated enforcement + `<= 2 KiB` pre-auth login account throttling, `NodeExact`/`FailToLocal` quota division (`FailClosed` on strict gates), relative-delta distributed GCRA, and `OriginMatcher` before `OPTIONS` preflight directly into `sweet-guard/design.md` §§1–6.
- [x] **DONE — §11 HTTP/3, WebSocket & SSE Closures (In-Place):** Integrated coalesced QUIC packet loop, key-update epoch FSM + AEAD limits, per-path migration resets, and two-GOAWAY lifecycle directly into `sweet-http3/design.md` §4; slot-pinned async headers, exact H2/H3 WS flow-control byte credit, H1 upgrade body rejection, multi-deadline multiplexer, and `INV-LOG-1..10` directly into `sweet-websocket/{design,requirements}.md`; and slot-pinned async headers, refcounted `ReplayRing` slabs, multi-deadline multiplexer, WHATWG `id:` NUL omission (`128 B` cap), and `INV-LOG-1..10` directly into `sweet-sse/{design,requirements}.md`.
- [x] **DONE — §12 HTTP Client, Resilience & ORM P0/P1 Closures (In-Place):** Integrated `ReplaySlabHandle` (`BudgetedPark`), `56 B` generational `BodyLease` + single finalizer + `ReadingBody` deadlines, `SingleFlight` canonical key + `min(waiter_deadlines)`, single `sweet-resilience` `RetryBudgetSlot` authority (floor `1`, `eff_retries < allowed`, nested cap `<= 4`), `(state_epoch_ns, probe_id)` `CircuitBreaker` probes + `ProbeAbort` reopening + absolute `open_until_ns` SPSC merge, `PublicOnly` forward-proxy attestation, negotiated-authority `Alt-Svc` pooling, and per-core `PgPoolLedger` + pointer-free `BudgetedPark` `CursorHandle` directly into `sweet-http-client/design.md`, `sweet-resilience/{design,requirements,tasks}.md`, and `mojo-orm/design.md`.
- [x] **DONE — §17 State, Validator & Scheduler P0/P1 Closures (In-Place):** Integrated topological pre-order runtime bit IDs + 64 B `@state_id` LUT, stage-then-commit with SCXML exit-before-cancel, immutable `.rodata` `TransitionRow` + `Cache Line 3` `HistorySlot[8]` (`64 B`), `128 B` `ScopeSlot[4]` with dedicated non-rejectable completion bitmask, `HAS_AFTER` flag, and epoch-preserving `@durable` hydration + full-table `machine_digest` into `sweet-state/design.md`; order-independent restored branch budgets, schema-sized Pass-0 tape, and concrete width-bucketed bitsets (`BitSet64/256/4096`) into `sweet-validator/design.md`; and symbolic 400-year Gregorian satisfiability (`DOM_STAR`/`DOW_STAR` OR), stored `(last_fired_civil_ms, last_fired_fold)` in `JobSlot` CL0, single-word `Atomic[UInt64]` `LeadershipCell` `(epoch:16b | verified_until_ms:48b)`, coalescable `RunFinished` bits, and explicit Mojo 1.2 ASAP-safe `try/finally` inline guard into `sweet-scheduler/design.md`.
- [x] **DONE — §19 / §26 / §35 Logger, Observability & Debugging Closures (In-Place):** Integrated key-aware credential-denylist redaction (`VAL_KIND_REDACTED`, zero value bytes), non-feedback epoch-scoped UTC floor (`50 µs` `reorder_grace_ns`), `Atomic[UInt64]` drop counters, drop-newest-only SPSC (`requirements.md` & `design.md`), and honest Phase-1 `invariants.json` prerequisite into `sweet-logger`; `effective_sample_rate = head_factor * exit_rate`, writer-side `CoreMetrics.seq` odd→even checkpoint bumps, shadow-cursor `cached_read_pos` 80% shedding, wired anomaly/SLO status bitsets incl. `Fail(Defect)`, disjoint `INV-OBS-M1..M5` + `INV-LOG-1..10` namespaces, and Deployment Identity Attestation into `sweet-observability/{design,requirements}.md`; post-copy double-read `FlightRecorder` sequence validation (`DBG-I06`) + deployment identity (`DBG-I05`) into `sweet-debugging/design.md`; and `max_io_batch_per_turn = 64` into `execution-model.md`.
- [x] **DONE — §37 #6 Live Linux C ABI Seam Fix:** Hardened `receive`, `send_some`, and `send_bytes` in `src/sweet/platform/linux.mojo` (returning `-1` with `errno = EINVAL` on OOB `sent < 0`, `sent > total`, or `len(buf) <= 0`, and `0` on `sent == total`); verified `mojo format --line-length=80`, `mojo build --emit object`, and `SW301` architecture lint on `Mojo 1.2.0 (2016d0cd)`.

### B. Executable Formal Verification Artifacts Wired into `verification/check.py` (`[x] DONE`)

| Status | Artifact | Tool & Gate | Clean Result | Must-Fail Mutants Caught |
|---|---|---|---|---|
| [x] DONE | `verification/smt/handle.smt2` (§32 #4, §33 #2) | Z3 4.15.4 (`check.py smt`) | `unsat, unsat` + `release_gen` witness `sat` | Unquarantined `0xFFFFFFFF` ABA wrap (`sat`), `65,536`-cycle 16-bit vs 32-bit collision (`sat`) |
| [x] DONE | `verification/smt/authz_filter.smt2` (§22 #4, §32 #3) | Z3 4.15.4 (`check.py smt`) | `unsat` + NULL-admin witness `sat` | Drop `viewer_public` (`sat`), collapse `Not` subtree to `Exact` `AlwaysAllow` (`sat`) |
| [x] DONE | `verification/smt/stratify.smt2` (§22 #2, §32 #6) | Z3 4.15.4 (`check.py smt`) | pos cycle `sat` + universal 19,683-graph `iff` `unsat, unsat` | Weaken strict `>` on negative edge (`sat`) |
| [x] DONE | `verification/smt/allocation_padded.smt2` (§21 #8, §32 #9) | Z3 4.15.4 (`check.py smt`) | 77-pair align×stride equivalence `unsat` + 48 B witness `sat` | Omit 64 B `SIMD_TAIL_PAD` + 8 B canary (`sat`) |
| [x] DONE | `verification/tla/Seqlock.tla` (§21 #3, §32 #2) | TLC 1.7.4 (`check.py phase0`) | PASS (`185` gen / `131` distinct, `seqlock_wrapped_and_validated`) | `MutantNoPostCheck` (VIOLATED), `MutantNoBump` (VIOLATED) |
| [x] DONE | `verification/tla/ParkSafety.tla` (§21 #1, §32 #1) | TLC 1.7.4 (`check.py phase0`) | PASS (`223` gen / `60` distinct, `park_reset_invalidated_old_ticket`) | `MutantDropBorrowGuard`, `MutantEpochAfterCleanup`, `MutantWrapBorrowers` (all VIOLATED) |
| [x] DONE | `verification/tla/AuthzOrder.tla` (§22 #3, §32 #5) | TLC 1.7.4 (`check.py phase0`) | PASS (`28` gen / `20` distinct, `lfp_converged_ab_allow`) | `MutantInProgressMemo` (VIOLATED) |
| [x] DONE | `verification/tla/AuthzSnapshot.tla` (§22 #8, §32 #7) | TLC 1.7.4 (`check.py phase0`) | PASS (`10` gen / `7` distinct, `commit_visible_denied_revoked_bob`) | `MutantAllocAsToken` (VIOLATED) |
| [x] DONE | `verification/tla/BodyLease.tla` (§21 #4, §32 #8) | TLC 1.7.4 (`check.py phase0`) | PASS (`45` gen / `16` distinct, `bodylease_reused_and_fenced`) | `MutantDropSlabEpoch`, `MutantDropConsumerGen`, `MutantDualFinalizer` (all VIOLATED) |
| [x] DONE | `verification/tla/Upgrade.tla` (§25 #1) | TLC 1.7.4 (`check.py phase0`) | PASS (`25` gen / `17` distinct, `clean_ws_pipelined_frame_consumed`) | `MutantStopAtHead` (VIOLATED) |
| [x] DONE | `verification/tla/PullRelease.tla` (§24 #5) | TLC 1.7.4 (`check.py phase0`) | PASS (`7` gen / `5` distinct, `pull_release_drained_and_reborrowed`) | `MutantPoolBeforeReady`, `MutantReuseOnEagain` (both VIOLATED) |
| [x] DONE | `verification/tla/IdempotencyFence.tla` (§24 #7, §30 #6) | TLC 1.7.4 (`check.py phase0`) | PASS (`13` gen / `10` distinct, `fenced_zombie_worker_a_after_b_completed`) | `MutantDropFencing`, `MutantReleaseAmbiguous` (both VIOLATED) |
| [x] DONE | Existing `verification/check.py smt` regression | Z3 4.15.4 | PASS (`status: "pass"`) | Overflow witness intact |

### C. Intentionally Remaining Phase 1 / S1-Held Work (`[ ] DEFERRED`)
- [ ] **Phase 1 / S1-Held:** Out-of-tree C differential oracle CLIs (`yyjson`, `llhttp`, `c-ares`) & 10M fuzzing campaign (§28, §37 #8).
- [ ] **Phase 1 / S1-Held:** CI Evidence v3 schema + JDK 21 pin + Quint/Alloy/Apalache/CBMC wiring (§29).
- [ ] **Phase 1 / S1-Held:** Implementation-level refinement (`0/26 -> N/26`) and `tla/History.tla` concurrent ring linearizability once production Mojo symbols exit S1 hold (§34).


## 39. Style swarm: DX/AX rules (Ember)

Reading note: §38 ledger records the diagnostic catalog rebuilt as sole `DBG-I10` registry (57 codes, 0 duplicates, AX relocated `SW401-403 -> SW451-453`). These rules are therefore *preventive machinery* (next collision = CI failure), not a claim today's prose is clean everywhere (e.g. `semantic-change-analysis.md:20` still says "Report SW402" where catalog now assigns `SW452`).

| Group | Rules (ID — gist — enforcement) |
|---|---|
| A. Diagnostics | DIAG-01 every emitted diagnostic carries catalogued `SW\d{3}`; every token resolves to exactly one row (CI `DBG-I10` scan; lint rejects bare hot-path strings). DIAG-02 IDs belong to rule; wording/location/severity may evolve, meaning never; retirement needs replacement note (catalog diff = API change). DIAG-03 one record, three renderings (JSON/terminal `rustc`/`miette`/editor share record; CI parity fixture byte-identical facts). DIAG-04 every diagnostic states code, affected ID, location, causal path, expected vs actual, bounded remedy, exact recheck (`sweet check` schema-validates records). DIAG-05 deterministic sort severity→op→path→range→code + coalesce duplicates (golden multi-error fixture, relocation-stable). DIAG-06 redacted type facts only, never raw values/secrets/abs paths (typed emitter + canary-secret CI). DIAG-07 `help:` bounded/safe: preview-only, revision-bound, never implicit write or repo shell strings. DIAG-08 unknown/incomplete/stale is first-class diagnostic (exit 1 incomplete, 2 tool failure; skipped never pass). |
| B. Invariants | INV-01 only owner defines, others reference ID (bidirectional derived index, duplicates fail). INV-02 owner-namespaced IDs only (`INV-MEM-*` etc.); bare `INV-M1`/`INV-L1` citations rejected. INV-03 complete entry: aliases, owner, statement, scope, assumptions, counterexamples, diagnostics, check IDs, witness, negative control (schema-validated). INV-04 one property/one owner/one name/one value; safety constants defined once, others cite (same-name/two-literals lint). INV-05 append-only evidence keyed to digests; fixture≠implementation-proof labels; never execute repo shell strings. INV-06 mutation discipline: baseline first, crash≠killed, inconclusive≠killed, survivors are tasks, critical survivors block. |
| C. Generated boundary | GEN-01 one declaration (`OperationSpec`+`SchemaNode`) lowers to everything; shadow manifests prohibited (fingerprint mismatch fails closed; CI regen+diff). GEN-02 generated files read-only to humans/agents; edit authoring source only (write-denied paths). GEN-03 structural vs doc digests separate (docstring edit = `doc_digest` only, zero recompile; binary-equality CI). GEN-04 stable durable IDs explicit/namespaced (`users.get`); dense per-build ints never persisted/cited (freeze uniqueness/dangling validation). GEN-05 derived facts derived only; manual declaration = freeze equality assertion (`SW`-diagnostic on mismatch). GEN-06 test overrides never erase production edges; impact = old∪new reverse closures. |
| D. Docs-next-to-code | DOC-01 docs generated from frozen declaration, version-matched, retrieved by stable ID (stale refuses render `SW451`). DOC-02 every op/failure/port discoverable offline, exact-ID first, bounded slices + explicit truncation, never split UTF-8/diagnostic/JSON value. DOC-03 examples are compiled fixtures with provenance, treated as untrusted data (parity-run + secret-canary scan). DOC-04 assumption/bound changes disclosed in diff with counts+controls before new baseline (bound literals defined once, INV-04). |
| E. Error taxonomy | ERR-01 closed three-exit `Outcome[A,E]` (`Ok\|Fail(E)\|Abort`); dual-Optional forbidden (`SW204`-family). ERR-02 every `Fail` tag has explicit wire mapper, catch-all insufficient (`SW201` freeze). ERR-03 `Abort` never swallowed/mapped/retried; recovery touches `Fail` only, removes handled tags (`consume_or_report()` honest seam). ERR-04 exceptions only at setup/legacy adapters; new hot fns one failure channel (ARCH-006). ERR-05 never erase error to text; composition unions unhandled + recovery tags. ERR-06 independent violations accumulate bounded zero-echo (`ValidationReport`, max 32, ≤4 KiB `{pointer,code,expected}`); dependent stages short-circuit; precedence `Abort>401/403>429>422>400`. ERR-07 wire sanitized only (no exception text/SQLSTATE/stack/`cause`); full diagnostics redacted log ring. ERR-08 finalizers infallible/non-parking/abort-preserving; secondary attaches never overwrites. ERR-09 capability failures stable pre-use (`SW301/SW302` + introducing path). |
| F. Failure logging | LOG-01 returned error logged with stable tag == wire tag (lint tag constants; wire↔log fixture join). LOG-02 key-aware redaction at bind, secret values zero bytes never truncated prefix (credential denylist both paths + canary CI; §19#1). LOG-03 disabled logging never evaluates expensive args; declared knobs wired (lazy-thunk lint + counted-work CI; §19#9). LOG-04 overflow/sampling/drops counted+surfaced, one explicit policy per queue (atomic counters; drop-newest-only where design says so §19#10). LOG-05 typed non-poisoning clocks (epoch-scoped floor, reset on recalibration, `clock_jump` marker §19#2). |
| G. Honesty | HON-01 every claim states evidence class+bound; `[design]`/`[est.]` never SHALL, targets never worded achieved (text-lint superlatives need tool+threshold+reference+corpus). HON-02 no proof binds to stub: every verified symbol resolves or claim downgrades (CI unresolved ⇒ inconclusive). HON-03 stubs are typed discoverable states with owner+`SW302` reason+task ID; bare TODO/pass banned on public paths. HON-04 checkbox ledgers evidence-bound both ways (checked↔artifact + negative fixture + replay command reconcile). HON-05 verification selection widens on doubt, never lowers bound for latency (incomplete plan exits 1; §38 ledger discipline). HON-06 frozen history labelled frozen, stealth edits banned; live prose drift is bug. HON-07 architecture checked over resolved imports (aliases/re-exports/generated), private adapters owner-only (ARCH-001..004 fixtures). |

Top-5 DX rules (agent ranking): (1) DIAG-01+INV-02 one ID/one owner/one meaning CI-enforced — kills wrong-incident class (§§7/19/20/33). (2) GEN-01/02 declare once, generate everything, never hand-edit generated. (3) ERR-02/03 closed `Outcome`, total `Fail` coverage, non-swallowable `Abort`. (4) DIAG-04/06+LOG-02 actionable+safe diagnostics (code/ID/path/expected-actual/remedy/recheck, redacted facts, zero-byte secrets). (5) HON-01/02/05 honest evidence: class+bound on every claim, located symbols only, widen on doubt.

Agent footnote: deepest pattern is wrong *referents* (one ID three meanings; one theorem five names/widths; one budget three docs) — every STY rule is referent discipline enforced in CI before a human/agent must resolve it.


## 40. Style swarm: architecture rules (Ember)

Baseline honesty: two enforcers exist and are partial — `check.mojo` lexical SW301 scan (allowlist duplicated in both files, itself an R8 violation inside the enforcer); `architecture.py` ARCH-001..008 + import BFS, but ARCH-001/002 fire only under `handlers/operations/routes/middleware/` paths that do not exist in `src/` (currently dormant).

| # | Rule | Machine check / prevents |
|---|---|---|
| R1 | FFI confinement SW301 hardened: no `std.ffi`/`DLHandle`/`std.python`/vendor C in `src/sweet/` except 16 syscalls in `platform/linux.mojo`; renamed wrappers count. | Lexical tripwire **plus ELF/link-map comparator** (`native.py` over 4 binaries — load-bearing half). Prevents §37#7 lexical smuggling. Low cost. |
| R2 | One-way layer DAG: `platform/core/memory` ← sans-I/O engines ← server/reactor ← api-framework/lifecycle ← apps; auth→authz one-way; server imports no protocol pkg; one pipeline owns order, `middleware_ids` cannot redeclare perimeter. | Full-DAG topological sort (extend `architecture.py:123-216`), freeze cycle pass. Prevents §8.1#4/#5, §20#12, §12#7. Medium. |
| R3 | Handler/transport/core separation; engines own no I/O: deterministic `step(state,bytes,eof)`, no fds/clocks/sockets/DB/routes; handlers get narrow `FromRef` ports only. | fd/clock/`external_call` grep outside allowed dirs; `step`-shaped surface check. Prevents §11#8 desync, §12#6 cursor bypass, §12#10 Alt-Svc pooling. Low–med. |
| R4 | Deep modules: closed `Outcome[A,E]`, errors defined out of existence; no dual-Optional; `Abort` un-retryable/unswallowable; total `Fail` mappers. | Dual-optional grep tripwire; freeze SW201 coverage; `consume_or_report()` seam (honest OUT-5 downgrade). Prevents §8.1#3, §5 P0-1, §20#11. Medium; label freeze-checked not compile-proved until S1. |
| R5 | No global mutable state/ambient authority: authority via explicit `RequestContext` + capability ports; per-core `!Send` at start. | Module-`var`/mutable-comptime/`getenv`/`now` grep outside freeze seam; SW105. Prevents §19#2 floor poisoning, §12#7 MPMC, §19#6 read_pos ping-pong. Low (tree already clean). |
| R6 | Single-owner exactly-once infallible non-parking finalizers (OUT-6): one named finalizer per resource on every path; `EAGAIN`⇒poison never pool; never overwrite `Abort`. | AST: finalizer names not `raises`, no blocking calls; `.release(` caller-file count ==1 per type; TLC PullRelease/BodyLease green (§38). Prevents §20#5, §12#9 (most likely UAF), §12#2. Med-high; best correctness-per-dollar. |
| R7 | ParkSafe boundary: no views across park/reset; ≤256 B or pre-charged `BudgetedPark`; arena resets before park; async SQE slot-pinned never stack. | Freeze type-traversal of `PendingSlot` structs + `sizeof≤256`/ledger charge; reset-before-park grep. Prevents §8.1#2, §12#1, §11#3, §21#1. Medium. |
| R8 | One owner per cross-cutting constant (packing, budgets, hot-header list, SW codes, invariant IDs): defined once, cited elsewhere; restatement with different value = build failure. | Generated constants + `DBG-I10` scan; literal audit outside owner; Z3 handle proof (§38 green). Prevents §20#1/#4/#6, §8.1#1 widths, §33 INV-M collisions, §7 SW401. Low. **Most-violated rule in specs themselves** (see below). |
| R9 | Bounded everything reserved before allocation; `0=unlimited` unconstructible; budgets restore on backtrack; `Budgeted` token threaded. | Freeze budget-sum; `=0`-unlimited grep; nested-retry product at freeze. Prevents §9#10 placeholders, §17#6 order-dependent validator budget, §17#8 search-as-proof. Medium. |
| R10 | Generated files carry `// GENERATED <src>@<sha>` headers, never hand-edited; fingerprints `(code,doc,toolchain,target)` must match or fail closed. | Header regex + `generate --check` empty diff; ARCH-008 fingerprint. Prevents §7 hand catalog, §34 ledger drift, §35#9 monoculture. Low–med per artifact. |
| R11 | Size budgets: files ≤400-line ratchet (no growth without split), small functions, `.text.sweet.hot ≤1.5 MiB`, hot core ≤24 KiB/`<4 KiB` SIMD core, cold `@noinline`. | `wc -l` ratchet (current max `parser.mojo` 367, `client.mojo` 355/52 defs god-file smell); `readelf -S` section assert. Prevents L1i cliff, §20#6 PHF regression. Trivial cost. |
| R12 | Dead-code/stub quarantine: ≤3-line files never imported-as-implemented or registry-bound; stubs `Abort(Defect)` behind gate or deleted; every registry row resolves to non-stub `def`. | ≤3-line scan fail unless allowlisted owner+expiry; registry×`grep def` cross-check. Prevents §35#1 proof-to-stub, §24#6 trivial mutants, §34 ledger rot. Low. |

Enforcement order: (1) this week near-zero — R1 ELF gate, R8 uniqueness scan, R10 catalog `--check`, R11 wc ratchet, R12 stub scan; (2) R2 DAG promotion of dormant ARCH-001, R5/R9 greps; (3) S1-gated R3/R4 AST, R6 registry, R7 traversal (label honestly specified/model-checked ≠ validated).

Most-violated in-specs: **R8** — not close. `INV-M1` ×81 under ≥8 meanings, widths 16/32/48/64, three header budgets, two packings, `SW401/403/105/106` dual meanings, `INV-L` vs `INV-LOG` namespaces, `SW406` ×3 — §38A records instances reconciled 2026-12-15, but pattern (local restatement vs citing owner) recurs every wave and infects enforcers (duplicated syscall allowlist). Tell: wherever a spec writes a number/ID another spec also writes, that sentence is a future P1 — generate from owner or delete. Hidden core: *never let a second file state a fact the first file owns.*

## 41. Style swarm: verifiable-by-construction (Ember Verifier)

Gaps verified read-only: `verification/mutations/` **empty** (controls ad-hoc string surgery in `check.py`, logs gitignored); `gate.py` resolves symbols only for `implementation_validated` rows (21/26 can cite stubs); `src/sweet/` has `SW302` literals but **zero `INV-*` tokens**; no `GENERATED` headers anywhere; ambient nondeterminism live (`client.mojo:325 monotonic_ms()`, `linux.mojo:170 clock_gettime`) while deterministic template exists only in harness.

| # | Rule | Enforcement / falsifier |
|---|---|---|
| 1 | No check without must-fail twin as persisted fixture `verification/mutations/<id>/` (diff+expected exit+violated invariant+CE marker), same coherent run; survivor/tool-error/timeout/missing-trace ⇒ inconclusive exit 2. | `gate.py` requires dir+ARCH-008 hash+both polarities. Falsifier: flip mutant constant ⇒ red for named invariant with trace, else harness invalid. (Kills vacuous `Publication`/`Timer.SkipDispatch`/`WF(Advance)` twins §24.) |
| 2 | One owner-namespaced ID binds code↔model↔invariant↔diagnostic at definition site (`// INV: sweet-memory/INV-M2 — symbol — model_checked(bound)`); bare `INV-M2`/`SW401` illegal; full row fields mandatory above `specified`. | Lint/CI every token resolves to exactly one generated row; symbol resolution all levels. Falsifier: second `INV-M2` row or AX-meaning `SW401` ⇒ red despite green tests. |
| 3 | Sans-I/O purity: `step(state,input)→(state',outputs,effects[])`; clock/entropy/EAGAIN/alloc-fail/park/PG-visibility are input fields; publish requires `CommitToken` from single commit point; fallible effects vs total finalizers different types. | Kernel import allowlist (no platform/clock/IO); `Publish`/`Release` constructors require token/RetireAction. Falsifier: spawn-fail after commit input ⇒ `committed_not_armed≡0`; tokenless publish fails compile/CE. (§17#2, §20#5.) |
| 4 | Evidence vocabulary typed: bare `proved/verified/zero-cost/exact/identical/timing-indistinguishable/<15ns/90%/hit 10µs` illegal without adjacent `EVIDENCE[level=…;bounds=…;states=…;cmd=…;sha=…]`; `[design]`/`[est.]` never SHALL/achieved; five levels never conflated (§10). | Regex lint src/docs; `summarize.py` refuses stronger word than artifacts support. Falsifier: `// proven <15ns` red; tagged green; downgrade artifact ⇒ red again. |
| 5 | Determinism as style: recorded seed (+scheduler/version identity — seed alone ≠ replay DBG-02.6); injected virtual clock only; specified iteration order (sorted/document/depth rank), raw `Dict` order banned observable; canonical sorted observables. | Ban wall-clock/unseeded imports in kernel+test; run twice compare trace SHA + once permuted order (order-fuzz); equal-time tie-breaks in trace. Falsifier: permute IDs ⇒ pre-fix trace changes, post-fix byte-identical (§17#1, §17#6). |
| 6 | Corpus/bounds content-addressed pins; claims quantified over pin only (“identical over corpus `<sha>` n=…”, never “behavior-identical”); bound reduction to pass timeout forbidden (original = inconclusive); corpus immutable (new = new dir+diff report §28#2). | ARCH-008 hash mismatch ⇒ exit 2; state counts parsed not hard-coded (`==147` §29); cache key incl. `lake-manifest.json`+tool SHAs, post-restore re-hash. Falsifier: flip corpus byte/bound ⇒ stale-red; 1-byte-split vs whole-token model ⇒ must mismatch. |
| 7 | No `sorry` equivalents: Lean axiom audit empty+complete; Mojo stub-ok/catch→success/fake-fallback (`DBG-I03`)/unadmitted idioms (`defer`/`InlineArray`/`cttz` on pinned build)/deny-dropping widenings banned; holes are typed values (`Unsupported`/`Indeterminate`/`Abort(Defect)`). | Exact `#print axioms` per goal; stub-ok lint; `SW201` unmapped-tag freeze; negative-compile fixtures must fail with *named* error (tool error ≠ rejection). Falsifier: widen-under-Not→`AlwaysAllow` SAT/red (§22#4); stub-bound proof fails resolution. |
| 8 | Provenance headers `// GENERATED by <tool>@<binary-sha> from <input-bag> — regen: <cmd>`; CI regen+diff, hand edit = failure; hand duplicates have no legal source file. | Header hash recompute; doctor tree-diff; generator mutation-tested (pilot must fail today on SW401/SW105, pass after regen §31#4). Falsifier: one generated byte edit ⇒ red, empty test diff. |
| 9 | Assumptions frozen+hashed, invalidate evidence on change (code/imports/assumptions/bounds/tools/flags/controls/mappings); parsed-field comparison not substring markers; per-action fairness replaces `WF_vars(Advance)`. | ARCH-008 full-input fingerprint; timeout/skip/stale ⇒ inconclusive; single-coherent-run refusal. Falsifier: SC→Relaxed touch with code unchanged ⇒ all dependent evidence stale-red though checks still pass. |
| 10 | **Keystone capsule-or-perish:** every cross-boundary value (view/`BodyLease`, snapshot, memo, idempotency claim, clock floor, `sample_rate`, handle, `arena_id`) is opaque epoch-sealed capsule `(owner, epoch/gen, store-birth)`, minted only by opener, valid only via `resolve(capsule,current)`; park/reset/recalibration/fallback/promotion/ambiguity **burns epoch** ⇒ stale fails closed by construction. One packing `(op:8\|gen:32\|slab:24)`, gen≠0, MAX⇒quarantine. Deployment identity joins capsule (startup attests tuple, mismatch fails closed §35). | Opaque types, no int constructor; freeze rejects stack-async + resolve-bypass; Z3 injectivity-unsat **and** wrap-sat pair; TLC burn mutants must CE. Falsifier: 60-line burn test (§27) + clock-poison + replay-after-burn companions. Deletes ancestor class (ABA/UAF, split-snapshot, stale-memo, replay-bypass, clock-poison, hydration-remint) — formalize the burn, not the integer. |


## 42. Style swarm: spec structure for `sweet-style` (Hy4 Flash)

Clean seam: `sweet-style` defines *what well-formed means + ratchet*; never architecture rules, semantic diagnostics, evidence classes, or linter tooling. It supplies rule payloads other owners' tools may consume.

| Concern | Owned here | Owned elsewhere (do not restate) |
|---|---|---|
| Canonical layout (`mojo format` sole truth), line width, whitespace/newline/encoding, import ordering/grouping | YES | — |
| Naming conventions, docstring/comment contract, TODO/FIXME hygiene | YES | — |
| Current-Mojo-vocabulary ratchet on new/amended lines only | YES | Grandfather clause fixed by `.greptile/rules.md:10` — cite |
| Style-rule content (violation, severity, remedy, baseline counts) | YES | Enforcement artifacts: `CONTRIBUTING.md:34,41,113`, `.coderabbit.yaml`, `.greptile/rules.md` |
| Handler→port/blocking/raw-alloc/borrow/failure-set/bound checks | NO | `sweet-static-analysis` ARCH-001..008 + SW301, `architecture.py`, `bounds.json` |
| Forbidden foreign libs / capability holds | NO | SW301/SW302 + `check.mojo` + debugging design |
| `lint.mojo` tool + AX-03/AX-04 semantics | NO | `sweet-agent-experience` AX-03/04 (task 4 rollout); `sweet-agent-tooling` gate.py |
| Diagnostic catalog / invariant registry / codemods / LS / replay / evals | NO | `sweet-agent-experience` catalog, registry, invariants.json |
| Evidence contract + semantics + mutations + proofs | NO | `formal-verification-methodology`, `sweet-verification` |
| Changed-path selection / replay commands / gap disclosure | NO | `sweet-agent-tooling` (all 3 reqs) |

Cross-spec requests before landing (SW registry has two owners): (1) `sweet-agent-experience` owns catalog (`DBG-I10`: every `SW\d{3}` token = exactly one row, partition SW100–599) — writing `SW601` before the row exists breaks CI scan. (2) `sweet-debugging` owns `.rodata DiagnosticCode` enum + comptime duplicate gate scoped SW100–599 (`design.md:275-286`, `DBG-I10:421`) — `SW6xx` sits outside it (`sweet explain` + duplicate protection blind). **Request:** reserve `SW600–SW699` for sweet-style (verified free: no SW6xx anywhere tracked; highest SW512), add partition row, widen gate to SW100–699. Do not edit either file from this spec; until granted draft as `STY-*` IDs with `[requested SW6xx]` placeholder, no bare SW tokens.

IDs: requirements `STY-01..STY-10` (no existing `STY-*` token — verified); invariants `INV-STY-1..7` owner-prefixed on purpose (bare `INV-S*`/`INV-1` repeat §33 collisions); diagnostics requested `SW600` format drift (formatter/CI), `SW601` whitespace/tabs/final-newline/CRLF (tripwire), `SW602` line budget (tripwire), `SW603` import grouping (tripwire→lint), `SW604` naming (lint/review), `SW605` deprecated spelling new line (ratchet), `SW606` identifier/catalog discipline (spec-link), `SW607` missing docstring/unbounded claim (review), `SW608` unowned TODO/FIXME (tripwire), `SW609` ratchet regression (freeze gate).

First 10 (EARS drafts): STY-01 canonical formatter baseline (`mojo format` sole truth for `src/tests/examples`; drift ⇒ SW600 + one reformat command; formatter idempotent INV-STY-1). STY-02 whitespace/encoding rejects trailing ws, tab indent (Mojo), missing final newline, CRLF ⇒ SW601. STY-03 line budget default 100 cols new/amended only, scoped exemption by directive, width changes only by disclosed bound review ⇒ SW602. STY-04 imports grouped stdlib→Sweet→test/example lexicographic (ordering only; permissibility is SW301) ⇒ SW603. STY-05 naming PascalCase types/traits, snake_case fns/locals, SCREAMING constants, vendor-exact only at wire ⇒ SW604. STY-06 vocabulary ratchet: reject 0.26 spellings (`borrowed,inout,^,StringSlice,InlineArray`) require 1.2.0 forms on new/amended lines; pre-existing = deferred audit never blocks (INV-STY-7) ⇒ SW605. STY-07 ID/catalog discipline blocks until catalog row exists, draft carries `[requested SW6xx]` (INV-STY-4) ⇒ SW606. STY-08 public docstring one-line contract+owner on new public decls; unbounded claims downgraded or evidence-linked ⇒ SW607. STY-09 markers need `OWNER:<id>` + follow-up task entry ⇒ SW608. STY-10 ratchet evidence: per-rule baseline/current/tier/promoting revision; count increase without reviewed bound/exemption ⇒ fail SW609 with observation+replay command, positive witness + failing control (INV-STY-2/6).

Enforcement taxonomy (one authoritative primary tier per rule, INV-STY-5; promotion removes looser blocking copy): T0 formatter (layout only, seconds, ~0 FP, compiler binary only); T1 CI grep tripwire (STY-02/03/04/05/09 single-line decidable; low cost, medium FP via aliases/literals/generated; runnable today under S1); T2 freeze-style gate (STY-10 counts/exemptions/catalog links; needs stable freeze APIs, held); T3 `lint.mojo` AST (STY-04/05/08; held, AX-03/04 owns tool); T4 review-only (`.coderabbit.yaml`/`.greptile`/PR checklist; narrative quality, zero build cost). T0 always on; T4 never blocks.

Phasing: Phase 0 measure (T1 report-only scanner, per-rule counts+digest+changed/whole split, negative fixture+positive witness per rule, issue §2 requests; runnable today zero Mojo API dependency). Phase 1 enforce (T0 hard gate; STY-02/03/05/09 blocking on changed lines only; SW600–609 rows once granted). Phase 2 tighten (T2+T3 S1-gated, remove allowlists, whole-tree, freeze count gate + AST rules; never promote rule with missing/inconclusive negative control INV-STY-6). Non-goals: no architecture/boundary/lifetime rules, no catalog/enum edits, no evidence classes, no autofix/codemod/LS implementation, no retroactive legacy enforcement, no config/CI edits inside spec, no perf claims, no re-spec of commits/PR checklist.

Chosen-ones sequencing lever: Phase 0 is the only phase executable today (lexical report-only scanner needs zero Mojo APIs; builds on existing `verification/tooling/`+`verification.yml` and starts accumulating the baseline that makes later enforcement measurable). Trap: SW600 free but outside DBG-I10's SW100–599 gate — requesting range without bound extension yields codes `sweet explain` cannot resolve (exact silent-namespace-drift class §7 fixed).


## 43. Style swarm: rules inventory (Hy4 Flash)

Exhaustive grep (1,763 raw hits) over specs, both AGENTS.md, mojo-syntax skill, tools, README/CONTRIBUTING/configs; `/tmp` probes on pinned Mojo 1.2.0 (2016d0cd). Legend: **T** tool-enforced, **P** prose-only, **C** contradicted elsewhere. 46 deduplicated rules; clusters:

- **Syntax hard errors (T):** every fn/method as `def` (`fn` = hard parse error, SKILL.md:96/42); removed-vocabulary replacements (`alias`→`comptime`, `let`→`var`, `borrowed`/`read`→`imm`, `inout`→`mut`, `owned`→`var`, `inout self`→`out self`, `@value`→`@fieldwise_init`, `Stringable`→`Writable`, `from collections/...`→`from std.*`, `s[i]`→`s[byte=i]`, `constrained()`→`comptime assert`, `DynamicVector`→`List`, `InlinedFixedVector`→`Array`, `UnsafePointer`→`Pointer`, `__del__`→`__deinit__` — probed: alias/read/@value/old imports hard-error); `var` required every declaration; `raises` required if raising; `Self.ParamName` in struct bodies; `std.` prefix, `std` reserved; `comptime assert` fn-bodies only; `len(String)` unsupported → `byte_length()/count_codepoints()`, `codepoint_slices()`.
- **Idiomatic (P):** scan diffs vs idiomatic-mojo before submit (compile ≠ bar); existing helpers (`ceildiv/align_up/divmod/vectorize/intrinsics`) over hand loops/asm; cast only at boundaries; inferable params omitted (`...` last); tuple coords over `IndexList`; `comptime` for compile-known, no unroll without benefit; delete `rebind` ( >1/fn red flag); immutable read-only data (`ImmPointer`, never widen to `mut`); TileTensor over raw ptrs; early-return/no-else-after-return/`clamp`; `match` over 2+ elif (comptime-match for params; guards don't count to exhaustiveness); `EnumLike` disguise structs; Optional via `or_else`/`if case`/`match`/`.value()`-only-if-guaranteed; `Allocation[T]` owning storage, `Pointer` needs origin; explicit numeric conversions for vars.
- **Naming/API (P):** no vendor/device class in generic APIs; acronyms capitalized (`TMem`); no builtin shadowing; descriptive over cryptic (`tA/tR` flagged); always `var`. `Optional[T]` over sentinels; one generic entry over `is_xyz()` sprawl; `StringSlice/Span/Iterable` params; never silently ignore arg per-target; thin `@inline(.always)` + `@inline(.never) _impl`. Query constants (`WARP_SIZE`) never hard-code 32/128; `comptime assert` assumptions; NaN/Inf + prime/tile-straddle tests; vendor gating only on measured regression with generic fallback.
- **Project (P, CONTRIBUTING primary):** handlers/transport/core separated, small fns, reuse `src/sweet/` first, smallest relevant Mojo verify set, correctness→perf→scope (AGENTS.md:27/61); deep modules + errors-out-of-existence `Outcome` (AGENTS:67, contradicted by CONTRIBUTING ROP — see below); `mojo format src/ tests/ examples/` required (CONTRIBUTING:30/113 — command exists, **not wired into CI/pixi**); docstrings all public APIs + examples (CONTRIBUTING:44); machine-readable doc comments → AX graph (server design:419, orm tasks:586); generated files edit-source-only (codemods:9); vector vocab normative in http3/ws/sse specs; SW301 FFI tripwire **T** (`check.mojo:18/111` — only deterministic gate in repo); CodeRabbit MD rules incl. "name conflicting paths, do not guess which wins" (.coderabbit:12, profile chill, markdownlint only); coverage >90% line/>85% branch aim (P); conventional commits `<type>(<scope>):` (P, no hook); metric naming `sweet_*`/`_total`/low-cardinality (P).

Contradictions flagged (10):

1. **`fn` vs `def`:** prose descriptive-vs-normative split; compiler hard-errors `fn`; specs' own examples still contain `fn` (`mojo-orm/design.md:256,1316`). Resolution recorded: `.kiro/specs/README.md:58` declares pre-1.2 examples pseudocode — new spec must not copy them.
2. **Version:** AGENTS "0.26.3+" vs CONTRIBUTING/pixi/installed 1.2.0 — 0.26.3 line stale, root of fn prose.
3. **`StringRef`:** CONTRIBUTING:195 recommends zero-copy StringRef; removed vocabulary forbids it (probe: unknown declaration). Direct contributor contradiction.
4. **`Result`/ROP vs `Outcome`:** CONTRIBUTING mandates ROP; README shows `Result[HttpResponse,Error]`; AGENTS mandates closed `Outcome[A,E]`; `core/result.mojo` still exists.
5. **`read` wording understates tool:** skill says deprecated+warns; compiler hard-errors "use 'imm'".
6. **`len(s)` fixit incomplete:** skill lists 2 fixes; compiler offers 4 (`byte_length`, `len(s.bytes())`, `len(s.codepoints())`, `len(s.graphemes())`), all hard error. Advice valid, incomplete.
7. **"No linting errors" but no linter:** CONTRIBUTING:114 claims gate; no ruff/ast-grep/lint task in pixi, no `.editorconfig`/ruff config, stale `.ruff_cache/` only. (Standing "assertive+ruff+ast-grep" coderabbit note describes a different repo's config — not citable.)
8. **Line length: only number is `mojo format` default 80** (in `--help`, inherited from Python Black). No prose budget anywhere. **Adopting 100 (§42 STY-03 draft) silently conflicts with documented format command — 80 is only defensible value unless spec also changes invocation.** Final spec must fix STY-03 to 80 or change format command.
9. **Headroom budgets:** H2 req "reserve 9 bytes" vs memory/SSE/client/H3 "128-byte slab" — same mechanism, two budgets; name 128 B slab / 9 B H2 consumption.
10. **`alias` grep false-positive:** keyword banned (parse error) but validator `port-matrix.md:53` legitimately discusses Pydantic `alias_generator` — grep tripwire must be token-aware.

Follow-ups: `check.mojo` sole deterministic gate; `mojo format` documented unwired — spec must not overclaim "format enforced"; CONTRIBUTING is primary style source (skip = incomplete inventory); `sweet/AGENTS.md` 4-line stub has no rules; global harness AGENTS excluded.

Top-10 promote verbatim: (1) def-only rule SKILL:96; (2) removed→replacement table SKILL:36; (3) var-required SKILL:72; (4) Self.ParamName SKILL:212; (5) naming §11 idiomatic:589; (6) hygiene §15 idiomatic:667 (`TODO(<ticket>)`, why-not-what comments, no agent notes by source, changelog=end state); (7) generated edit-source-only codemods:9 + zero-manual-edits AX req; (8) `mojo format --line-length 80` explicit (CONTRIBUTING:41+probe); (9) SW301 no-Foreign text check.mojo:111; (10) docstrings-all-public + machine-readable AX comments. Plus meta-rule: README:58 pseudocode declaration verbatim (only existing contradiction resolver).

Chosen-ones (agent): fn→def is ASAP-destruction consequence, not style: 0.26 fn implied lexical destruction of `owned` args (hence RAII-guard prose); 1.2 drops at last lexical mention, so fn-era guards free early — why operation-ir:166 mandates explicit `reset()/release()`. Removed vocabulary = keyword de-saturation (`read/borrowed→imm`, `inout→mut`, `owned→var` collapse to soft-keyword set + `out`/`deinit`; `var`/`ref` hard keywords, `imm/mut/out/deinit` soft — breaks naive regex linters; `alias` grep hits Pydantic field). 80-col default lives only in `--help` (Black inheritance): any other number in new spec is unenforceable until format invocation changes.


## 44. Style swarm: debt measurement (Hy4 Flash)

Scope: `src/sweet/**` 112 files/4,171 lines; `examples/**` 11/119; `tests/**` 23/614; `tools/**` 3/242; total 149 files/5,146 lines. `.kiro/specs/formal/replay/*.mojo` matched **0 files** (dir does not exist) — actual replay code is `sweet-agent-experience/experiments/replay.mojo` + `verification/replay/{http,queue,readiness,request}.mojo` (5 files, 171 lines, clean).

| Metric | Total | Worst offenders |
|---|---|---|
| Files >300 lines | **4** (3 src, 1 test) | `http/parser.mojo` 367; `client/client.mojo` 355; `client/pool.mojo` 322; `tests/test_http_client_foundation.mojo` 313. Files >500: **0**. |
| Lines >80 / >100 / >120 | **130/34 files · 49/20 · 19/11** | `client.mojo` 26/14/8; `pool.mojo` 15 (80); integration-enhancement test 11 (80) |
| `fn ` declarations | **0** (verified raw grep) | `def ` = 397 (343 src). Root AGENTS audit "still uses deprecated fn in many places" is **stale for this scope** — 220 repo-wide hits are `.pixi`/`.venv` Python stdlib. Deprecated vocab (`borrowed/inout/StringRef/UnsafePointer/DTypePointer/@value`) also **0**; 5 `alias` hits in `dns_wire.mojo` are a variable named `alias`, not keyword. |
| Tabs / TODO-FIXME-XXX-HACK / stub markers | **0 / 0 / 0** | — |
| Trailing whitespace | **59 lines / 3 files** | `test_http_client_foundation.mojo` 39; `client/types.mojo` 13; `client/pool.mojo` 7 — all blank lines with spaces |
| Single-line files | **91** (69 src, 6 examples, 16 tests) | 6 example `main.mojo` comment-only stubs; 69 src one-line stubs |
| Missing module docstring | **125 of 149** | only 24 files have `"""…"""`; 116 leading `#` comment only; 9 start with imports. All 23 tests + 10 examples lack one. |

Spec-markdown debt: `INV-M1` re-measured **79** in 54 req/design files (86 all specs, 102 incl docs; REVIEW logged 81 — drift from edits, collision undiminished; worst websocket/requirements 9, observability/design 7, sse 7 each); `INV-M8` 67 in req/design (REVIEW 68). SW registry: **57 unique codes, 0 duplicate rows** (confirms §38 rebuild) — **but 2 residual semantic conflicts**: `sweet-http2/design.md` §11.2 L288–289 redefines `SW303` ("invalid H2 config" vs catalog "module boundary violation") and `SW304` ("memory-ledger budget unavailable" vs catalog "unreachable/deprecated export"). `SW301/302`, `SW401–409` 3× each are same-meaning rewordings, not collisions. Naive ">1 row" scan yields 27 false positives (range labels `SW300–399`) — detector must check *meaning*, not row count.

Ratchet thresholds proposed (per-file **plus** global — global alone is gameable by concentrating violations in one file):
- **Hard-zero today (free):** `fn`=0, deprecated vocab=0, tabs=0, TODO/FIXME/stub=0, files>500=0, no new unqualified `INV-M1..M8`, registry dup SW rows=0.
- **Grandfathered ceilings (no-worse; new violations forbidden):** files>300 ≤4 (no new file >300); >120 chars ≤19 global/≤8 per-file; >100 ≤49/≤14; >80 ≤130/≤26; trailing WS ≤59/≤39 (recommend one-time strip then gate 0); single-line ≤91 (no new stubs); missing docstring ≤125 with new files must open `"""…"""` (84% lack one — cheapest high-impact ratchet).
- **Spec MD:** freeze `INV-M1` at 79, owner-bound IDs for new invariants; fix `SW303/SW304` in http2 design; CI "every `SW\d{3}` resolves to exactly one *meaning*".

Chosen-ones (agent): gate the zero set *now* — thresholds costing nothing and already satisfied cannot regress by accident; everything else ratchets per-file plus global.


## 45. Style swarm: toolchain truth (Ember)

Pinned Mojo 1.2.0 (2016d0cd), probes in `/tmp/opencode/styleprobe*/` (format + run), tree greps 146 `.mojo` files. Corrects §42 draft where probes falsify it; extends STY to 13.

**`mojo format` surface:** only `--line-length` (default **80**), `-q`, `--print-cache-dir`, `--help-hidden`. **No `--check`, no `--diff`, no stdin** (`--check` unrecognized; `-` parse error). Always rewrites in place, exit 123 on failure. CI drift gate must be copy-to-temp + format + diff/hash, or format-then-`git diff --exit-code`.

**Does normalize (probed):** tab→4-space, spacing (`var x=1`→`x = 1`, `[1, 2, 3]`, `x == 1`), trailing-ws strip, one-line if→block, `;`-split statements, 92-char sig wrap at 80 (one param/line, trailing comma; `-l 100/120` genuinely leaves it), nested-call cascade wrap, `#comment`→`# comment` re-indent, `pass #`→2 spaces, `...` expanded, blank-line discipline (≤2 top-level, 1 members, 2 after imports, single final newline, LF), struct spacing.

**Does NOT check (byte-identical, exit 0):** naming (`BadName`, `CamelCase` var, `min` shadow all pass), import order/grouping/prefix (sweet-before-std preserved; non-`std.` hard-error import preserved), unbreakable lines (120+ char comments, 144-char strings untouched even at `-l 120`; long docstring awkwardly re-wrapped mid-string), magic numbers, unused vars/imports (compiler warns, formatter silent), missing docstrings, TODO ownership.

**Formatter ≠ compiler (dangerous fork):** `fn` both fail (format parse / compiler removed-use-def); `read` param both fail hard (**compiler hard error, SKILL "warns with fixit" understated**); `alias`/`let` both fail; **`owned/borrowed/inout x` params: formatter exit 0 silently glues to `ownedx`/`borrowedx`/`inoutx`, compiler errors**; `inout/owned/borrowed self` both fail; **closure type `def(Int) raises Error thin -> String`: formatter cannot parse, compiler compiles+runs**; bare `x=5`: formatter unchanged, compiler errors (needs `var`); `imm/mut/ref/var/out/deinit` both fine. Tree impact: copy-format at 80 → **23 reformatted, 121 unchanged, 2 failed** — `server/http.mojo:11` + `server/tcp.mojo:9` (valid closure types formatter cannot parse). "mojo format sole truth" (STY-01) currently un-gateable for those files. At `-l 120` still rewrites 30 files (blank rules fire regardless) — width and drift independent axes.

**Tree reality (146 files):** `fn` decls **0**, `def` 396/50 files (AGENTS "fn in many places" + "0.26.3+" both stale; 364 `fn` hits live only in markdown fences). `comptime X=` 66/14 files; `mut self` 150, bare `(self)` 60, `out self` 56, `ref self` **0**, `deinit self` 3. Deprecated vocab all **0** except `__str__`×3 (`client/types.mojo:16,37,67` — dead without `Writable`; probe `print(P)` fails). Tabs 0, trailing-ws 59 lines/3 files, final-newline clean, blank≤2. Lines >80/>100/>120 = 128/48/18 (max `tools/check.mojo:122` 178). Naming strongest suit: structs 64/64 PascalCase, defs 321 snake + 68 dunder + 7 Pascal factories, vars 655/658 snake, 1 trait. Weak: 3 std-after-sweet imports, 14 files non-lexicographic; docstrings missing 341/385 decls (CONTRIBUTING:44 demands public docstrings); TODO/FIXME 0 (hygiene satisfied).

**Spec claims falsified on pin (re-probed):** `defer` (scheduler:94,359), `InlineArray` (22 hits auth/state/scheduler/validator/memory/guard — replacement `Array` has **no variadic init**, not drop-in), `cttz`/`count_trailing_zeros` (state/client/perf), `fn` in .md fences ×364 (history 196, orm 82, enhancement 69 — README:58 pseudocode rescue partial, orm/enhancement presented as live), `StringRef` (CONTRIBUTING:195 direct contradiction), `Stringable`/`__str__`-print/`@value`/`@register_passable` removed, `s[i]`/`s[a:b]`/`len(s)` hard errors **but `s[byte=0:3]`/`s[codepoint=0:3]` DO work** (SKILL "no slice syntax" falsified; compiler offers 4 length forms, SKILL lists 2), `from memory import`/`@parameter if`/`constrained()`/ctor literals hard errors, recursive-ADT-by-value + trait-by-value fail, `mojo test` nonexistent. **Corrections to §42 draft:** `^` transfer and `StringSlice` **compile fine — do NOT ban** (SKILL uses `move.data^` idiomatically); line default **80 not 100** (100 without invocation change = two truths). CONTRIBUTING format/lint claims falsified: command exists but no `--check`, unwired in CI (ci.yml empty; verification.yml runs proof suite not format) or pixi, 2 unformattable + 23 drifted, no linter config at all.

| ID | Rule (corrected) | Gate | Sev |
|---|---|---|---|
| STY-01 | Canonical layout = `mojo format -l 80`; drift = defect. Precondition: resolve 2 closure-type files first. | T0 temp-copy format + diff-empty; named reformat cmd | blocker (impossible today) |
| STY-02 | No trailing ws/tabs; one final newline; LF. | T0 + T1 grep changed lines | nit (~clean) |
| STY-03 | Line budget **80** (formatter default; §42 "100" conflicts — adopt 80 or change invocation). Exempt unbreakable strings/comments by directive; new/amended only. | T0 code + T1 `awk length>80` changed lines | nit legacy / blocker-ish new (free wrap) |
| STY-04 | Imports `std.*`→`sweet.*`→tests lexicographic (formatter does NOT sort). | T1 tripwire (manual/codemod fix) | nit |
| STY-05 | PascalCase types/traits, snake fns/locals, SCREAMING constants, no builtin shadowing. | T1 decl-line regex changed-only; review shadowing | nit |
| STY-06 | Vocabulary ratchet corrected: ban `fn,alias,let,inout,borrowed,owned(param),read(param),@value,@register_passable,Stringable,DynamicVector,InlinedFixedVector,MutUnsafePointer,from memory/sys/os, s[i]/len(s), __copyinit__/__del__`. **Do NOT ban `^`/`StringSlice`.** | T1 token-aware grep `.mojo` changed lines (`alias_generator` FP §43#10) + compile backstop | blocker |
| STY-07 | Receivers/lifecycle: `__init__(out self)`, `mut self`, `deinit self`, `__deinit__`, copy/move via `__init__(out self, *, copy/deinit move: Self)`; `var` every decl; `Self.Param`; `raises` before `->`. | Compile free + review | blocker |
| STY-08 | `Writable`/`write_to` for stringification; `__str__` alone ≠ printability (3 orphans tree). | Compile-if-printed; T1 grep | nit→blocker |
| STY-09 | Public decl one-line docstring contract+owner, changed/new only (baseline 341/385 missing). | T4 review now, T3 AST later; never retro-block | nit |
| STY-10 | TODO/FIXME/HACK require `OWNER:<id>`+follow-up ref. | T1 grep (tree 0) | nit |
| STY-11 | **Formatter-green ≠ compiles; gate = format-diff AND build/run.** Owned-glue + bare-assign format-clean/compile-fail; closures compile/format-fail. Persist negative fixtures (`ownedx`, bare-assign) as must-fail twins. | Format-diff + compile both, always | blocker |
| STY-12 | **Admitted-subset freeze for spec fences:** normative Mojo must probe-verify on pin; falsified idioms (`defer/InlineArray/cttz/StringRef/recursive-ADT/trait-by-value`) labelled pseudocode/S1-held at fence (README:58 made mechanical). | Extract ```mojo fences → compile-probe each at freeze; failures block promotion | blocker |
| STY-13 | **String discipline:** `s[byte=i]/[codepoint=i]/[byte=a:b]`, `byte_length()/count_codepoints()`, `codepoint_slices()`; never `s[i]`, `s[a:b]`, `len(s)`, `for c in s`. | Compile hard-error free | blocker |

Top-5 DX: (1) STY-11+01 compile-and-format gate temp-copy style (single biggest trap: either signal alone ships broken code or chases phantoms; fix 2 closure files first); (2) STY-06/07 vocabulary ratchet changed-lines (code already clean — ratchet stops specs re-teaching old dialect; never ban `^`/`StringSlice`); (3) STY-12 admitted-subset freeze (compiling fences converts pseudocode-trust into mechanical check); (4) STY-03 at 80; (5) STY-13+08 string/print surface (first errors every pretrained-model Mojo file makes; 3 dead `__str__`s waiting).

Chosen-ones (agent): formatter is parser-with-opinions, not compiler — grammar lags both directions (glues `owned x` as name-start; chokes on `thin`). On 1.2.0 formatted/compiles are independent variables; any spec naming one tool sole truth — or width 100 never invoked — manufactures drift that looks like contributor error but is spec error. Tells: number that matters (80) lives only in `--help`; keyword that matters (`def`) enforced by neither AGENTS nor CONTRIBUTING prose; two files blocking canonical gate block it *because they are correct*.


## 46. Style swarm: formatter probes (Hy4 Flash executor)

Full report: `/tmp/opencode/fmt-feas/FEASIBILITY-REPORT.md`; probes in `/tmp/opencode/fmt-feas/`; no tracked files touched (git status identical, 52 entries).

Headline: formatter is **mblack 0.2.dev2** (cache `~/.cache/mblack/0.2.dev2`). Exit 0 = success even when rewritten; 123 = parse/IO; 1 = bad arg. **No `--check`/`--dry-run`/`--diff`** — but **`mojo format -` reads stdin, prints formatted stdout** = usable check primitive (must test exit code AND diff stdout: on parse failure it echoes input unchanged with exit 123, so a `defer` file silently looks clean if only diffed). Config files ignored (`[tool.black] line-length=120` did nothing).

| Construct | Behavior |
|---|---|
| `fn` | Parse error 123, no rewrite to `def` |
| tabs consistent→4 spaces; mixed tabs/spaces→parse error 123; 2/8-space, trailing WS, ws-only blanks normalized/removed |
| 80 unchanged; 81 wrapped; 100/120 wrap **and actively unwrap** smaller-setting wraps (`dns.mojo` stable@80, rewritten@100/120) — `-l` is a *reflow target*, not a maximum: raising limit to reduce churn is backwards (80→23 files changed, 100→31, 120→27 of 143) |
| Long sigs/calls/bool chains: one param/line + trailing comma + parenthesized continuations |
| Long string literal: split into adjacent literals (compiles, build exit 0) — **corrects §45 "never wraps strings"** for literals (comments still never wrapped) |
| Long comments incl EOL: not wrapped, only 2 spaces before `#` |
| `match/case` preserved; docstrings not reflowed/moved (leading blanks removed); blanks collapsed in fns, 2 forced between top-level defs |
| Import ordering **not sorted**; CRLF/BOM/UTF-8 preserved byte-for-byte; final newline added; idempotent second run |
| `defer` both forms parse-error 123 (compiler also rejects unknown decl); `InlineArray` formats fine, compiler rejects — formatter≠compiler again |
| Pragmas `# fmt: off/on`, `# fmt: skip`, `# yapf: disable/enable` **honored**; unbalanced `off` silently suppresses to EOF exit 0 — single stray legacy comment can pass whole file unformatted |

Repo impact (143 files): `-l 80`→23 reformatted/118 unchanged/**2 parse failures**; `-l 100`→31/110/2; `-l 120`→27/114/2. Both failures = committed defects: stray `thin` token `server/tcp.mojo:9`, `server/http.mojo:11` (`raises Error thin ->`); `raises Error ->` formats fine. **Whole-tree format cannot go green until those fixed.** Measurements (4,770 lines): median 31, p90 60, p95 73, p99 98; 2.43% >80 (0.92% >100, 0.31% >120). **Pin `-l 80` explicitly**: default, fits p95, fewest rewrites; higher values rewrap rather than permit.

Validated CI check (stdin primitive): loop `pixi run mojo format --quiet --line-length=80 - < "$f" > "$tmp"`; rc≠0 ⇒ FORMAT-ERROR; `cmp -s` temp vs file (not `$(...)`, preserves trailing newlines) ⇒ NOT-FORMATTED. Fix cmd: `pixi run mojo format --line-length=80 src/ tests/ examples/`.

Blind spots needing lint (not formatter): import ordering; long comments; docstring presence/content; named `fn`→`def` diagnostic vs generic parse failure; pragma balance/ban; semantic validity (`InlineArray`, bogus imports — only `mojo build` catches); ws inside strings; pre-flight syntax lint so `thin` corruptions fail with file/line not bare 123.

Chosen-ones (agent): (1) `-l` reflow-target trap above; (2) stdin check must test exit AND diff or defer-files pass clean; (3) `# yapf: disable` honored — legacy comment = whole-file format bypass.
