---- MODULE Readiness ----
EXTENDS Naturals, Sequences, FiniteSets, TLC
CONSTANTS AcceptStale, SkipTail
\* One two-byte response. One stale readiness and one EAGAIN can interleave.
\* 1 sends one byte, 2 sends both, 3 is stale, 4 would block, 5 is disconnect.
VARIABLES history, sent, closed, finished
vars == <<history, sent, closed, finished>>
Init == /\ history = <<>> /\ sent = 0 /\ closed = FALSE /\ finished = FALSE
Step(k) ==
  /\ ~closed /\ ~finished
  /\ (k = 2 => sent = 0)
  /\ (k \in {3,4} => \A i \in DOMAIN history : history[i] # k)
  /\ history' = Append(history,k)
  /\ sent' = sent + (CASE k = 1 -> 1 [] k = 2 -> 2
                        [] k = 3 /\ AcceptStale -> 1 [] OTHER -> 0)
  /\ closed' = (k = 5)
  /\ finished' = (sent' = 2 \/ (SkipTail /\ k = 1))
Advance == \E k \in 1..5 : Step(k)
Next == Advance \/ ((closed \/ finished) /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)
NoStale == sent = Cardinality({i \in DOMAIN history : history[i] = 1})
                   + 2 * Cardinality({i \in DOMAIN history : history[i] = 2})
Complete == finished = (sent = 2)
Progress == <>(closed \/ finished)
Snapshot == PrintT(<<"READY",history,sent,IF closed THEN 0 ELSE IF finished THEN 2 ELSE 1>>)
====
