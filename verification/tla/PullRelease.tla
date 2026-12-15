---- MODULE PullRelease ----
\* Non-Parking Pull.release() Protocol across 2 Sequential Borrowers (§20 #5, §24 #5)
\* Pooled => wireEmpty /\ readyForQuery /\ ~portalOpen; EAGAIN => PoisonedClosed (never pooled!)
EXTENDS Naturals, TLC

CONSTANTS MutantPoolBeforeReady, MutantReuseOnEagain

VARIABLES connState, portalOpen, unreadCloseResp, readyForQuery, borrower2CheckedOut, corruptWireObserved

vars == <<connState, portalOpen, unreadCloseResp, readyForQuery, borrower2CheckedOut, corruptWireObserved>>

Init ==
    /\ connState = "LeasedBorrower1"
    /\ portalOpen = TRUE
    /\ unreadCloseResp = FALSE
    /\ readyForQuery = FALSE
    /\ borrower2CheckedOut = FALSE
    /\ corruptWireObserved = FALSE

\* Borrower 1 aborts stream early; non-blocking PortalClose + Sync write succeeds on socket
ReleaseWriteOk ==
    /\ connState = "LeasedBorrower1"
    /\ portalOpen' = FALSE
    /\ unreadCloseResp' = TRUE
    /\ readyForQuery' = FALSE
    /\ connState' = IF MutantPoolBeforeReady THEN "Pooled" ELSE "RetiringSync"
    /\ UNCHANGED <<borrower2CheckedOut, corruptWireObserved>>

\* Borrower 1 aborts stream early; non-blocking PortalClose + Sync write hits EAGAIN
ReleaseWriteEagain ==
    /\ connState = "LeasedBorrower1"
    /\ connState' = IF MutantReuseOnEagain THEN "Pooled" ELSE "PoisonedClosed"
    /\ UNCHANGED <<portalOpen, unreadCloseResp, readyForQuery, borrower2CheckedOut, corruptWireObserved>>

\* Reactor asynchronously drains CloseComplete + ReadyForQuery on RetiringSync connection
DrainReadyForQuery ==
    /\ connState = "RetiringSync"
    /\ unreadCloseResp' = FALSE
    /\ readyForQuery' = TRUE
    /\ connState' = "Pooled"
    /\ UNCHANGED <<portalOpen, borrower2CheckedOut, corruptWireObserved>>

\* Borrower 2 checks out connection from pool and issues its own query
CheckoutBorrower2 ==
    /\ connState = "Pooled"
    /\ ~borrower2CheckedOut
    /\ connState' = "LeasedBorrower2"
    /\ borrower2CheckedOut' = TRUE
    /\ corruptWireObserved' = (corruptWireObserved \/ portalOpen \/ unreadCloseResp \/ ~readyForQuery)
    /\ UNCHANGED <<portalOpen, unreadCloseResp, readyForQuery>>

Advance == ReleaseWriteOk \/ ReleaseWriteEagain \/ DrainReadyForQuery \/ CheckoutBorrower2

Done == connState \in {"PoisonedClosed", "LeasedBorrower2"}

Next == Advance \/ (Done /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)

\* Pure domain invariant (zero Mutant* tokens)
PullReleaseSafe ==
    /\ ~corruptWireObserved
    /\ (connState = "Pooled" => (~portalOpen /\ ~unreadCloseResp /\ readyForQuery))

Witness ==
    IF (connState = "LeasedBorrower2" /\ borrower2CheckedOut /\ ~corruptWireObserved)
    THEN PrintT("pull_release_drained_and_reborrowed")
    ELSE TRUE
====
