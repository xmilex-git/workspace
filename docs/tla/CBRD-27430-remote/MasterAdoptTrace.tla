--------------------------- MODULE MasterAdoptTrace ----------------------------
(* Trace validation of MasterAdopt against runs of the instrumented cas-fold-v2 build (MAP.md). Events of
   cub_master and of cub_server are ordered by their CLOCK_MONOTONIC stamps; no hidden steps. *)
EXTENDS MasterAdopt, MasterAdoptTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "ToolConnect" /\ ToolConnect(Ev.c)
     \/ Ev.a = "MasterReject" /\ MasterReject(Ev.c)
     \/ Ev.a = "MasterTransfer" /\ MasterTransfer(Ev.c)
     \/ Ev.a = "MasterFree" /\ MasterFree(Ev.c)
     \/ Ev.a = "MasterCrash" /\ MasterCrash
     \/ Ev.a = "MasterRestart" /\ MasterRestart
     \/ Ev.a = "LinkDown" /\ LinkDown
     \/ Ev.a = "LinkUp" /\ LinkUp
     \/ Ev.a = "RecvInsert" /\ RecvInsert(Ev.c, Ev.f)
     \/ Ev.a = "RecvRefuse" /\ RecvRefuse(Ev.c, Ev.f)
     \/ Ev.a = "ChanEnd" /\ ChanEnd(Ev.c)
     \/ Ev.a = "Prep" /\ Prep(Ev.c)
     \/ Ev.a = "AbortPrep" /\ AbortPrep(Ev.c)
     \/ Ev.a = "Commit" /\ Commit(Ev.c)
     \/ Ev.a = "ChanExit" /\ ChanExit(Ev.c)
     \/ Ev.a = "SessUnregister" /\ SessUnregister(Ev.c)
     \/ Ev.a = "SessSignOff" /\ SessSignOff(Ev.c)
     \/ Ev.a = "SessClose" /\ SessClose(Ev.c)
     \/ Ev.a = "LoopExit" /\ LoopExit
     \/ Ev.a = "StopBegin" /\ StopBegin
     \/ Ev.a = "StopShutChannels" /\ StopShutChannels
     \/ Ev.a = "StopShutRegistry" /\ StopShutRegistry
     \/ Ev.a = "StopWaitReg" /\ StopWaitReg
     \/ Ev.a = "StopWaitFinishers" /\ StopWaitFinishers
     \/ Ev.a = "StopJoinFree" /\ StopJoinFree
     \/ Ev.a = "ProcClose" /\ ProcClose

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
================================================================================
