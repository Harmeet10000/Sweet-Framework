---- MODULE Jobs ----
EXTENDS Naturals, TLC
CONSTANTS ReuseUnknown, AcceptOld
VARIABLES tx, session, lease, expired, ack, stale
vars == <<tx,session,lease,expired,ack,stale>>
Init == /\ tx = "open" /\ session = "busy" /\ lease = 0 /\ expired = FALSE /\ ack = 0 /\ stale = FALSE
Decide == /\ tx = "open" /\ tx' \in {"committed","rolledback","unknown"}
          /\ session' = IF tx' = "unknown" /\ ~ReuseUnknown THEN "discard" ELSE "clean"
          /\ UNCHANGED <<lease,expired,ack,stale>>
Recover == /\ tx = "unknown" /\ tx' \in {"committed","rolledback"}
           /\ UNCHANGED <<session,lease,expired,ack,stale>>
Start == /\ tx = "committed" /\ lease = 0 /\ lease' = 1
         /\ UNCHANGED <<tx,session,expired,ack,stale>>
Expire == /\ lease = 1 /\ ack = 0 /\ lease' = 2 /\ expired' = TRUE
          /\ UNCHANGED <<tx,session,ack,stale>>
OldAck == /\ expired /\ ack = 0 /\ ~stale /\ stale' = TRUE
          /\ ack' = IF AcceptOld THEN 1 ELSE 0
          /\ UNCHANGED <<tx,session,lease,expired>>
Ack == /\ lease # 0 /\ ack = 0 /\ ack' = lease
       /\ UNCHANGED <<tx,session,lease,expired,stale>>
\* A failed first attempt requeues immediately with a new lease.
Fail == /\ lease = 1 /\ ack = 0 /\ lease' = 2
        /\ UNCHANGED <<tx,session,expired,ack,stale>>
Advance == Decide \/ Recover \/ Start \/ Expire \/ Fail \/ OldAck \/ Ack
Done == tx = "rolledback" \/ ack # 0
Next == Advance \/ (Done /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)
Lease == ack = 0 \/ ack = lease
Isolation == /\ (tx = "unknown" => session = "discard")
             /\ (lease # 0 => tx = "committed")
Witness == /\ (IF stale /\ session = "discard" /\ ack = 2 THEN PrintT("recovered_stale") ELSE TRUE)
           /\ (IF ~expired /\ lease = 2 /\ ack = 2 THEN PrintT("failed_then_retried") ELSE TRUE)
           /\ (IF tx = "rolledback" /\ session = "discard" THEN PrintT("uncertain_rollback") ELSE TRUE)
Progress == <>Done
====
