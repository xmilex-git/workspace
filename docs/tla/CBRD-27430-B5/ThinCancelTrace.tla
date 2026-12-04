---------------------------- MODULE ThinCancelTrace ----------------------------
(* Trace validation of ThinCancel against real runs of the instrumented cas-fold-v2 build.
   Events from csql (csql_wire.c), a driver-protocol probe and cub_server (cas_csql.cpp,
   cas_dispatch.c, adoption.cpp) are merged by CLOCK_MONOTONIC timestamps into
   ThinCancelTraceData.tla. No hidden steps. *)
EXTENDS ThinCancel, ThinCancelTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
B(x) == IF x THEN 1 ELSE 0

SrvHandleCancelAs(expSid, expCancelled, expHit) ==
  \E m \in cancelNet :
    /\ m.sid = expSid
    /\ B(CancelAcked(m)) = expCancelled
    /\ B(CancelHits(m)) = expHit
    /\ SrvHandleCancelM(m)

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
     \/ Ev.a = "DriverCancel" /\ DriverCancel
     \/ Ev.a = "SrvStart" /\ SrvStartK(Ev.k)
     \/ Ev.a = "SrvPartial" /\ SrvPartial
     \/ Ev.a = "SrvFinishNormal" /\ SrvFinishNormalU(Ev.up = 1)
     \/ Ev.a = "SrvFinishInterrupted" /\ SrvFinishInterrupted
     \/ Ev.a = "SrvHandleCancel" /\ SrvHandleCancelAs(Ev.sid, Ev.cancelled, Ev.hit)

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
================================================================================
