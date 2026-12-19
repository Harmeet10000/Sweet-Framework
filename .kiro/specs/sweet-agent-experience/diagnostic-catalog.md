# Diagnostic catalog v1 (Canonical Registry — `DBG-I10`)

[Architectural review](requirements.md#architectural-review)

Stable IDs belong to the rule. Wording and location may evolve. Every `SW\d{3}` token across `.kiro/specs/` MUST resolve to **exactly one** row below (enforced by `DBG-I10` and CI scan). The producer emits one record reused by JSON, terminal (`rustc`/`miette` format), and editor.

## Authoritative Namespace Partition (`SW101–SW699`)

| Range | Owner | Scope |
|---|---|---|
| `SW101–SW199` | `sweet-api-framework` (`operation-ir.md`) | Provider DAG, capability projection, lifetimes & `ParkSafe` |
| `SW201–SW299` | `sweet-api-framework` & `sweet-validator` | Route/error exhaustiveness, schema/regex/settings/projection freeze rules |
| `SW301–SW399` | `sweet-api-framework` (N1), `sweet-http-client`, `sweet-state`, `sweet-http2` | Pure-Mojo N1/S1 capability holds, H2 admission/config, outbound client errors, state bounds |
| `SW401–SW449` | `sweet-debugging` (Nasser detectors) | Production runtime diagnostic detectors |
| `SW451–SW499` | `sweet-agent-experience` | Offline AX snapshot, impact, and codemod diagnostics |
| `SW501–SW599` | `sweet-debugging`, `sweet-auth` | Stale completions, replay/verification evidence, auth & authorization contracts |
| `SW600–SW699` | `sweet-style` | Canonical `mojo format -l 80` layout, Mojo 1.3 vocabulary ratchet, and style baselines |

## Complete Canonical Rule Table

| Code | Owner | Condition | First useful action |
|---|---|---|---|
| `SW101` | `operation-ir` | Missing required port | Show shortest missing path; choose a provider at the composition root |
| `SW102` | `operation-ir` | Provider cycle | Show the closed cycle and the edge to separate |
| `SW103` | `operation-ir` | Multiple providers | List viable candidates and explicit override scopes |
| `SW104` | `operation-ir` | Lifetime or borrowed-view escape | Show both owners and required transfer or shorter scope |
| `SW105` | `operation-ir` | Undeclared capability / stage reads later or ambient port | Declare port in `required_ports` or reorder stage after producer |
| `SW106` | `operation-ir` | Non-`ParkSafe` continuation (`Span`/`Pointer`/`RequestView` across park) | Replace borrowed view with owned scalar/handle before parking |
| `SW201` | `operation-ir` | Declared failure tag lacks public wire mapping | Name originating stage and add a route/subtree/global mapper |
| `SW202` | `operation-ir` | Implementation returns undeclared failure | Link result declaration and incompatible branch |
| `SW203` | `operation-ir` | Duplicate route shape, capture name, or operation ID | Link both declarations and normalized route key |
| `SW204` | `operation-ir` | Unconsumed `Outcome[A, E]` or `Abort`-erasing helper | Route through framework `consume_or_report()` carrier or handle all 3 exits |
| `SW205` | `operation-ir` | Non-constant-time `==` or raw projection on `Secret[T]` | Use `ct_eq` and keep `@secret` out of logs/errors/wire |
| `SW206` | `operation-ir` | `Standalone` subtree strips inherited security guard without `public_unauthenticated=True` | Restore inherited guard or mark route explicitly `PublicRoute` |
| `SW207` | `operation-ir` | Unsound `read_only_projection` (Direct-to-Wire PG→JSON) | Bind 1:1 non-`@secret` `Exact Mirror` columns under `READ ONLY` post-auth |
| `SW208` | `operation-ir` | Replay gate fails for retry, hedge, early data or body | Disable the policy or supply a replayable input and meet [RES-05](../sweet-resilience/requirements.md). A deduplication contract alone can authorize only sequential retry. |
| `SW209` | `operation-ir` | `max_head_bytes > 65,535` or radix node count `> 65,535` | Lower head budget or split router table within `UInt16` span bounds |
| `SW210` | `operation-ir` | Parked continuation exceeds `256 B` `PendingSlot` without `BudgetedPark` | Shrink continuation state or declare explicit `BudgetedPark(blocks)` |
| `SW211` | `sweet-validator` | Non-linear PCRE backtracking regex (`pattern`) | Rewrite using Thompson-NFA linear regex + field `after` predicate |
| `SW212` | `sweet-validator` | Ambiguous `env_nested_delimiter` (`__`) vs field name | Add explicit `validation_alias` or change delimiter |
| `SW213` | `sweet-validator` | Duplicate JSON/alias key or schema field-count overflow (`> 4096`) | Reject duplicate wire keys (`422`); keep structs `<= 4096` fields |
| `SW214` | `sweet-validator` | Unbounded `extra="allow"` or impure/secret memoization | Cap `extra` keys/bytes; disable memoization on `@secret`/context-dependent schemas |
| `SW215` | `operation-ir` | Published history missing or wire contract incompatible within the supported window | Identify lineage, direction and field. Restore compatibility or dual-publish a new major until retirement. |
| `SW301` | `native-migration` | Forbidden foreign/C dependency under N1 | Show introducing import, link input, loader, or subprocess |
| `SW302` | `native-migration` | Unsupported or S1/N1-held capability | Show target, feature, and missing admission evidence |
| `SW303` | `operation-ir` | Module boundary violation (unauthorized internal import) | Show import path, owner, and allowed public port |
| `SW304` | `operation-ir` | Unreachable or deprecated export / dead state | Warn with reachability scope; confirm before removal |
| `SW305` | `sweet-http2` | Invalid or internally inconsistent HTTP/2 configuration | Identify conflicting `SETTINGS`/window limit before opening listener |
| `SW306` | `sweet-http2` | Memory-ledger reservation or H2 stream-admission budget unavailable | Refuse/pause stream before allocation and expose exhausted budget |
| `SW310` | `sweet-http-client` | Invalid client config/request or sync-on-reactor self-deadlock | Fix config bounds or use async client interface inside worker core |
| `SW311` | `sweet-http-client` | `PoolBusy` (origin pool / waiter cap saturated) | Shed load, tune `max_connections_per_origin`, or inspect upstream latency |
| `SW312` | `sweet-http-client` | `DnsResolutionFailed` | Inspect resolver config, `rcode`, and DNS timeout |
| `SW313` | `sweet-http-client` | `ConnectFailed` | Check upstream reachability and `connect_timeout_ms` |
| `SW314` | `sweet-http-client` | `TlsHandshakeFailed` | Check peer certificate, hostname, ALPN, and trust roots |
| `SW315` | `sweet-http-client` | `DeadlineExceeded` (stage or total deadline) | Inspect phase timing on `WideEvent` and parent `abs_deadline` |
| `SW316` | `sweet-http-client` | `ProtocolViolation` (malformed HTTP framing/trailers) | Destroy/rekey connection; inspect upstream RFC 9112 compliance |
| `SW317` | `sweet-http-client` | `PipelineDesync` | Destroy/rekey pipelined connection; fail sent slots as uncertain |
| `SW318` | `sweet-http-client` | `BodyLimitExceeded` (`max_response_body_bytes`) | Raise finite budget or switch to streaming `BodyLease` |
| `SW319` | `sweet-http-client` | `DecompressionBomb` (`max_encoding_layers` / `max_decompressed_bytes`) | Abort stream immediately; inspect untrusted upstream |
| `SW320` | `sweet-http-client` | `RedirectLoop` or blocked `https -> http` downgrade | Cap hops and fix upstream redirect scheme |
| `SW321` | `sweet-http-client` | `CircuitOpen` | Fast-fail until cooldown expires; check upstream health |
| `SW322` | `sweet-http-client` | `UpstreamStatus` (non-2xx mapped status) | Inspect upstream status and declared retry/error mapping |
| `SW323` | `sweet-http-client` | `EgressPolicyDenied` (SSRF / private / IMDS / IPv4-in-IPv6 blocked) | Verify target IP or explicitly configure `AllowInternal(cidr_allowlist)` |
| `SW324` | `sweet-http-client` | `ProxyConnectViolation` (smuggled pre-TLS bytes or credential bleed) | Inspect proxy RFC 9110 §9.3.6 compliance and proxy config |
| `SW401` | `sweet-debugging` | Ephemeral-port / `TIME_WAIT` saturation detector | Inspect outbound churn, idle timeout, and `ip_local_port_range` |
| `SW402` | `sweet-debugging` | Zombie idle keep-alive TCP connection detector | Align `idle_connection_timeout_ms` below upstream LB timeout |
| `SW403` | `sweet-debugging` | HTTP/2 flow-control window starvation detector | Inspect BDP window (`4–16 MiB`) and slow consumer backpressure |
| `SW404` | `sweet-debugging` | Long-running DB transaction / portal bloat detector | Shorten tx scope; never park on outbound HTTP inside a DB tx |
| `SW405` | `sweet-debugging` | `SELECT *` vs `Exact Mirror` column waste detector | Project only declared schema columns |
| `SW406` | `sweet-debugging` | Unsafe runtime replay, including loss of deduplication coverage | Stop replay, resolve uncertain effects and check RES-05 and RES-03-G |
| `SW407` | `sweet-debugging` | Sticky worker skew / accept imbalance detector | Enable RSS/eBPF steering or Accept Balancer |
| `SW408` | `sweet-debugging` | 40 ms delayed-ACK / Nagle stall signature detector | Ensure `TCP_NODELAY` and coalesced single-`writev` frames |
| `SW409` | `sweet-debugging` | Reactor core stall (`> 500 µs` tick) detector | Move CPU work off-core; inspect `FlightRecorder` slice |
| `SW410` | `sweet-debugging` | Local or ancestor quota pressure coincides with tail growth | Inspect aligned throttle and PSI deltas and run a controlled comparison |
| `SW411` | `sweet-debugging` | Producer cost or sink backlog exceeds its budget | Separate producer time from sink lag and isolate one telemetry setting |
| `SW451` | `sweet-agent-experience` | AX snapshot or semantic edit revision is stale *(relocated from SW401)* | Rebuild/refresh from specified revision and preview again |
| `SW452` | `sweet-agent-experience` | AX change-impact graph incomplete *(relocated from SW402)* | Widen to safe verification suite and identify unknown edge |
| `SW453` | `sweet-agent-experience` | Ambiguous or unsupported semantic edit *(relocated from SW403)* | Leave files intact and return candidate declarations |
| `SW501` | `sweet-debugging` | Stale completion delivery (generation/epoch mismatch) | Inspect operation, waiter generation, and original resource owner |
| `SW502` | `sweet-debugging` | Trace/bundle incomplete, unsupported, or corrupt | Reject replay; identify first invalid record without exposing payload |
| `SW503` | `sweet-debugging` | Verification lacks matching evidence | Re-run the named check on current inputs |
| `SW504` | `sweet-auth` | Weak or invalid cryptographic key, algorithm, or KDF configuration | Enforce `>= 32 B` secrets, RSA `2048..4096`, disjoint verifiers, and non-SHA1 KDF |
| `SW505` | `sweet-auth` | Unsafe cookie, CSRF, or credentialed stream-upgrade transport policy | Require `__Host-`/`Secure`/`HttpOnly`/`SameSite` and CSRF/origin/ticket proof |
| `SW506` | `sweet-auth` | Invalid OIDC, JWKS, or multi-tenant issuer pinning configuration | Require `HTTPS` prod URLs, `audience`, and pinned external `tenant_id` |
| `SW507` | `sweet-auth` | Unauthenticated route under `AuthPolicy.Strict` or role/scope bitset overflow | Declare auth extractor or `PublicRoute`; keep roles `<= 128` and scopes `<= 256` |
| `SW510` | `sweet-auth` | Missing or invalid `AuthzContract` / `AuthzScope` or sensitive-field action | Name operation, resource type, `ObjectCheck`/`CreateCheck`/`ListFilter`, and canonical binding |
| `SW511` | `sweet-auth` | Invalid authorization policy reference or unstratified negative cycle | Show unknown action/resource/relation/subject/field or `Difference`/`Not` cycle |
| `SW512` | `sweet-auth` | Unsound authorization filter plan or `Superset` + `read_only_projection` | Show missing `FieldCatalog` entry, NULL mismatch, or unbounded post-check; fail closed |
| `SW600` | `sweet-style` | Canonical `mojo format --line-length=80` layout drift | Run `pixi run mojo format --line-length=80 <path>` |
| `SW601` | `sweet-style` | Trailing whitespace, tab indentation, missing final newline, or CRLF | Normalize whitespace, LF endings, and final newline |
| `SW602` | `sweet-style` | Line budget (`80` columns) exceeded on new/amended line | Wrap expression/comment within 80 columns or add scoped exemption |
| `SW603` | `sweet-style` | Import grouping or lexicographic order violation | Order `std.*` -> `sweet.*` -> test/example imports lexicographically |
| `SW604` | `sweet-style` | Naming convention violation or builtin shadowing | Use `PascalCase` types, `snake_case` fns/vars, `SCREAMING_SNAKE_CASE` constants |
| `SW605` | `sweet-style` | Spelling rejected by the locked compiler on a new or amended line | Apply [STY-06](../sweet-style/requirements.md), e.g. replace removed `String.isspace()` with `is_ascii_whitespace()` for ASCII input |
| `SW606` | `sweet-style` | Uncatalogued or colliding `SW*` / `INV-*` identifier in spec/code | Register unique owner-prefixed ID in canonical catalog first |
| `SW607` | `sweet-style` | Missing public one-line contract docstring or unquantified claim | Add one-line contract+owner docstring and explicit evidence bound |
| `SW608` | `sweet-style` | Unowned `TODO`/`FIXME`/`XXX` marker | Attach `OWNER:<id>` and follow-up task reference |
| `SW609` | `sweet-style` | Style ratchet count regression above recorded per-file/global baseline | Fix introduced violations or submit reviewed bound disclosure + control |

Sort by severity, stable operation, normalized path, range, and code. Coalesce duplicate root causes with related locations. Use redacted type facts in place of raw input values. Retire codes only with a documented replacement.
