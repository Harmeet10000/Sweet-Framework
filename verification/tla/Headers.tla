---- MODULE Headers ----
EXTENDS Naturals, Sequences, TLC
CONSTANT AcceptConflict
\* L denotes Content-Length and T denotes Transfer-Encoding. Each appears at most twice.
VARIABLES fields, lengthSeen, codingSeen, rejected
vars == <<fields,lengthSeen,codingSeen,rejected>>
Init == /\ fields = <<>> /\ lengthSeen = FALSE /\ codingSeen = FALSE /\ rejected = FALSE
Read(k) == /\ Len(fields) < 2 /\ ~rejected
           /\ fields' = Append(fields,k)
           /\ lengthSeen' = (lengthSeen \/ k = "L")
           /\ codingSeen' = (codingSeen \/ k = "T")
           /\ rejected' = IF k = "L" THEN lengthSeen \/ (~AcceptConflict /\ codingSeen)
                                      ELSE codingSeen \/ (~AcceptConflict /\ lengthSeen)
Next == (\E k \in {"L","T"} : Read(k)) \/ ((Len(fields) = 2 \/ rejected) /\ UNCHANGED vars)
Unique == rejected = (Len(fields) = 2)
Witness == IF fields = <<"T","L">> /\ rejected THEN PrintT("rejected_conflict") ELSE TRUE
Snapshot == PrintT(<<"FIELDS",fields,IF rejected THEN 1 ELSE 0>>)
====
