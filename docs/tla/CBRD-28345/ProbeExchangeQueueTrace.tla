----------------------- MODULE ProbeExchangeQueueTrace -----------------------
(* Trace validation: is a run the instrumented build recorded a behavior of
   ProbeExchangeQueue? Each logged event must be the action it names, by that
   process, with the logged outcome. The build does not log a thread going to
   sleep on a queue, a worker leaving its loop, or the Phase 2 drain of the
   spilled rows: those steps may happen in between. Accepted iff TLC reaches
   i = Len(TraceLog).

   A row's size is logged in buffer halves (1: at most half a buffer, 2: more
   than half, BufCap + 1: more than a buffer); whether a row hits the resident
   hash table or a spilled partition is decided by the worker and left open. *)
EXTENDS ProbeExchangeQueue, ProbeExchangeQueueTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "StartRun" /\ StartRun /\ (hasLimit1' <=> Ev.lim = 1)
     \/ Ev.a = "LeaderSerialRow" /\ LeaderSerialRow
     \/ Ev.a = "LeaderPromoteSuccess" /\ LeaderPromoteSuccess
     \/ Ev.a = "LeaderPromoteFail" /\ LeaderPromoteFail
     \/ Ev.a = "LeaderAcquireFreeBuf" /\ LeaderAcquireFreeBuf /\ leaderCurBuf' = Ev.b
     \/ /\ Ev.a = "LeaderPackRow"
        /\ ((pendingRow # 0) <=> (Ev.fp = 1))
        /\ LeaderPackRow
        /\ ((pendingRow' # 0) <=> (Ev.pend = 1))
        /\ ((leaderCurBuf' = 0) <=> (Ev.flush = 1))
        /\ (Ev.pend = 1 => pendingSize' = Ev.sz)
        /\ (Ev.flush = 0 => bufBytes'[leaderCurBuf] = bufBytes[leaderCurBuf] + Ev.sz)
        /\ ((Ev.flush = 1 /\ Ev.pend = 0) => (Ev.sz = BufCap + 1 /\ bufOversize'[leaderCurBuf]))
     \/ Ev.a = "LeaderFinishEOF" /\ LeaderFinishEOF
     \/ Ev.a = "LeaderObserveAbort" /\ LeaderObserveAbort
     \/ Ev.a = "LeaderErrorOrCancel" /\ LeaderErrorOrCancel /\ interrupt' = Ev.kind
     \/ Ev.a = "LeaderJoinAndMerge" /\ LeaderJoinAndMerge
     \/ Ev.a = "LeaderTeardown" /\ LeaderTeardown
     \/ Ev.a = "WorkerPopBuf" /\ WorkerPopBuf(Ev.p) /\ wCurBuf'[Ev.p] = Ev.b
     \/ /\ Ev.a = "WorkerProcessBuf"
        /\ wCurBuf[Ev.p] = Ev.b
        /\ ((Ev.drop = 1) <=> (interrupt # "NONE" \/ qAborted))
        /\ WorkerProcessBuf(Ev.p)
        /\ ((Ev.lim = 1) <=> (interrupt = "NONE" /\ interrupt' = "LIMIT"))
     \/ Ev.a = "WorkerError" /\ wCurBuf[Ev.p] = Ev.b /\ WorkerError(Ev.p)

Hidden ==
  /\ \/ LeaderBlockOnFullQ
     \/ \E w \in Workers : WorkerBlockOnEmptyQ(w)
     \/ \E w \in Workers : WorkerExit(w)
     \/ LeaderPhase2Drain
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
