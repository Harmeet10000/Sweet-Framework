---- MODULE Request ----
EXTENDS Naturals, Sequences, TLC
CONSTANTS EarlyRelease, IgnoreEpoch, DoubleCleanup, BorrowJob
\* Initially admitted, generation 41, one kernel write and one owned commit in flight.
\* 1 finish, 2 disconnect, 3 timeout, 4 shutdown, 5 write done, 6 release
\* notification, 7 broker confirmation, 8 cancel acknowledgement.
VARIABLES outcome, write, notice, confirmed, ack, generation, delivered,
          freed, cleanups, finals, history, jobOwner
vars == <<outcome,write,notice,confirmed,ack,generation,delivered,freed,cleanups,finals,history,jobOwner>>
Init == /\ jobOwner = (IF BorrowJob THEN 41 ELSE 0)
        /\ outcome = 0 /\ write = FALSE /\ notice = FALSE /\ confirmed = FALSE /\ ack = FALSE
        /\ generation = 41 /\ delivered = 0 /\ freed = FALSE
        /\ cleanups = 0 /\ finals = 0 /\ history = <<>>
Step(k) ==
  /\ UNCHANGED jobOwner
  /\ CASE k <= 4 -> outcome = 0
       [] k = 5 -> ~write
       [] k = 6 -> ~notice /\ write
       [] k = 7 -> ~confirmed
       [] k = 8 -> ~ack /\ outcome \in 2..4
  /\ outcome' = IF k <= 4 THEN k ELSE outcome
  /\ generation' = IF k <= 4 THEN 42 ELSE generation
  /\ cleanups' = IF k <= 4 \/ (DoubleCleanup /\ k = 8) THEN cleanups+1 ELSE cleanups
  /\ finals' = IF k = 1 THEN finals+1 ELSE finals
  /\ write' = (write \/ k = 5)
  /\ notice' = (notice \/ k = 6)
  /\ ack' = (ack \/ k = 8)
  /\ confirmed' = (confirmed \/ k = 7)
  /\ delivered' = IF k = 7 /\ (IgnoreEpoch \/ generation = 41) THEN generation ELSE delivered
  /\ freed' = (notice' \/ (EarlyRelease /\ ack'))
  /\ history' = Append(history,k)
Done == outcome # 0 /\ confirmed /\ notice /\ (outcome = 1 \/ ack)
Advance == \E k \in 1..8 : Step(k)
Next == Advance \/ (Done /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)
Retirement == freed = (write /\ notice)
Owned == ~confirmed => (jobOwner = 0 \/ jobOwner = generation)
Delivery == delivered \in {0,41}
Once == /\ cleanups = (IF outcome = 0 THEN 0 ELSE 1)
        /\ finals = (IF outcome = 1 THEN 1 ELSE 0)
Progress == <>Done
Snapshot == PrintT(<<"REQUEST", history, outcome, generation, delivered, cleanups, finals,
                   IF freed THEN 1 ELSE 0, IF confirmed THEN 1 ELSE 0>>)
====
