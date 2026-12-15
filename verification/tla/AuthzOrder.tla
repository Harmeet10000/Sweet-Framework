---- MODULE AuthzOrder ----
\* SCC Least-Fixed-Point Order-Independence & Pre-Convergence Indeterminate Cut (§4.4, §22 #3, §32 #5)
\* Relation equations: a := b \/ owner,  b := a.
\* True LFP over Booleans is (a = owner, b = owner) regardless of query order ("AB" vs "BA")!
EXTENDS Naturals, TLC

CONSTANTS MutantInProgressMemo

VARIABLES entryOrder, owner, budgetCut, phase, curA, curB, memoA, memoB, resA, resB

vars == <<entryOrder, owner, budgetCut, phase, curA, curB, memoA, memoB, resA, resB>>

BoolToStr(b) == IF b THEN "Allow" ELSE "Deny"

Init ==
    /\ entryOrder \in {"AB", "BA"}
    /\ owner \in {FALSE, TRUE}
    /\ budgetCut \in {FALSE, TRUE}
    /\ phase = "Init"
    /\ curA = FALSE
    /\ curB = FALSE
    /\ memoA = "Unset"
    /\ memoB = "Unset"
    /\ resA = "Unset"
    /\ resB = "Unset"

\* Semi-naive monotone SCC step from bottom (curA=FALSE, curB=FALSE): F(a, b) = (b \/ owner, a)
StepSCC ==
    /\ ~MutantInProgressMemo
    /\ phase \in {"Init", "Iter"}
    /\ LET nextA == (curB \/ owner)
           nextB == curA
       IN IF (phase = "Init" /\ budgetCut)
          THEN \* Pre-convergence budget cutoff fails closed to Indeterminate without poisoning memo
               /\ phase' = "Done"
               /\ resA' = "Indeterminate"
               /\ resB' = "Indeterminate"
               /\ UNCHANGED <<entryOrder, owner, budgetCut, curA, curB, memoA, memoB>>
          ELSE IF (nextA = curA /\ nextB = curB)
               THEN \* Fixed point converged: safe to publish SCC memo and answer both orders
                    /\ memoA' = BoolToStr(curA)
                    /\ memoB' = BoolToStr(curB)
                    /\ resA' = BoolToStr(curA)
                    /\ resB' = BoolToStr(curB)
                    /\ phase' = "Done"
                    /\ UNCHANGED <<entryOrder, owner, budgetCut, curA, curB>>
               ELSE /\ curA' = nextA
                    /\ curB' = nextB
                    /\ phase' = "Iter"
                    /\ UNCHANGED <<entryOrder, owner, budgetCut, memoA, memoB, resA, resB>>

\* Broken DFS evaluator that memoizes temporary cycle-cut FALSE assumptions mid-traversal
MutantDfsFirst ==
    /\ MutantInProgressMemo
    /\ phase = "Init"
    /\ IF entryOrder = "AB"
       THEN \* Evaluate a: recurses into b -> sees a in-progress (assumes FALSE) -> memoizes b!
            LET bAssumed == FALSE
                aVal     == (bAssumed \/ owner)
            IN /\ memoB' = BoolToStr(bAssumed)
               /\ memoA' = BoolToStr(aVal)
               /\ resA'  = BoolToStr(aVal)
               /\ resB'  = resB
       ELSE \* Evaluate b: recurses into a -> evaluates owner (b in-progress = FALSE) -> memoizes both
            LET aVal == (FALSE \/ owner)
                bVal == aVal
            IN /\ memoA' = BoolToStr(aVal)
               /\ memoB' = BoolToStr(bVal)
               /\ resB'  = BoolToStr(bVal)
               /\ resA'  = resA
    /\ phase' = "DfsSecond"
    /\ UNCHANGED <<entryOrder, owner, budgetCut, curA, curB>>

MutantDfsSecond ==
    /\ MutantInProgressMemo
    /\ phase = "DfsSecond"
    /\ IF entryOrder = "AB"
       THEN /\ resB' = IF memoB /= "Unset" THEN memoB ELSE BoolToStr(curA \/ owner)
            /\ resA' = resA
       ELSE /\ resA' = IF memoA /= "Unset" THEN memoA ELSE BoolToStr(curB \/ owner)
            /\ resB' = resB
    /\ phase' = "Done"
    /\ UNCHANGED <<entryOrder, owner, budgetCut, curA, curB, memoA, memoB>>

Advance == StepSCC \/ MutantDfsFirst \/ MutantDfsSecond

Done == phase = "Done"

Next == Advance \/ (Done /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)

\* Pure semantic invariant (zero Mutant* references):
\* Once Done, either budgetCut yielded Indeterminate (never Allow), or both equal true LFP = BoolToStr(owner)!
OrderIndependentLFP ==
    phase = "Done" =>
        \/ (resA = "Indeterminate" /\ resB = "Indeterminate" /\ memoA = "Unset" /\ memoB = "Unset")
        \/ (resA = BoolToStr(owner) /\ resB = BoolToStr(owner))

Witness ==
    IF (phase = "Done" /\ owner = TRUE /\ entryOrder = "AB" /\ ~budgetCut /\ resB = "Allow")
    THEN PrintT("lfp_converged_ab_allow")
    ELSE TRUE
====
