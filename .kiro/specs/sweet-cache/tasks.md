# Sweet Cache work plan

[Architectural review](requirements.md#architectural-review)

Draft acceptance cases for the [requirements](requirements.md). Implementation
remains held by [S1](../sweet-api-framework/mojo-stability.md). All cases are pending.

- [ ] **CACHE-01/02** Force a digest collision across scopes. Change one reader's grant after a shared load starts. Preserve the eligible reader's result and deny the other reader.
- [ ] **CACHE-03/06** Hold the last lease through eviction and shutdown. Account for the retired bytes until release. Exercise full entry, byte, load and waiter budgets independently.
- [ ] **CACHE-04** Exercise just before, exactly at and just after each deadline. Separate authoritative absence from denial and dependency failure.
- [ ] **CACHE-05/06** Cancel the first caller with a follower waiting. Race timeout, invalidation and slot reuse against a late completion. Preserve the new result.
- [ ] **CACHE-07** Lose the acknowledgement after durable commit. Evict the response and retry both with retained and revoked authority. Require one effect and disclosure only to an authorized caller.
- [ ] **CACHE-08** Compare hit, bypass, eviction and discarded completion counters under pressure. Bound metric cardinality with distinct client inputs.
