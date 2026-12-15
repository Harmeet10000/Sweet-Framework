---- MODULE AuthzSnapshot ----
\* Zanzibar New-Enemy / Allocated-Sequence vs Commit-Visible Token Safety (§4.2, §22 #8, §24 #2)
\* Tx1 (Bob revoked):   allocSeq = 10
\* Tx2 (unrelated write): allocSeq = 12 (commits FIRST at c = 1 -> inflates MAX(allocSeq) to 12!)
\* Tx1 (Bob revoked):   commits SECOND at c = 2 (bobAllowed becomes FALSE)
\* Tx3 (secret doc write after Bob revoked): allocSeq = 11, commits THIRD at c = 3!
EXTENDS Naturals, TLC

CONSTANTS MutantAllocAsToken

VARIABLES commitClock, tx1Done, tx2Done, tx3Done,
          bobAllowedAt, maxAllocAt, docCommitC, docFloorTok,
          decision, decisionSnapC

vars == <<commitClock, tx1Done, tx2Done, tx3Done,
          bobAllowedAt, maxAllocAt, docCommitC, docFloorTok,
          decision, decisionSnapC>>

Max(a, b) == IF a >= b THEN a ELSE b

Init ==
    /\ commitClock = 0
    /\ tx1Done = FALSE
    /\ tx2Done = FALSE
    /\ tx3Done = FALSE
    /\ bobAllowedAt = [c \in 0..3 |-> TRUE]
    /\ maxAllocAt   = [c \in 0..3 |-> 0]
    /\ docCommitC   = 0
    /\ docFloorTok  = 0
    /\ decision     = "Pending"
    /\ decisionSnapC = 0

\* Tx2 (unrelated tuple write, allocSeq = 12) commits at c = 1 while Tx1 (allocSeq = 10) is still in flight
CommitTx2 ==
    /\ ~tx2Done
    /\ commitClock = 0
    /\ LET c == commitClock + 1 IN
       /\ commitClock'  = c
       /\ tx2Done'      = TRUE
       /\ bobAllowedAt' = [bobAllowedAt EXCEPT ![c] = bobAllowedAt[commitClock]]
       /\ maxAllocAt'   = [maxAllocAt   EXCEPT ![c] = Max(maxAllocAt[commitClock], 12)]
    /\ UNCHANGED <<tx1Done, tx3Done, docCommitC, docFloorTok, decision, decisionSnapC>>

\* Tx1 (revoke Bob, allocSeq = 10) commits at c = 2
CommitTx1 ==
    /\ tx2Done /\ ~tx1Done
    /\ LET c == commitClock + 1 IN
       /\ commitClock'  = c
       /\ tx1Done'      = TRUE
       /\ bobAllowedAt' = [bobAllowedAt EXCEPT ![c] = FALSE]
       /\ maxAllocAt'   = [maxAllocAt   EXCEPT ![c] = Max(maxAllocAt[commitClock], 10)]
    /\ UNCHANGED <<tx2Done, tx3Done, docCommitC, docFloorTok, decision, decisionSnapC>>

\* Tx3 (Alice writes secret doc AFTER Bob's revocation committed; Tx3 had allocated seq = 11 earlier)
CommitTx3Doc ==
    /\ tx1Done /\ ~tx3Done
    /\ LET c == commitClock + 1 IN
       /\ commitClock'  = c
       /\ tx3Done'      = TRUE
       /\ bobAllowedAt' = [bobAllowedAt EXCEPT ![c] = bobAllowedAt[commitClock]]
       /\ maxAllocAt'   = [maxAllocAt   EXCEPT ![c] = Max(maxAllocAt[commitClock], 11)]
       /\ docCommitC'   = c
       /\ docFloorTok'  = IF MutantAllocAsToken THEN 11 ELSE c
    /\ UNCHANGED <<tx1Done, tx2Done, decision, decisionSnapC>>

\* Bob reads the updated doc (at docCommitC) and checks authz against tuple replica at commit point snapC
CheckBobRead(snapC) ==
    /\ tx3Done
    /\ decision = "Pending"
    /\ snapC \in 1..commitClock
    /\ LET snapToken == IF MutantAllocAsToken THEN maxAllocAt[snapC] ELSE snapC
       IN /\ decisionSnapC' = snapC
          /\ decision' = IF snapToken < docFloorTok
                         THEN "Indeterminate"
                         ELSE IF bobAllowedAt[snapC] THEN "Allow" ELSE "Deny"
    /\ UNCHANGED <<commitClock, tx1Done, tx2Done, tx3Done,
                   bobAllowedAt, maxAllocAt, docCommitC, docFloorTok>>

Advance == CommitTx2 \/ CommitTx1 \/ CommitTx3Doc \/ \E c \in 1..3: CheckBobRead(c)

Done == decision /= "Pending"

Next == Advance \/ (Done /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)

\* Pure New-Enemy safety invariant (zero Mutant* references):
\* Since Tx3 (secret doc) committed strictly AFTER Bob's revocation (Tx1), Bob MUST NEVER be Allowed!
NoNewEnemy == ~(tx3Done /\ decision = "Allow")

Witness ==
    IF (tx3Done /\ decision = "Deny" /\ decisionSnapC = 3)
    THEN PrintT("commit_visible_denied_revoked_bob")
    ELSE TRUE
====
