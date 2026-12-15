---- MODULE ParkSafety ----
\* Detached-Arena Reset/Park Lifetime & Checked Borrower Counter (§21 #1, §32 #1)
EXTENDS Naturals, TLC

CONSTANTS MutantDropBorrowGuard, MutantEpochAfterCleanup, MutantWrapBorrowers

VARIABLES epoch, borrowers, phase, tickets, uafObserved

vars == <<epoch, borrowers, phase, tickets, uafObserved>>

Tickets == {1, 2}
MaxBorrowers == 1  \* Finite counter ceiling (models UInt32.MAX = 1 in miniature)

Init ==
    /\ epoch = 1
    /\ borrowers = 0
    /\ phase = "Active"
    /\ tickets = [t \in Tickets |-> [live |-> FALSE, ep |-> 0, activeLease |-> FALSE]]
    /\ uafObserved = FALSE

\* Acquire a scoped borrow lease + view ticket (checked increment vs wrapping mutant)
Borrow(t) ==
    /\ phase = "Active"
    /\ ~tickets[t].activeLease
    /\ IF MutantWrapBorrowers
       THEN borrowers' = (borrowers + 1) % (MaxBorrowers + 1)  \* wraps 1 + 1 -> 0 while 2 leases live!
       ELSE /\ borrowers < MaxBorrowers
            /\ borrowers' = borrowers + 1
    /\ tickets' = [tickets EXCEPT ![t] = [live |-> TRUE, ep |-> epoch, activeLease |-> TRUE]]
    /\ UNCHANGED <<epoch, phase, uafObserved>>

\* An active un-released borrow dereferences arena storage directly without re-resolving
UseActiveLease(t) ==
    /\ tickets[t].activeLease
    /\ uafObserved' = (uafObserved \/ phase = "Cleanup" \/ tickets[t].ep /= epoch)
    /\ UNCHANGED <<epoch, borrowers, phase, tickets>>

\* Release scoped borrow lease (view ticket remains in caller's hand to test post-reset resolve)
Release(t) ==
    /\ tickets[t].activeLease
    /\ borrowers > 0
    /\ borrowers' = borrowers - 1
    /\ tickets' = [tickets EXCEPT ![t].activeLease = FALSE]
    /\ UNCHANGED <<epoch, phase, uafObserved>>

\* Begin Park/Reset: requires borrowers == 0, latches Cleanup, bumps epoch BEFORE cleanup/wipe
StartParkReset ==
    /\ phase = "Active"
    /\ epoch < 3
    /\ (borrowers = 0 \/ MutantDropBorrowGuard)
    /\ phase' = "Cleanup"
    /\ epoch' = IF MutantEpochAfterCleanup THEN epoch ELSE epoch + 1
    /\ UNCHANGED <<borrowers, tickets, uafObserved>>

\* Finish cleanup/wipe and return arena to Active for next request
FinishReset ==
    /\ phase = "Cleanup"
    /\ phase' = "Active"
    /\ epoch' = IF MutantEpochAfterCleanup THEN epoch + 1 ELSE epoch
    /\ UNCHANGED <<borrowers, tickets, uafObserved>>

\* Attempt to resolve a retained view ticket via epoch check
ResolveTicket(t) ==
    /\ tickets[t].live
    /\ LET resolveOk == (tickets[t].ep = epoch)
           unsafeNow == (phase = "Cleanup" \/ tickets[t].ep < epoch)
       IN uafObserved' = (uafObserved \/ (resolveOk /\ unsafeNow))
    /\ UNCHANGED <<epoch, borrowers, phase, tickets>>

Advance ==
    \/ \E t \in Tickets: Borrow(t)
    \/ \E t \in Tickets: UseActiveLease(t)
    \/ \E t \in Tickets: Release(t)
    \/ StartParkReset
    \/ FinishReset
    \/ \E t \in Tickets: ResolveTicket(t)

Done == epoch = 3 /\ phase = "Active" /\ borrowers = 0

Next == Advance \/ (Done /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)

\* Pure memory-safety invariant (zero Mutant* tokens): never dereference or resolve stale/cleaning memory
NoStaleOrBorrowedReset == ~uafObserved

Witness ==
    IF (epoch = 3 /\ phase = "Active" /\ tickets[1].live /\ tickets[1].ep = 1)
    THEN PrintT("park_reset_invalidated_old_ticket")
    ELSE TRUE
====
