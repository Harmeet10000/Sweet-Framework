---- MODULE IdempotencyFence ----
\* Idempotency-Key Lease Epoch Fencing & Ambiguous-External Indeterminate Guard (§9 #1, §24 #7, §30 #6)
\* Models BOTH:
\*   1. "SameDbTx" path: Worker A stalls before DB commit (Tx auto-rolled back) -> lease expires ->
\*      Worker B steals lease at epoch=2 and commits Completed("B") -> stalled Worker A wakes at epoch=1
\*      and attempts UPDATE ... WHERE lease_epoch = 1 (MUST be fenced out!).
\*   2. "ExternalSideEffect" path: Worker A sends external charge (`externalCharges = 1`) then hits
\*      ambiguous 5xx/timeout -> MUST transition to Indeterminate (never auto-releasing for duplicate charge!).
EXTENDS Naturals, TLC

CONSTANTS MutantDropFencing, MutantReleaseAmbiguous

VARIABLES mode, storeState, storeEpoch, storedOwner,
          workerAEpoch, workerBEpoch, externalCharges

vars == <<mode, storeState, storeEpoch, storedOwner,
          workerAEpoch, workerBEpoch, externalCharges>>

Init ==
    /\ mode \in {"SameDbTx", "ExternalSideEffect"}
    /\ storeState = "Absent"
    /\ storeEpoch = 0
    /\ storedOwner = "None"
    /\ workerAEpoch = 0
    /\ workerBEpoch = 0
    /\ externalCharges = 0

\* Worker A claims Idempotency-Key (epoch 1)
ClaimA ==
    /\ storeState = "Absent"
    /\ storeState' = "InProgress"
    /\ storeEpoch' = 1
    /\ workerAEpoch' = 1
    /\ UNCHANGED <<mode, storedOwner, workerBEpoch, externalCharges>>

\* Branch 1 ("SameDbTx"): Worker A stalls past TTL before DB commit (uncommitted Tx auto-rolled back)
StallBeforeDbCommitA ==
    /\ mode = "SameDbTx"
    /\ storeState = "InProgress"
    /\ storeEpoch = 1
    /\ storeState' = "ExpiredRollback"
    /\ UNCHANGED <<mode, storeEpoch, storedOwner, workerAEpoch, workerBEpoch, externalCharges>>

\* Branch 2 ("ExternalSideEffect"): Worker A charges upstream provider, then loses response / stalls
AmbiguousExternalFailureA ==
    /\ mode = "ExternalSideEffect"
    /\ storeState = "InProgress"
    /\ storeEpoch = 1
    /\ externalCharges = 0
    /\ externalCharges' = 1
    /\ storeState' = IF MutantReleaseAmbiguous THEN "ExpiredRollback" ELSE "Indeterminate"
    /\ UNCHANGED <<mode, storeEpoch, storedOwner, workerAEpoch, workerBEpoch>>

\* Worker B legitimately claims an ExpiredRollback key with monotonic epoch 2 and runs handler
StealAndExecuteB ==
    /\ storeState = "ExpiredRollback"
    /\ storeState' = "InProgress"
    /\ storeEpoch' = 2
    /\ workerBEpoch' = 2
    /\ externalCharges' = IF mode = "ExternalSideEffect" THEN externalCharges + 1 ELSE externalCharges
    /\ UNCHANGED <<mode, storedOwner, workerAEpoch>>

\* Worker B commits Completed with its current lease epoch 2
CommitB ==
    /\ workerBEpoch = 2
    /\ storeState = "InProgress"
    /\ (MutantDropFencing \/ storeEpoch = workerBEpoch)
    /\ storeState' = "Completed"
    /\ storedOwner' = "B"
    /\ UNCHANGED <<mode, storeEpoch, workerAEpoch, workerBEpoch, externalCharges>>

\* Zombie Worker A wakes up and attempts to commit Completed with stale epoch 1
ZombieCommitA ==
    /\ workerAEpoch = 1
    /\ storeEpoch = 2
    /\ storedOwner /= "A"
    /\ IF (MutantDropFencing \/ storeEpoch = workerAEpoch)
       THEN /\ storeState' = "Completed"
            /\ storedOwner' = "A"
       ELSE /\ UNCHANGED <<storeState, storedOwner>>
    /\ workerAEpoch' = 0  \* attempt settled/rejected
    /\ UNCHANGED <<mode, storeEpoch, workerBEpoch, externalCharges>>

Advance ==
    \/ ClaimA
    \/ StallBeforeDbCommitA
    \/ AmbiguousExternalFailureA
    \/ StealAndExecuteB
    \/ CommitB
    \/ ZombieCommitA

Done ==
    \/ storeState = "Indeterminate"
    \/ (storeState = "Completed" /\ storedOwner = "B" /\ workerAEpoch = 0)

Next == Advance \/ (Done /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)

\* Pure domain invariant (zero Mutant* tokens):
\* At most 1 external charge, and once epoch=2 stole the lease, stale epoch=1 can NEVER own Completed!
NoDuplicateChargeOrStaleCommit ==
    /\ externalCharges <= 1
    /\ ~(storeEpoch = 2 /\ storedOwner = "A")

Witness ==
    IF (mode = "SameDbTx" /\ storeState = "Completed" /\ storedOwner = "B" /\ workerAEpoch = 0)
    THEN PrintT("fenced_zombie_worker_a_after_b_completed")
    ELSE TRUE
====
