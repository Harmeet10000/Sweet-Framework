---- MODULE Deadlock ----
VARIABLE n
Init == n = 0
Next == n = 0 /\ n' = 1
====
