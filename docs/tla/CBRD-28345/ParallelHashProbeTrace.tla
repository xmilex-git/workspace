----------------------- MODULE ParallelHashProbeTrace -----------------------
(* Trace validation: is a parallel probe run the instrumented server recorded
   a behavior of ParallelHashProbe? Each logged event must be the action it
   names, by that process; at the two barriers the leader's logged choice
   (start the Phase 2 of this stage on the workers, go on to the next stage,
   or tear down) must be the model's. The server does not log a probe row:
   the claim and probe steps of Phase 1 and the row steps of the two Phase 2
   stages may happen in between. Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS ParallelHashProbe, ParallelHashProbeTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "StartRun" /\ StartRun /\ (hasLimit1' <=> Ev.lim = 1)
     \/ Ev.a = "WorkerPhase1Finish" /\ WorkerPhase1Finish(Ev.p)
     \/ Ev.a = "WorkerError" /\ WorkerError(Ev.p)
     \/ /\ Ev.a = "LeaderMerge1"
        /\ LeaderMerge1
        /\ \/ Ev.out = "stage1p2" /\ phase' = "Stage1P2"
           \/ Ev.out = "merge2" /\ phase' = "Merge2"
           \/ Ev.out = "teardown" /\ phase' = "Teardown"
     \/ Ev.a = "WorkerStage1P2Finish" /\ WorkerStage1P2Finish(Ev.p)
     \/ /\ Ev.a = "LeaderMerge2"
        /\ LeaderMerge2
        /\ \/ Ev.out = "stage2p2" /\ phase' = "Stage2P2"
           \/ Ev.out = "teardown" /\ phase' = "Teardown"
     \/ Ev.a = "WorkerStage2P2Finish" /\ WorkerStage2P2Finish(Ev.p)
     \/ Ev.a = "LeaderTeardown" /\ LeaderTeardown

Hidden ==
  /\ \/ \E w \in Workers : WorkerPhase1Claim(w)
     \/ \E w \in Workers : WorkerPhase1Probe(w)
     \/ \E w \in Workers : WorkerStage1P2Row(w)
     \/ \E w \in Workers : WorkerStage2P2Row(w)
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
