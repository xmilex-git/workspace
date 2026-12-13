--------------------------- MODULE LogwrStopTrace ---------------------------
(* Trace validation: is a run the instrumented build recorded a behavior of LogwrStop? convert.py turns the events of
   one cub_server (tools/fold-v2/harness/r716/instrumented.diff) into the actions of the receiver's session L (from
   its LEnter to its sign-off), the stop M, the flushes (the stop's tail flush and every other one) and the hangup
   watch of L's request, each logged in the step it records with the outcome the code took (out=, shutL=, fetchL=).
   The peer's own hangup is not logged; the spec takes it as a hidden step (Hidden).
   The other sessions of the server are not logged (WithN = FALSE): the stop's first phase ends after them. *)
EXTENDS LogwrStop, LogwrStopTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "LEnter" /\ LEnter
     \/ Ev.a = "LReg" /\ LReg /\ lpc' = Ev.out
     \/ Ev.a = "LSet" /\ LSet
     \/ Ev.a = "LWait" /\ LWait
     \/ Ev.a = "LWoken" /\ LWoken
     \/ Ev.a = "LCheck" /\ LCheck /\ lpc' = Ev.out
     \/ Ev.a = "LSend" /\ LSend /\ lpc' = Ev.out
     \/ Ev.a = "LAwait" /\ LAwait /\ lpc' = Ev.out
     \/ Ev.a = "LEnd" /\ LEnd
     \/ Ev.a = "LSignOff" /\ LSignOff
     \/ Ev.a = "MStop" /\ MStop
     \/ Ev.a = "StopRound1" /\ StopRound1 /\ ((Ev.shutL = 1) <=> (lshut' /\ ~lshut))
     \/ Ev.a = "StopDrained1" /\ StopDrained1
     \/ Ev.a = "StopTail" /\ StopTail /\ ((Ev.fetchL = 1) <=> FlushFetch)
     \/ Ev.a = "StopTailDone" /\ StopTailDone
     \/ Ev.a = "StopRound2" /\ StopRound2
     \/ Ev.a = "StopFree" /\ StopFree
     \/ Ev.a = "FFlush" /\ FFlush /\ ((Ev.fetchL = 1) <=> FlushFetch)
     \/ Ev.a = "FEnd" /\ FEnd
     \/ Ev.a = "HFire" /\ HFire
     \/ Ev.a = "HIntr" /\ HIntr
     \/ Ev.a = "HWake" /\ HWake

\* the peer's hangup: the run logs only the watch's sight of it (HFire) or the send or read that failed
Hidden ==
  /\ i' = i
  /\ PHang

TNext == Logged \/ Hidden
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
