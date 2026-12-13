---- MODULE Ring ----
EXTENDS Naturals, Sequences, TLC
CONSTANTS Capacity, Depth, AliasFull
ASSUME Capacity > 0 /\ Depth > 0
VARIABLES slots, w, r, fifo, drops, result, id, step
vars == <<slots, w, r, fifo, drops, result, id, step>>

\* Index slots modulo capacity, but keep one extra phase in each cursor.
Period == IF AliasFull THEN Capacity ELSE 2 * Capacity
Used == (w + Period - r) % Period
Init == /\ slots = [i \in 0..(Capacity-1) |-> 0]
        /\ w = 0 /\ r = 0 /\ fifo = <<>>
        /\ drops = 0 /\ result = 0 /\ id = 0 /\ step = 0

\* Every attempt has a stable breadth-first history ID. Operation 3 is take.
Attempt(op) ==
  /\ step < Depth
  /\ step' = step + 1
  /\ id' = id * 3 + op
  /\ IF op = 3
     THEN /\ UNCHANGED <<slots, w, drops>>
          /\ IF Used = 0
             THEN /\ result' = 0 /\ UNCHANGED r
             ELSE /\ result' = slots[r % Capacity]
                  /\ r' = (r + 1) % Period
     ELSE /\ UNCHANGED r
          /\ IF Used = Capacity
             THEN /\ result' = 0 /\ drops' = drops + 1 /\ UNCHANGED <<slots, w>>
             ELSE /\ result' = 3 /\ UNCHANGED drops
                  /\ slots' = [slots EXCEPT ![w % Capacity] = op]
                  /\ w' = (w + 1) % Period
  \* Independent logical queue. Never consult it to enable a ring operation.
  /\ fifo' = IF op = 3 THEN (IF fifo = <<>> THEN <<>> ELSE Tail(fifo))
             ELSE IF Len(fifo) = Capacity THEN fifo ELSE Append(fifo, op)

Next == (\E op \in 1..3 : Attempt(op)) \/ (step = Depth /\ UNCHANGED vars)
Agreement ==
  /\ Used = Len(fifo)
  /\ Used <= Capacity
  /\ \A i \in 1..Len(fifo) : slots[(r + i - 1) % Capacity] = fifo[i]
opTaken == id' - 3 * id
Outcome ==
  /\ result' = IF opTaken = 3 THEN (IF fifo = <<>> THEN 0 ELSE Head(fifo))
               ELSE IF Len(fifo) = Capacity THEN 0 ELSE 3
  /\ drops' = IF opTaken # 3 /\ Len(fifo) = Capacity THEN drops + 1 ELSE drops
CorrectEffect == [][Outcome]_vars
Report == PrintT(<<"SWEET", id, result, drops, fifo>>)
====
