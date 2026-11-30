----------------------- MODULE ParallelHashBuildTrace -----------------------
(* Trace validation: is a build the instrumented server recorded a behavior of
   ParallelHashBuild? Each logged event must be the action it names, by that
   process, with the logged outcome: at the barrier whether the build spilled,
   and whether Wave B2 runs on the workers and the leader, on the leader alone,
   or not at all; at a slice claim which slice went to whom. The server does
   not log a build row: WorkerWave1Row may happen in between. Accepted iff TLC
   reaches i = Len(TraceLog).

   The 64 radix slices of the server are the keys 1..NK of the model (NK = 64);
   the rows themselves stay abstract (NB = 2, MemBudget = 1). *)
EXTENDS ParallelHashBuild, ParallelHashBuildTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "StartBuild" /\ StartBuild
     \/ Ev.a = "WorkerWave1Finish" /\ WorkerWave1Finish(Ev.p)
     \/ Ev.a = "WorkerBuildError" /\ WorkerBuildError(Ev.p)
     \/ /\ Ev.a = "LeaderBuildMerge"
        /\ (spilled <=> Ev.sp = 1)
        /\ LeaderBuildMerge
        /\ \/ Ev.out = "wave2" /\ phase' = "Wave2" /\ ((Ev.par = 1) <=> (\A w \in Workers : wState'[w] = "Running"))
           \/ Ev.out = "done" /\ phase' = "Done"
           \/ Ev.out = "abort" /\ phase' = "BuildAbort"
     \/ Ev.a = "WorkerWave2Slice" /\ sliceOwner[Ev.s] = Unclaimed /\ WorkerWave2Slice(Ev.p) /\ sliceOwner'[Ev.s] = Ev.p
     \/ Ev.a = "LeaderWave2Slice" /\ sliceOwner[Ev.s] = Unclaimed /\ LeaderWave2Slice /\ sliceOwner'[Ev.s] = LeaderId
     \/ Ev.a = "WorkerWave2Finish" /\ WorkerWave2Finish(Ev.p)
     \/ Ev.a = "LeaderPublish" /\ LeaderPublish /\ published'
     \/ Ev.a = "LeaderAbort" /\ LeaderAbort

Hidden ==
  /\ \E w \in Workers : WorkerWave1Row(w)
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
