---- MODULE BodyLease ----
\* Stream-View Invalidation & Single-Finalizer Idempotency across Park/Reset/Reuse (§12 #9, §21 #4)
EXTENDS Naturals, TLC

CONSTANTS MutantDropSlabEpoch, MutantDropConsumerGen, MutantDualFinalizer

VARIABLES rxGen, slabEpoch, consumerGen, state,
          leaseRxGen, leaseSlabEpoch, leaseConsumerGen,
          streamRetireCount, staleChunkRead

vars == <<rxGen, slabEpoch, consumerGen, state,
          leaseRxGen, leaseSlabEpoch, leaseConsumerGen,
          streamRetireCount, staleChunkRead>>

Init ==
    /\ rxGen = 1
    /\ slabEpoch = 1
    /\ consumerGen = 1
    /\ state = "Reading"
    /\ leaseRxGen = 1
    /\ leaseSlabEpoch = 1
    /\ leaseConsumerGen = 1
    /\ streamRetireCount = 0
    /\ staleChunkRead = FALSE

\* Receive slab resets on PendingSlot park (slabEpoch increments while connection stays open)
SlabReset ==
    /\ state = "Reading"
    /\ slabEpoch < 2
    /\ slabEpoch' = slabEpoch + 1
    /\ UNCHANGED <<rxGen, consumerGen, state,
                   leaseRxGen, leaseSlabEpoch, leaseConsumerGen,
                   streamRetireCount, staleChunkRead>>

\* Consumer transfers/rebinds lease across park (consumerGen increments; old lease copy invalidated)
ConsumerRebind ==
    /\ state = "Reading"
    /\ consumerGen < 2
    /\ consumerGen' = consumerGen + 1
    /\ UNCHANGED <<rxGen, slabEpoch, state,
                   leaseRxGen, leaseSlabEpoch, leaseConsumerGen,
                   streamRetireCount, staleChunkRead>>

\* Sole idempotent HTTP-client finalizer closes stream once
HttpClientFinalize ==
    /\ state = "Reading"
    /\ state' = "Closed"
    /\ streamRetireCount' = streamRetireCount + 1
    /\ UNCHANGED <<rxGen, slabEpoch, consumerGen,
                   leaseRxGen, leaseSlabEpoch, leaseConsumerGen, staleChunkRead>>

\* Competing consumer/PendingSlot drop hook fires after/around close
CompetingDropHook ==
    /\ state = "Closed"
    /\ streamRetireCount < 2
    /\ IF MutantDualFinalizer
       THEN streamRetireCount' = streamRetireCount + 1  \* uncoordinated 2nd finalizer double-retires!
       ELSE streamRetireCount' = streamRetireCount      \* sole HTTP-client finalizer is idempotent no-op
    /\ UNCHANGED <<rxGen, slabEpoch, consumerGen, state,
                   leaseRxGen, leaseSlabEpoch, leaseConsumerGen, staleChunkRead>>

\* Connection slot reallocated to a brand-new stream (rxGen increments)
ReuseSlotForNextStream ==
    /\ state = "Closed"
    /\ rxGen < 2
    /\ rxGen' = rxGen + 1
    /\ state' = "Reading"
    /\ streamRetireCount' = 0
    /\ UNCHANGED <<slabEpoch, consumerGen,
                   leaseRxGen, leaseSlabEpoch, leaseConsumerGen, staleChunkRead>>

\* Caller attempts to read chunk view using the original BodyLease(1, 1, 1)
TryReadOriginalLease ==
    /\ LET genOk   == (leaseRxGen = rxGen)
           epochOk == IF MutantDropSlabEpoch THEN TRUE ELSE (leaseSlabEpoch = slabEpoch)
           consOk  == IF MutantDropConsumerGen THEN TRUE ELSE (leaseConsumerGen = consumerGen)
           admitted == (state = "Reading" /\ genOk /\ epochOk /\ consOk)
           actuallyStale == (state /= "Reading"
                             \/ leaseRxGen /= rxGen
                             \/ leaseSlabEpoch /= slabEpoch
                             \/ leaseConsumerGen /= consumerGen)
       IN staleChunkRead' = (staleChunkRead \/ (admitted /\ actuallyStale))
    /\ UNCHANGED <<rxGen, slabEpoch, consumerGen, state,
                   leaseRxGen, leaseSlabEpoch, leaseConsumerGen, streamRetireCount>>

Next ==
    \/ SlabReset
    \/ ConsumerRebind
    \/ HttpClientFinalize
    \/ CompetingDropHook
    \/ ReuseSlotForNextStream
    \/ TryReadOriginalLease

Spec == Init /\ [][Next]_vars

\* Pure domain invariant (zero Mutant* tokens): zero stale chunk reads & at-most-once stream retire
BodyLeaseSafe ==
    /\ ~staleChunkRead
    /\ streamRetireCount <= 1

Witness ==
    IF (rxGen = 2 /\ slabEpoch = 2 /\ consumerGen = 2 /\ state = "Closed")
    THEN PrintT("bodylease_reused_and_fenced")
    ELSE TRUE
====
