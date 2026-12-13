---- MODULE Publication ----
EXTENDS Naturals, Sequences
CONSTANTS Capacity, EarlyPublish, Unfair
ASSUME Capacity > 0
VARIABLES slots, w, r, pending, observed, fifo
vars == <<slots, w, r, pending, observed, fifo>>
Period == 2 * Capacity
Used == (w + Period - r) % Period
Values == {1, 2}
Init ==
  /\ slots = [i \in 0..(Capacity-1) |-> 0]
  /\ w = 0 /\ r = 0 /\ fifo = <<>>
  /\ pending = 0 /\ observed = 0

\* One producer may have initialized one unpublished slot.
Write(v) ==
  /\ pending = 0 /\ Used < Capacity
  /\ pending' = v
  /\ slots' = [slots EXCEPT ![w % Capacity] = v]
  /\ UNCHANGED <<w, r, observed, fifo>>
Publish(v) ==
  /\ (pending = v \/ (EarlyPublish /\ pending = 0 /\ Used < Capacity))
  /\ w' = (w + 1) % Period
  /\ fifo' = Append(fifo, v)
  /\ pending' = 0
  /\ UNCHANGED <<r, observed, slots>>

\* The consumer retains its slot until the read is complete.
Observe ==
  /\ observed = 0 /\ Used > 0
  /\ observed' = slots[r % Capacity]
  /\ UNCHANGED <<w, r, fifo, slots, pending>>
Release ==
  /\ observed # 0
  /\ observed' = 0 /\ r' = (r + 1) % Period
  /\ fifo' = Tail(fifo)
  /\ UNCHANGED <<w, slots, pending>>

Next == (\E v \in Values : Write(v) \/ Publish(v)) \/ Observe \/ Release
Spec == Init /\ [][Next]_vars /\ WF_vars(Observe) /\ (IF Unfair THEN TRUE ELSE WF_vars(Release))
Published ==
  /\ Used = Len(fifo) /\ Used <= Capacity
  /\ (pending # 0 => Used < Capacity)
  /\ (observed # 0 => (Used > 0 /\ observed = Head(fifo)))
  /\ \A i \in 1..Len(fifo) : slots[(r + i - 1) % Capacity] = fifo[i]
HeadRetires == \A i \in 0..(Period-1) : (r = i /\ Used > 0) ~> (r # i)
====
