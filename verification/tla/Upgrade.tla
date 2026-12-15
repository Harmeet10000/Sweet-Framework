---- MODULE Upgrade ----
\* H1 -> WebSocket 101 Upgrade Body-Smuggling Desync Guard (§11 #8, §25 #1)
\* Distinguishes legitimate pipelined post-101 WS frame bytes (cl=0, ~hasTE, recvEnd > headEnd)
\* from smuggled HTTP/1.1 request body bytes (cl > 0 or hasTE) handed to WsCodec!
EXTENDS Naturals, TLC

CONSTANTS MutantStopAtHead

VARIABLES cl, hasTE, headEnd, recvEnd, cursor, phase, wsBytesConsumed, smuggledBodyToWs

vars == <<cl, hasTE, headEnd, recvEnd, cursor, phase, wsBytesConsumed, smuggledBodyToWs>>

Init ==
    /\ cl \in {0, 2}
    /\ hasTE \in {FALSE, TRUE}
    /\ headEnd = 4
    /\ recvEnd \in {4, 6}       \* 6 = 2 trailing bytes arrived in same recv() as Upgrade head
    /\ cursor = 0
    /\ phase = "ParsingHead"
    /\ wsBytesConsumed = 0
    /\ smuggledBodyToWs = FALSE

CompleteUpgradeHead ==
    /\ phase = "ParsingHead"
    /\ cursor' = headEnd
    /\ IF (~MutantStopAtHead /\ (cl > 0 \/ hasTE))
       THEN phase' = "Rejected400"
       ELSE phase' = "WsOpen"
    /\ UNCHANGED <<cl, hasTE, headEnd, recvEnd, wsBytesConsumed, smuggledBodyToWs>>

\* Once WsOpen, WsCodec consumes any trailing post-head bytes [cursor .. recvEnd)
WsConsumeTrailing ==
    /\ phase = "WsOpen"
    /\ cursor < recvEnd
    /\ wsBytesConsumed' = wsBytesConsumed + (recvEnd - cursor)
    /\ cursor' = recvEnd
    /\ smuggledBodyToWs' = (smuggledBodyToWs \/ cl > 0 \/ hasTE)
    /\ UNCHANGED <<cl, hasTE, headEnd, recvEnd, phase>>

Advance == CompleteUpgradeHead \/ WsConsumeTrailing

Done ==
    \/ phase = "Rejected400"
    \/ (phase = "WsOpen" /\ cursor = recvEnd)

Next == Advance \/ (Done /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ WF_vars(Advance)

\* Pure protocol invariant (zero Mutant* tokens):
\* Upgrade with cl>0 or TE never opens WS, cursor starts at headEnd, and HTTP body bytes never reach WsCodec
NoUpgradeSmuggling ==
    /\ ~smuggledBodyToWs
    /\ (phase = "WsOpen" => (cl = 0 /\ ~hasTE /\ cursor >= headEnd))

Witness ==
    IF (phase = "WsOpen" /\ recvEnd = 6 /\ wsBytesConsumed = 2)
    THEN PrintT("clean_ws_pipelined_frame_consumed")
    ELSE TRUE
====
