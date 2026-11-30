----------------------- MODULE HashJoinPipelineTrace -----------------------
(* Trace validation: is a serial run of a two-stage hash join the instrumented
   server recorded a behavior of HashJoinPipeline? Each logged event must be
   the action it names with the logged outcome: whether the statement has a
   row limit, whether a build spilled and whether it was empty, whether the
   short-circuit was taken, and how the execution ended. The server does not
   log a row: ScanNextRow and the steps of the Phase 2 drain may happen in
   between, and so may the cancel of the environment, which is also how an
   error raised inside the Phase 2 drain is read. Accepted iff TLC reaches
   i = Len(TraceLog).

   The model spills at stage 1 only, so a run whose stage 2 build spilled is
   not one of its behaviors (sp = 0 is required of the second build). *)
EXTENDS HashJoinPipeline, HashJoinPipelineTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "StartExec" /\ StartExec /\ (hasLimit1' <=> Ev.lim = 1)
     \/ /\ Ev.a = "BuildOk" /\ Ev.ord = 1
        /\ ~cancelled
        /\ ((b1Keys = {}) <=> (Ev.rows = 0))
        /\ Build1Ok
        /\ (spill1' <=> Ev.sp = 1)
     \/ /\ Ev.a = "BuildOk" /\ Ev.ord = 2
        /\ ~cancelled
        /\ Ev.sp = 0
        /\ ((b2Keys = {}) <=> (Ev.rows = 0))
        /\ Build2Ok
     \/ Ev.a = "BuildErr" /\ Ev.ord = 1 /\ Build1Err
     \/ Ev.a = "BuildErr" /\ Ev.ord = 2 /\ Build2Err
     \/ Ev.a = "InstallRtf" /\ (ShortCircuit <=> Ev.sc = 1) /\ InstallRtf
     \/ Ev.a = "OpenScan0" /\ OpenScan0
     \/ Ev.a = "ScanRowErr" /\ ScanRowErr
     \/ Ev.a = "ScanEnd" /\ ScanEnd
     \/ Ev.a = "CloseScan0" /\ CloseScan0
     \/ Ev.a = "Teardown" /\ Teardown /\ outcome' = Ev.out

Hidden ==
  /\ \/ ScanNextRow
     \/ Phase2Step
     \/ UserCancel
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
