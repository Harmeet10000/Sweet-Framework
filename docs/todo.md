# TODO List

## DECISIONS MADE (2026-05-31)

✅ 1. rename it to Sweet from Axiom - DONE
✅ 2. V1: Use libuv (epoll/kqueue fallback), V2: Add Seastar
✅ 3. V1: Use libuv via FFI, V2: Migrate to Mojo native async + Seastar
✅ 4. V1: Scalar implementations, V2: Add SIMD + MLIR optimizations
✅ 5. See implementation-roadmap.md for detailed plan

## ACTIVE TODO (V1.0 - Current Week)

### Week 1: Environment Setup ✅ COMPLETE
- [x] Install Mojo compiler (latest stable)
- [x] Install C libraries (libuv, llhttp, yyjson, liburing, c-ares)
- [x] Set up project structure
- [x] Create FFI wrappers
- [x] Create test files
- [x] Documentation

## EXPANDED SCOPE — FORMAL-METHODS-DRIVEN SIMPLIFICATION (target: 100x faster)

**Rationale (Flare as reference).** A Mojo networking/API framework has four layers where formal methods pay: protocol state machines and codecs (Lean 4 — prove RFC conformance, rule out invalid transitions and abstract buffer overruns), concurrency and reactor design (TLA+/PlusCal — TLC finds interleaving bugs tests never hit), higher-level API semantics (request lifecycle, router/middleware composition, streaming, error handling — "every request eventually gets a response or clean cancellation"), and ownership/lifetime contracts (Lean, especially at FFI boundaries). Start with small TLA+/PlusCal models for the concurrent core, Lean for protocol codecs, implement in Mojo only after the design stabilises, then validate real traces against the model. Formal methods will not write high-performance Mojo or a complete FastAPI-style surface; they buy confidence in the hardest parts. The investment pays under high load and reliability requirements.

### Three headline goals

- [ ] **Delete half the codebase without breaking anything** — every deletion must be covered by an invariant or property test that survives it.
- [ ] **Turn every bug we've ever fixed into a property test** — no bugfix closes until a regression property exists; `git log --oneline --grep=fix` is the source list.
- [ ] **Find all implicit invariants, formally prove them or find counterexamples** — then turn every invariant into a property test; an invariant that is neither proved nor tested stays explicitly open with its counterexample.

### Where each tool applies here

- **Lean 4**: llhttp-facing HTTP/1.1 parser contract, header/body/path/query limits, WebSocket framing, future HPACK/QPACK, QUIC and TLS handshakes. Model the state machine, prove the RFC property, keep the proof next to the design.
- **TLA+/PlusCal**: thread-per-core reactor, task queue, connection lifecycle, cancellation, graceful drain, SO_REUSEPORT accept path. Check: no two workers own one connection; cancellation always respected; no lost requests or double responses; graceful drain terminates; no starvation under load.
- **Property tests**: request lifecycle, middleware ordering, router/extractor contracts, cache invalidation, error paths, every historical bug, and every invariant in the register — the executable bridge between the proved model and the Mojo code.
- **Trace validation**: after implementation, check real execution traces are allowed by the TLA+ model. Re-run models whenever concurrency or protocol handling changes.

### Invariants → property tests (default rule)

- Every invariant gets a property test. The proof covers all states of the model; the property test samples the implementation and catches drift from that model.
- Generators are derived from the invariant's domain, never from the implementation's output. Shrinking enabled, seed recorded, failing case reproducible.
- A property is not done until it fails on at least one known bad implementation or historical bug — otherwise it may be tautological.
- Proof alone is enough only for invariants enforced by Mojo's type/ownership system or compile-time constants; add a property anyway if the contract crosses an FFI boundary.
- Invariants that cannot be fuzzed cheaply (kernel states, resource exhaustion) get a debug-build assertion plus a model-checking result, and are marked as such in the register.

### Workflow

1. Write the smallest model for the subsystem before touching Mojo.
2. Run TLC or the Lean checker; fix the design on counterexample, not the code.
3. Make the minimal Mojo change and delete the code it replaces.
4. Add the property test that would have caught the original bug or enforced the invariant.
5. Delete until the properties still pass — deletion is the performance lever: every removed branch, allocation, and indirect call is hot-path headroom toward the 100x target.
6. Benchmark against a recorded baseline (`wrk -t4 -c100 -d30s http://localhost:8000/`), recording throughput and p50/p99. 100x is a target to measure, not a claim.

### Scope map to existing deferred items

- item 12 (edge cases / where things fail) → customer edge categories plus counterexample search
- items 26–33 (standard library, security) → prove security invariants before widening the surface
- item 43 (zero-cost FFI) → prove ownership/lifetime contracts at each FFI boundary first
- item 77 (SO_REUSEPORT) → TLA+ model of the accept path before implementation
- items 34–39 (MLIR preemption / reductions / scheduling) → model scheduling invariants before injecting passes

### Definition of done

- [ ] Half the current LOC removed, all property tests green
- [ ] Every historical fix has a named property test
- [ ] Invariant register: each invariant proved, tested, or explicitly open with a counterexample
- [ ] Every invariant in the register has a property test with recorded generators and seeds (or an explicit reason it cannot be fuzzed)
- [ ] Baseline vs current benchmark recorded, 100x status stated honestly

## DEFERRED TO LATER VERSIONS

4. add future support for pattern matching when it comes to mojo (V2+)
5. middlewares and plugins should be separate(research first), also search how deugging should be done for async task(make a clean hexgonal like interface if possible)
6. see the implementation of SeaStar/Glommio/tokio-uring in the plan and check if it works with proposed plan of Task_Queue implementation of single and multicore, RLIMIT_MEMLOCK ≥ 512 KiB (for io_uring), tokio vs Node.js event loop/uvloop
7. check if photon(logger) and http client is in plan or not
8. add plan for WebSockets & SSE, also check for UDP(research with gemini first)
9. add complete support for Auth and OAuth inpired from on in Agent_saul and use paseto tokens
10. what things so i need to keep i mind for proper use of SeaStar and efficiently squeesing the performance without crashes, any kind of thrashing(GC), memory burst, how threads model work if make more threads internally in the server
11. evaluate seastar and Glommio and others
12. analyse where are the edges cases of all these things lie and where they fail
13. check how big companies like Modal, Modular etc and small/mid comapnies need to scale AI offerings with mojo and how can this framework align with there goals
14. make a complete list if security concerns that that should be included in Design before implementation
15. carefully analyse platformatic's watt and new features in Linux Kernel for other optimisations
16. check if Returns package is properly adopted
17. SIMDJSON, apscheduler, seaStar, celery, faststream, tenacity, all major plugins of fastify, FastAPI and others needs to be ported or reused check
18. OpenAPI Docs should have a modern look along with the old one
19. FastAPI depends needs to be same here too
20. check what developer ergonomics from Echo, FastAPI, spring Boot, laravel, rails, ruby, effectTS, Nest, .NET
21. also think about this working in cross platform like windows, macOS
22. check for feasibility of this with implementation from popular frameworks
  - Enforce max header size (8KB)
  - Enforce max body size (10MB, configurable)
  - Enforce max path length (2KB)
  - Enforce max query string length (4KB)
  - Enforce max header count (100)
23. verify of all the metaprogramming features used
24. should i have a ctx object like in koa and go framwworks and have all the things available in it
25. from the orginal plan check whether all the hacks where inlcuded in the design or not
26. make a standard library inspired from go, python, rust, Effect.ts
27. One plugin could take down the entire app, while plugins can work, they require way more engineering effort to get the second sarchitecture right. They will cause endless support woes and costs and in the end not even cover all of the features that your customers want. so understand what makes a good plugin arch from fastify, salesforce, retools
28. also implement RPC with Proto-Bufs and JSON-RPC
29. plan and add receive side scaling (RSS), NUMA Topologies, SO_INCOMING_CPU
30. add grouping of routes, add opinionated folder structure
31. do i need a Global Error handler? will it need diff error as values, if yes which ones? add APIFeatures for standard pagination, cursor, limit, sort. 
32. what makes a framework and library
33. use appropriate design patterns like Context Object pattern and others as necessary
34. use MLIR to emit Coroutines so to bypass OS context switches entirely.
34, see what is index and arith dialects which are hardware agnostic for writing code.
35.  use MLIR to solve the "Abstraction Penalty." In the BEAM, if you want to use AVX-512 instructions, you have to write a NIF, which breaks your portability. In MLIR, you use the vector dialect. The vector dialect is the ultimate "hack": it represents virtual vectors of arbitrary size. During the lowering phase, the MLIR vector-to-llvm pass detects if the CPU supports AVX-512, NEON, or SVE and generates the specific machine instructions. You get the portability of a VM with the bare-metal performance of hand-tuned assembly.
36.  The BEAM is stable because it handles preemption and fault isolation (Let It Crash) at the VM level. In Mojo, you are working on bare metal, so you have to build these guards yourself.
Preemption via MLIR: Standard Mojo async is cooperative (like Python or Rust), meaning a "greedy" function can block the thread. To get BEAM-like preemption, you can use an MLIR transformation pass to inject check-points into your code loops.
Reliability (Isolation): BEAM processes share nothing. In Mojo, you can achieve this by using the Memory and Pointer APIs to ensure that "Tasks" (Mojo's version of processes) operate in strictly partitioned memory segments, essentially building a "Software-Defined Sandbox."
37.  Yes, and it is a powerful combination. Seastar is a C++ framework designed for "shared-nothing" high-performance asynchronous tasks (used in ScyllaDB). Since Mojo has top-tier C++ Interop, you can use Seastar as your underlying "Engine."
The Strategy: Use Seastar to manage the Core-per-Thread architecture and high-performance I/O (using io_uring), while using Mojo/MLIR to write your actual business logic (like legal document parsing).
The Integration: You would import the Seastar headers into Mojo. Since Seastar relies heavily on C++ Futures, you would write a small Mojo wrapper that translates seastar::future into Mojo’s async tasks.
38.  No. Rewriting the BEAM in Mojo would be a massive, redundant undertaking. Instead, you should port the abstractions.  BEAM Concept     Mojo/MLIR Equivalent
Process          asyncrt.Task (Isolated via MLIR Dialects)
Scheduler        Seastar's Core-per-core Reactor
Preemption       Loop Instrumentation (The "Hack")
Distribution     Mojo's built-in support for cross-node GPU/CPU clusters 
39.  The Hidden Layer: To truly mimic the BEAM’s stability look into MLIR's Control Flow (cf) dialect.
The BEAM's "Reduction Counter" works by counting function calls. You can replicate this by writing a custom MLIR Pass that targets cf.br (branch) and cf.cond_br (conditional branch) operations. For every branch, you decrement a register-based counter. If it hits zero, the pass forces a yield to the Seastar reactor.
This is how the "chosen ones" achieve hard preemption without an OS kernel. By doing this at the MLIR level, you get the performance of C++ but the "unkillable" nature of Erlang. If a massive OCR task on a complex legal brief starts hogging the CPU, your MLIR-injected counter will pause it every 4000 "reductions," keeping the rest of your IDE perfectly responsive. This is something the JVM simply cannot do because its bytecode is sealed away from this level of manipulation.
40.   will it run on diff CPU archs maybe due to LLVM?
41. should be flexible enough like FastAPI/express while also supporting framework like rules and battery included approach
42. add SO_REUSEPORT and others for better performace, Utilizing SO_REUSEPORT and Mojo's concurrency primitives to create a lock-free, thread-per-core listener architecture.
43. does mojo offers 0 cost FFIs? and how good is the support for C, C++, Rust
44. how will SO_REUSEPORT incorporate with Seastar 
45. add a script like the ones in bunx which sets up/scaafolds a project.


Kiro’s big differentiator is its "Requirements Analysis" feature, which uses formal logic solvers to catch contradictions in your code before it prints.
What are specs?
Specs or specifications are structured artifacts that formalize the development process for features and bug fixes in your application. They provide a systematic approach to transform high-level ideas into detailed implementation plans with clear tracking and accountability.

With Kiro's specs, you can:

Break down requirements into user stories with acceptance criteria
Build design docs with sequence diagrams and architecture plans
Track implementation progress across discrete tasks
Collaborate effectively between product and engineering teams
Core Structure
Every spec generates three key files that form the foundation of your specification:

requirements.md (or bugfix.md) - Captures user stories, acceptance criteria, or bug analysis in structured notation
design.md - Documents technical architecture, sequence diagrams, and implementation considerations
tasks.md - Provides a detailed implementation plan with discrete, trackable tasks
Idea for feature 'foo'

Open spec session in chat

Click '+' in spec pane

.kiro/specs/foo

requirements.md / bugfix.md

design.md

tasks.md

Three-Phase Workflow
All specs follow a three-phase workflow that transforms your idea into executable implementation:

Requirements or Bug Analysis - Define what needs to be built or fixed

Feature Specs: User stories and acceptance criteria in requirements.md
Bugfix Specs: Bug analysis with current/expected/unchanged behavior in bugfix.md
Design - Create technical architecture and implementation approach in design.md

System architecture and component design
Sequence diagrams and data flow
Error handling and testing strategy
Tasks - Generate discrete, executable implementation tasks in tasks.md

Trackable tasks with clear outcomes
Real-time status updates as you implement
Run tasks individually or all at once
Task Execution
Kiro provides a task execution interface for tasks.md files that displays real-time status updates. Tasks are updated as in-progress or completed, allowing you to efficiently track implementation progress and maintain an up-to-date view of your development status.


Running tasks in parallel
When you click Run all Tasks on a spec, Kiro analyzes your task list, figures out which tasks depend on each other, and runs independent tasks concurrently. For most feature specs, this cuts execution time significantly without any setup.

Kiro builds a dependency graph of the tasks in your tasks.md and groups independent tasks into waves:

Wave 1 — all tasks with no dependencies. These run concurrently.
Wave 2 — all tasks whose dependencies were satisfied by Wave 1. These run concurrently.
Wave N — continues until all tasks are complete.
Waves execute sequentially; tasks within a wave execute concurrently.

Types of Specs
Kiro supports two types of specs to match your development needs:

Feature Specs
For building new features and capabilities in your application. Feature Specs guide you through requirements gathering, technical design, and implementation planning with two workflow variants: Requirements-First and Design-First. For well-understood features, you can also use Quick Plan to auto-generate all three artifacts without approval gates.

Learn more about Feature Specs →

Bugfix Specs
For systematically diagnosing and fixing bugs with surgical precision while preventing regressions. Bugfix Specs help you identify root causes, design fixes, and validate that nothing else breaks.

While open-source tools like **GitHub Spec Kit** and community frameworks like **k-sdd** successfully replicate the *workflow* of Spec-Driven Development (SDD) (the structural handoff of `requirements.md` $\$rightarrow `design.md` $\$rightarrow `tasks.md`), **Amazon Kiro** maintains a massive architectural edge.

The primary differences lie in **where the intelligence lives** and **how correctness is verified**. Open-source frameworks act as thin orchestration scripts around a text editor, whereas Kiro is a fundamentally re-engineered development environment.

---

## 1. What Differentiates Kiro from OpenSource Alternatives

The key differences across the SDD lifecycle are organized below:

| Feature Layer | GitHub Spec Kit / Open-Source Frameworks | Amazon Kiro |
| --- | --- | --- |
| **Verification Strategy** | **Syntax Checking & Unit Tests:** Relies on basic code execution or standard unit tests written by the user (or the LLM). | **Mathematical Invariant & Property-Based Testing:** Automatically analyzes the design for logical contradictions and generates fuzz/property tests. |
| **Architecture Execution** | **Sequential Automation:** Spawns a linear chain of command line operations or sequential agent calls. | **Parallel Swarm Execution:** Uses a cluster of dedicated asynchronous agents working simultaneously across the repository map. |
| **Context Integration** | **Static Text Flattening:** Uses tools like file flatteners to feed raw codebases into the LLM context contextually. | **Deep OS & Multimodal Binding:** Natively binds live terminal states, repository graph maps, git diffs, images, and live AWS environments. |
| **Automation Flow** | **Rigid CLI Pipelines:** Requires manual steps, slash commands, or static approvals via Markdown file edits. | **Autopilot vs. Supervised State Machine:** Toggles natively between a fluid chat UI/supervised mode and a completely autonomous loop. |

---

## 2. Why Kiro Has the Edge: The Underlying Implementation

Kiro does not simply ask an LLM to "write a specification". It wraps the agentic lifecycle inside deep systems engineering and advanced validation logic.

### A. Mathematical Invariant Verification (Property-Based Fuzzing)

* **The Edge:** Open-source spec kits use the LLM to write code, and then use the same LLM to generate basic example-driven unit tests (e.g., "assert $2+2 == 4$"). If the LLM misunderstands an edge case, it misses it in both the code and the test.
* **Implementation:** Kiro implements automated **Property-Based Testing** (inspired by formal methods like QuickCheck or formal logic constraints). It analyzes the `design.md` file to deduce systemic invariants—rules that must *always* remain true across all inputs (e.g., "An order total can never be negative", or "An ID generation algorithm must be strictly idempotent"). It then programmatically subjects the generated code to high-velocity property fuzzing to break the implementation mathematically before it ever hits a human reviewer.

### B. Forked Native Environment vs. Wrapper Extensions

* **The Edge:** Open-source alternatives are usually terminal tools, CLI utilities (`specify`), or VS Code extensions that have to pass data through API bottlenecks.
* **Implementation:** Kiro is an independent, **fully-forked Code-OSS (VS Code core) desktop application**. Because it controls the underlying editor engine, its agents don't just paste text; they have semantic control over the IDE's internal state. They listen directly to file-system change loops through native **Agent Hooks** (triggering automated validation scripts on a file save) without locking up the user interface.

### C. Live Cloud & Ecosystem Virtualization

* **The Edge:** Local spec kits have zero visibility into your real-world infrastructure; they can only generate text based on local files.
* **Implementation:** Kiro features a deep, bidirectional integration with **AWS services and Model Context Protocol (MCP) servers**. For example, when connected to a SageMaker Studio Space or generating Terraform infrastructure, Kiro spins up secure SSH tunnels and live runtime bridges. Its parallel agents actively run diagnostic `bash` commands, look at your live database catalogs, query actual API schemas, and cross-reference cloud realities with your structural documents in real time.

---

## The Verdict

Open-source spec engines are excellent for structuring your thoughts and preventing unstructured "vibe-coding". However, Kiro has the edge because it treats the specification as an **executable contract**. It pairs advanced LLM models (like Claude 3.7 Sonnet) with local static code analysis, property-based verification engines, and native IDE hooks to turn those markdown files into living, self-correcting codebases.

---

[Spec Driven Development with Kiro](https://www.youtube.com/watch?v=YRbFUi7l3MA)

To see this system working in practice, this live breakdown by the AWS engineering team highlights exactly how they use Kiro's spec-driven pipeline over ad-hoc coding methods to build secure prototypes.