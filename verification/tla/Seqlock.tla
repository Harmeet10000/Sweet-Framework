---- MODULE Seqlock ----
\* Seqlock & 2-Slot Wrapping FlightRecorder Post-Copy Validation (§19 #3/#5, §21 #3, §32 #2)
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS MutantNoPostCheck, MutantNoBump

VARIABLES seq, writeSeq, slotA, slotB, slotStamp,
          rState, rTarget, rSeqPre, rA, rB, rStamp,
          writtenRecords, acceptedRecords

vars == <<seq, writeSeq, slotA, slotB, slotStamp,
          rState, rTarget, rSeqPre, rA, rB, rStamp,
          writtenRecords, acceptedRecords>>

Idx(k) == (k % 2) + 1

Init ==
    /\ seq = 0
    /\ writeSeq = 0
    /\ slotA = <<0, 0>>
    /\ slotB = <<0, 0>>
    /\ slotStamp = <<0, 0>>
    /\ rState = "Idle"
    /\ rTarget = 0
    /\ rSeqPre = 0
    /\ rA = 0
    /\ rB = 0
    /\ rStamp = 0
    /\ writtenRecords = {}
    /\ acceptedRecords = {}

\* Writer micro-step 1: bump seq odd, write first half of next ring slot (wraps at writeSeq = 2 -> idx 1!)
WriteStart ==
    /\ (seq % 2 = 0)
    /\ writeSeq < 3
    /\ slotA[Idx(writeSeq + 1)] /= writeSeq + 1
    /\ seq' = IF MutantNoBump THEN seq ELSE seq + 1
    /\ slotA' = [slotA EXCEPT ![Idx(writeSeq + 1)] = writeSeq + 1]
    /\ UNCHANGED <<writeSeq, slotB, slotStamp,
                   rState, rTarget, rSeqPre, rA, rB, rStamp,
                   writtenRecords, acceptedRecords>>

\* Writer micro-step 2: write second half + per-slot sequence stamp, bump seq even, publish writeSeq
WriteFinish ==
    /\ ((seq % 2 = 1) \/ (MutantNoBump /\ slotA[Idx(writeSeq + 1)] = writeSeq + 1 /\ slotB[Idx(writeSeq + 1)] /= writeSeq + 1))
    /\ LET nextW == writeSeq + 1
           i     == Idx(nextW)
           v     == slotA[i]
       IN /\ slotB' = [slotB EXCEPT ![i] = v]
          /\ slotStamp' = [slotStamp EXCEPT ![i] = nextW]
          /\ writeSeq' = nextW
          /\ seq' = IF MutantNoBump THEN seq ELSE seq + 1
          /\ writtenRecords' = writtenRecords \cup {<<nextW, v, v>>}
    /\ UNCHANGED <<slotA, rState, rTarget, rSeqPre, rA, rB, rStamp, acceptedRecords>>

\* Reader micro-step 1: pick an in-retention record (writeSeq - target < 2) and sample pre-seq
ReadStart(target) ==
    /\ rState = "Idle"
    /\ target >= 1
    /\ target <= writeSeq
    /\ writeSeq - target < 2
    /\ rTarget' = target
    /\ rSeqPre' = seq
    /\ rState' = "ReadA"
    /\ UNCHANGED <<seq, writeSeq, slotA, slotB, slotStamp,
                   rA, rB, rStamp, writtenRecords, acceptedRecords>>

\* Reader micro-step 2: copy first half of slot
ReadA ==
    /\ rState = "ReadA"
    /\ rA' = slotA[Idx(rTarget)]
    /\ rState' = "ReadB"
    /\ UNCHANGED <<seq, writeSeq, slotA, slotB, slotStamp,
                   rTarget, rSeqPre, rB, rStamp, writtenRecords, acceptedRecords>>

\* Reader micro-step 3: copy second half + per-slot sequence stamp
ReadB ==
    /\ rState = "ReadB"
    /\ rB' = slotB[Idx(rTarget)]
    /\ rStamp' = slotStamp[Idx(rTarget)]
    /\ rState' = "Validate"
    /\ UNCHANGED <<seq, writeSeq, slotA, slotB, slotStamp,
                   rTarget, rSeqPre, rA, writtenRecords, acceptedRecords>>

\* Reader micro-step 4: accept iff pre-seq even AND post-copy seq + slotStamp match
ReadValidate ==
    /\ rState = "Validate"
    /\ LET postOk == IF MutantNoPostCheck
                     THEN TRUE
                     ELSE (seq = rSeqPre /\ rStamp = rTarget)
       IN acceptedRecords' = IF (rSeqPre % 2 = 0 /\ postOk)
                             THEN acceptedRecords \cup {<<rTarget, rA, rB>>}
                             ELSE acceptedRecords
    /\ rState' = "Done"
    /\ UNCHANGED <<seq, writeSeq, slotA, slotB, slotStamp,
                   rTarget, rSeqPre, rA, rB, rStamp, writtenRecords>>

Advance ==
    \/ WriteStart
    \/ WriteFinish
    \/ \E t \in {1, 2, 3}: ReadStart(t)
    \/ ReadA
    \/ ReadB
    \/ ReadValidate

Done == writeSeq = 3 /\ rState \in {"Idle", "Done"}

Next == Advance \/ (Done /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)

\* Pure domain invariant (zero Mutant* references): every accepted triple was genuinely written
NoTornRead == acceptedRecords \subseteq writtenRecords

Witness ==
    IF (writeSeq = 3 /\ <<3, 3, 3>> \in acceptedRecords)
    THEN PrintT("seqlock_wrapped_and_validated")
    ELSE TRUE
====
