------------------------- MODULE DirectConnectFdTrace --------------------------
(* Trace validation of DirectConnectFd against real runs of the instrumented cas-fold-v2 build.
   Events from cub_server (adoption.cpp, driver_session.cpp) are ordered by CLOCK_MONOTONIC
   timestamps and renamed to bounded slot/fd indices in DirectConnectFdTraceData.tla. No hidden steps. *)
EXTENDS DirectConnectFd, DirectConnectFdTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
B(x) == IF x THEN 1 ELSE 0

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Accept" /\ Accept(Ev.c, Ev.f)
     \/ Ev.a = "DirectRejectEarly" /\ DirectRejectEarly(Ev.c)
     \/ Ev.a = "DirectPrep" /\ DirectPrep(Ev.c)
     \/ Ev.a = "DirectAbortPrep" /\ DirectAbortPrep(Ev.c)
     \/ Ev.a = "DirectCommit" /\ DirectCommit(Ev.c)
     \/ Ev.a = "ChannelExitAfterTransfer" /\ ChannelExitAfterTransfer(Ev.c)
     \/ Ev.a = "SessUnregister" /\ SessUnregister(Ev.c) /\ B(directSessEnd') = Ev.dse
     \/ Ev.a = "SessFinishClose" /\ SessFinishClose(Ev.c)
     \/ Ev.a = "StopBegin" /\ StopBegin
     \/ Ev.a = "StopShutChannels" /\ StopShutChannels
     \/ Ev.a = "StopShutRegistry" /\ StopShutRegistry
     \/ Ev.a = "StopWaitReg" /\ StopWaitReg
     \/ Ev.a = "StopWaitFinishers" /\ StopWaitFinishers
     \/ Ev.a = "StopJoinChannels" /\ StopJoinChannels

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
================================================================================
