---- MODULE Timer ----
EXTENDS Naturals, TLC
CONSTANT SkipDispatch
VARIABLES now, due, cancelled, dispatch, stalled
vars == <<now,due,cancelled,dispatch,stalled>>
Init == /\ now = 0 /\ due \in {1,3,5} /\ cancelled = FALSE /\ dispatch = 0 /\ stalled = FALSE
Tick == /\ now < 7 /\ (now < due \/ dispatch # 0 \/ cancelled)
        /\ now' = now+1 /\ UNCHANGED <<due,cancelled,dispatch,stalled>>
Stall == /\ ~stalled /\ now < due
         /\ now' = now+3 /\ stalled' = TRUE /\ UNCHANGED <<due,cancelled,dispatch>>
Fire == /\ ~SkipDispatch /\ ~cancelled /\ dispatch = 0 /\ now >= due
        /\ dispatch' = now /\ UNCHANGED <<now,due,cancelled,stalled>>
Cancel == /\ ~cancelled /\ dispatch = 0 /\ now <= due
          /\ cancelled' = TRUE /\ UNCHANGED <<now,due,dispatch,stalled>>
Next == Tick \/ Stall \/ Fire \/ Cancel \/ (now >= due /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars /\ WF_vars(Tick) /\ WF_vars(Fire)
Safe == dispatch = 0 \/ (~cancelled /\ dispatch >= due /\ dispatch <= due+2)
Eventually == <>(cancelled \/ dispatch # 0)
Witness == IF due = 5 /\ dispatch > due THEN PrintT("late_dispatch") ELSE TRUE
====
