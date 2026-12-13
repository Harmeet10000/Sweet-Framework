---- MODULE HttpFraming ----
EXTENDS Naturals, TLC
CONSTANT StopAtHead
VARIABLES need, cursor, available, done
vars == <<need,cursor,available,done>>
\* Head is one abstract token followed by need body bytes and a suffix token.
Init == /\ need \in 0..3 /\ cursor = 0 /\ available = 0 /\ done = FALSE
Read == /\ ~done /\ cursor = available /\ available' \in (available+1)..(need+2)
        /\ UNCHANGED <<cursor,need,done>>
Step == /\ ~done /\ cursor < available /\ cursor' = cursor+1
        /\ done' = (StopAtHead \/ cursor' = need+1)
        /\ UNCHANGED <<need,available>>
Next == Read \/ Step \/ (done /\ UNCHANGED vars)
Boundary == /\ cursor <= need+1 /\ done = (cursor = need+1)
Witness == IF need = 1 /\ done /\ available = 3 THEN PrintT("body_then_suffix") ELSE TRUE
Snapshot == PrintT(<<"FRAME",need,cursor,available,IF done THEN 1 ELSE 0>>)
====
