# Reproduce the design checks

**Evidence only.** These pilots illustrate the [owning requirements](../sweet-api-framework/requirements.md). Their results apply only to the exercised inputs and build.

Run from the repository root on the project's Linux x86-64 target. Use the locked Pixi
environment and system `cc`, `nm` and GNU `objdump`. The runner uses Python's standard
library, creates compiler artifacts in a temporary directory and opens no sockets.

```sh
pixi run python .kiro/specs/experiments/verify.py
```

A successful run prints a JSON summary and exits 0. The following results were reproduced
on Mojo 1.2.0 (2016d0cd), with optimization level 3.

| Experiment | Observed | Scope of evidence |
|---|---|---|
| [Typed Mojo endpoint](endpoint.mojo) | 7,752 status comparisons agreed with an independent Python reference at seed 1212 | GET versus other method, static precedence, decimal capture, domain miss, overflow, extra segments, single-byte suffixes and a 2 KiB path |
| Negative builds | Both rejected with the expected diagnostics | A non-Users adapter and an unrelated result alternative fail compilation |
| Native code | No undefined symbols, call instructions, indirect jumps or syscall instructions in the object | This specialized path needs no external allocator or dynamic resolver. Repeat after changing compiler, adapter or payload type |
| [Dependency model](contract.py) | Two valid graphs, five invalid graphs, deterministic success output, expected diagnostics and process exits | Changing a provider removes a transitive database requirement while leaving the operation unchanged |
| [Lifetime model](verify.py) | 60 schedules passed. Two deliberately broken implementations failed on 20 and 45 schedules respectively | One pending write, one independent task commit and immediate reuse of one request index |
| Task header | 40 bytes | The nine specified fields serialized without padding using network order. Native struct layout is outside this test |

The existing probes are historical observations under [S1](../sweet-api-framework/mojo-stability.md).
The typed endpoint uses unmarked APIs. Reproduction grants no implementation clearance.

## See the repair loop

```sh
pixi run python .kiro/specs/experiments/contract.py --case valid
pixi run python .kiro/specs/experiments/contract.py --case missing
pixi run python .kiro/specs/experiments/contract.py --case fixture
```

The middle command intentionally exits 1. Its diagnostic contains the following record.

```json
{
  "code": "SW101",
  "fix": "Provide Db at the application root.",
  "operation": "users.get",
  "path": ["users.get", "Users", "Db"]
}
```

The last command supplies a test repository instead. Compare the providers in the
two successful reports. The fixture has no Db edge. Other negative cases are `cycle`,
`ambiguous`, `scope` and `unmapped`. The last one exercises a failure introduced by
authentication even though the handler returns only User or UserMissing.

## Why the cancellation experiment matters

Enumerate all permutations of finish, cancel, cancel acknowledgement, original write
completion and broker confirmation. The only ordering constraint in this small model
is that the cancellation request precedes its acknowledgement. The first finish or
cancellation closes the waiter, unwinds two cleanups, resets once and reuses its index.

* Freeing the write storage when cancellation is acknowledged fails when the original
  write completion is still pending. One trace is cancel → acknowledgement → write → commit → finish.
* Omitting the generation check delivers a late commit to the next request at the same
  index. One trace is finish → commit → write → cancel → acknowledgement.

The counts describe the model's state space. They are not production probabilities.
See [Linux cancellation ordering](https://man7.org/linux/man-pages/man7/io_uring_cancelation.7.html)
and the [memory contract](../sweet-memory/requirements.md).

## Limits

The Mojo fixture takes an already separated byte path, method flag and fixture ID over
a test-only C ABI. It returns a status. It does not parse HTTP, decode escapes, emit
Allow, serialize a response, call a database or measure latency. The graph is a separate
executable specification with hand-authored inputs. It does not infer Mojo types or
implement the planned Sweet CLI. The model omits concurrent memory ordering, multishot
I/O and actual kernel events. It cannot replace integration testing, allocator counting,
SP-1 through SP-3 or the [mixed-load performance gate](../sweet-api-framework/implementation-roadmap.md).
