---- MODULE Lifecycle ----
EXTENDS Naturals, Sequences, TLC
CONSTANTS ForwardCleanup, DestroyBusy, FreshDeadline, ReplayConsumed
\* Provider 1 is acquired before its dependent 2. At most one active caller.
VARIABLES phase, acquired, active, deadline, consumed, retried, releases
vars == <<phase,acquired,active,deadline,consumed,retried,releases>>
Init == /\ phase = "boot" /\ acquired = 0 /\ active = FALSE
        /\ deadline = 3 /\ consumed = FALSE /\ retried = FALSE /\ releases = <<>>
Start == /\ phase = "boot" /\ acquired < 2
         /\ acquired' = acquired + 1
         /\ phase' = IF acquired' = 2 THEN "serving" ELSE "boot"
         /\ UNCHANGED <<active, deadline, consumed, retried, releases>>
Admit == /\ phase = "serving" /\ active' = TRUE /\ phase' = "work"
         /\ UNCHANGED <<acquired,deadline,consumed,retried,releases>>
Consume == /\ phase = "work" /\ ~consumed /\ ~retried /\ consumed' = TRUE
           /\ UNCHANGED <<phase,acquired,active,deadline,retried,releases>>
Retry == /\ phase = "work" /\ ~retried /\ (~consumed \/ ReplayConsumed)
         /\ retried' = TRUE /\ deadline' = IF FreshDeadline THEN 4 ELSE deadline
         /\ UNCHANGED <<phase,acquired,active,consumed,releases>>
Stop == /\ phase \in {"boot","serving","work"} /\ phase' = "drain"
        /\ UNCHANGED <<acquired,active,deadline,consumed,retried,releases>>
Finish == /\ phase = "drain" /\ active /\ active' = FALSE
          /\ UNCHANGED <<phase,acquired,deadline,consumed,retried,releases>>
Release == /\ phase = "drain" /\ (~active \/ DestroyBusy) /\ acquired > 0
           /\ releases' = Append(releases, IF ForwardCleanup THEN 1 ELSE acquired)
           /\ acquired' = acquired - 1
           /\ UNCHANGED <<phase,active,deadline,consumed,retried>>
Done == phase = "drain" /\ acquired = 0 /\ ~active
Advance == Start \/ Admit \/ Consume \/ Retry \/ Stop \/ Finish \/ Release
Next == Advance \/ (Done /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)
Lifetime == active => acquired = 2
Order == \A i \in DOMAIN releases : releases[i] = acquired + Len(releases) + 1 - i
Deadline == deadline <= 3
Replay == ~(retried /\ consumed)
Progress == <>Done
Witness == /\ (IF Done /\ retried /\ releases = <<2,1>> THEN PrintT("drained_retry") ELSE TRUE)
           /\ (IF Done /\ releases = <<1>> THEN PrintT("partial_start") ELSE TRUE)
           /\ (IF active /\ consumed /\ phase = "drain" THEN PrintT("busy_drain") ELSE TRUE)
====
