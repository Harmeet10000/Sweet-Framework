---- MODULE Pipeline ----
EXTENDS Naturals, Sequences, TLC
CONSTANTS DropSuffix, Overwrite
\* Two valid requests. Each head is one token carrying its body length.
\* Each body token represents one byte. A read may cross either boundary.
VARIABLES a,b,received,cursor,need,issued,pending,offset,wire,closed
vars == <<a,b,received,cursor,need,issued,pending,offset,wire,closed>>
Body(n) == [i \in 1..n |-> 9]
Input == <<a>> \o Body(a) \o <<b>> \o Body(b)
Boundaries == <<1+a,2+a+b>>
Init ==
  /\ a \in 0..2 /\ b \in 0..2
  /\ received = 0 /\ cursor = 0 /\ need = 0 /\ issued = 0
  /\ pending = 0 /\ offset = 0 /\ wire = <<>> /\ closed = FALSE
Read ==
  /\ pending = 0 /\ cursor = received /\ received < Len(Input)
  /\ received' \in (received+1)..Len(Input)
  /\ UNCHANGED <<cursor,need,issued,pending,offset,wire>>
Consume ==
  /\ (pending = 0 \/ Overwrite) /\ cursor < received
  /\ cursor' = cursor + 1
  /\ need' = IF need = 0 THEN Input[cursor'] ELSE need - 1
  /\ issued' = IF need' = 0 THEN issued + 1 ELSE issued
  /\ pending' = IF need' = 0 THEN issued' ELSE pending
  /\ UNCHANGED <<received,offset,wire>>
\* Response bytes are labelled by request ordinal. Short sends keep the tail.
Send(n) ==
  /\ pending # 0 /\ offset+n <= 2
  /\ wire' = wire \o [i \in 1..n |-> pending]
  /\ IF offset+n = 2
     THEN /\ pending' = 0 /\ offset' = 0
          /\ cursor' = IF DropSuffix THEN received ELSE cursor
     ELSE /\ pending' = pending /\ offset' = offset+n /\ cursor' = cursor
  /\ UNCHANGED <<received,need,issued>>
Finished == Len(wire) = 4
Advance ==
  /\ ~closed /\ ~Finished /\ UNCHANGED <<a,b,closed>>
  /\ (Read \/ Consume \/ Send(1) \/ Send(2))
Abort ==
  /\ ~closed /\ ~Finished /\ closed' = TRUE /\ pending' = 0 /\ offset' = 0
  /\ UNCHANGED <<a,b,received,cursor,need,issued,wire>>
Next == Advance \/ Abort \/ ((closed \/ Finished) /\ UNCHANGED vars)
\* EAGAIN stutters. Progress assumes the peer eventually lets us advance.
Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)
ExactPrefix ==
  /\ cursor <= received /\ received <= Len(Input)
  /\ issued = (IF cursor < Boundaries[1] THEN 0 ELSE IF cursor < Boundaries[2] THEN 1 ELSE 2)
  /\ (pending # 0 => cursor = Boundaries[pending])
Ordered ==
  /\ wire = SubSeq(<<1,1,2,2>>,1,Len(wire)) /\ Len(wire) <= 4
  /\ IF closed THEN pending = 0 /\ offset = 0
     ELSE IF pending = 0 THEN Len(wire) = 2*issued /\ offset = 0
          ELSE pending = issued /\ Len(wire)+2 = 2*issued+offset
Progress == <>(closed \/ Finished)
Witness ==
  /\ IF ~closed /\ pending = 1 /\ offset = 1 /\ received = Len(Input)
        THEN PrintT("suffix_during_short_write") ELSE TRUE
  /\ IF Finished THEN PrintT("both_responses_sent") ELSE TRUE
  /\ IF closed /\ Len(wire) = 1 THEN PrintT("disconnect_during_write") ELSE TRUE
====
