---- MODULE HttpBoundary ----
EXTENDS Naturals, Sequences
CONSTANT LosePrefix
\* Alphabet 1 = CR, 2 = LF, 3 = other. Framing only, no HTTP grammar.
Inputs == {<<3,1,2,1,2,3,3>>, <<1,1,2,1,2>>, <<1,2,1>>,
           <<1,2,1,2,1,2,1,2>>, <<3,1,2,3,1,2,1,2>>, <<3>>}
VARIABLES wire, available, cursor, matched
vars == <<wire, available, cursor, matched>>
Init == /\ wire \in Inputs /\ available = 0 /\ cursor = 0 /\ matched = 0
Read ==
    /\ cursor = available /\ available < Len(wire) /\ matched < 4
    /\ available' \in (available+1)..Len(wire)
    /\ matched' = IF LosePrefix THEN 0 ELSE matched
    /\ UNCHANGED <<cursor, wire>>
Scan ==
    /\ cursor < available /\ matched < 4
    /\ LET b == wire[cursor+1] IN
       matched' = IF b = 1 THEN (IF matched = 2 THEN 3 ELSE 1)
                  ELSE IF b = 2 /\ matched \in {1,3} THEN matched + 1 ELSE 0
    /\ cursor' = cursor + 1
    /\ UNCHANGED <<available, wire>>
Done == matched = 4 \/ cursor = Len(wire)
Next == Read \/ Scan \/ (Done /\ UNCHANGED vars)
Ends == {i \in 4..cursor : SubSeq(wire, i-3, i) = <<1,2,1,2>>}
FirstBoundary ==
    /\ cursor <= available /\ available <= Len(wire)
    /\ IF matched = 4 THEN Ends = {cursor} ELSE Ends = {}
====
