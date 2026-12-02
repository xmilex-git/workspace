---------------------------- MODULE ThinCancelTrace ----------------------------
(* Trace validation of ThinCancel against real runs of the instrumented cas-fold-v2 build.
   Events from csql (csql_wire.c) and cub_server (cas_csql.cpp, adoption.cpp) are merged by
   CLOCK_MONOTONIC timestamps into ThinCancelTraceData.tla. No hidden steps. *)
EXTENDS ThinCancel, ThinCancelTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
B(x) == IF x THEN 1 ELSE 0

SrvHandleCancelAs(expSid, expCancelled) ==
  \E m \in cancelNet :
    /\ m.sid = expSid
    /\ LET sidOk == (m.sid = 1) \/ (Mutant = "no_sid_check")
           execOk == (srvState = "exec") \/ (Mutant = "old_shortcut")
       IN
       /\ B(sidOk /\ execOk) = expCancelled
       /\ cancelNet' = cancelNet \ {m}
       /\ cancelDone' = cancelDone \union {m.id}
       /\ IF sidOk /\ execOk THEN
            /\ tranInt' = TRUE
            /\ intOrigin' = IF m.sid = 2 THEN 99 ELSE m.req
            /\ wrongSidInt' = (wrongSidInt \/ (m.sid = 2))
          ELSE
            /\ UNCHANGED <<tranInt, intOrigin, wrongSidInt>>
    /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                   partialSent, partialRecvd, replySent, srvState, srvReq, nextCid, activeCid,
                   staleInt, wrongReqInt, goodCancel, partialCancel>>

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "SendReq" /\ SendReq
     \/ Ev.a = "RecvPartial" /\ RecvPartial
     \/ Ev.a = "RecvFinal" /\ RecvFinal
     \/ Ev.a = "Sigint" /\ Sigint
     \/ Ev.a = "CancelWakeSend" /\ CancelWakeSend
     \/ Ev.a = "CancelWakeDrop" /\ CancelWakeDrop
     \/ Ev.a = "CancelSend" /\ CancelSend
     \/ Ev.a = "CancelEof" /\ CancelEof
     \/ Ev.a = "SpoofCancel" /\ SpoofCancel
     \/ Ev.a = "SrvStart" /\ SrvStart
     \/ Ev.a = "SrvPartial" /\ SrvPartial
     \/ Ev.a = "SrvFinishNormal" /\ SrvFinishNormal
     \/ Ev.a = "SrvFinishInterrupted" /\ SrvFinishInterrupted
     \/ Ev.a = "SrvHandleCancel" /\ SrvHandleCancelAs(Ev.sid, Ev.cancelled)

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
================================================================================
