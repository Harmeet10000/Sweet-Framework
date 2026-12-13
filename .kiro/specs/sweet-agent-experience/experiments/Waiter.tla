---- MODULE Waiter ----
EXTENDS Naturals
CONSTANT IgnoreGeneration
VARIABLES generation, live, delivered, event
vars == <<generation, live, delivered, event>>
Init == /\ generation = 1 /\ live = TRUE /\ delivered = 0 /\ event = "init"
Timeout == /\ generation = 1
           /\ generation' = 2 /\ event' = "timeout"
           /\ UNCHANGED <<live, delivered>>
Complete == /\ live
            /\ live' = FALSE /\ event' = "write_done"
            /\ delivered' = IF IgnoreGeneration \/ generation = 1 THEN generation ELSE 0
            /\ UNCHANGED generation
Next == Timeout \/ Complete \/ (~live /\ generation = 2 /\ UNCHANGED vars)
OriginalOnly == delivered \in {0,1}
====
