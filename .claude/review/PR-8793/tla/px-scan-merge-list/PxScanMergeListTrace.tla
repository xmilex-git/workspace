----------------------- MODULE PxScanMergeListTrace -----------------------
(* Trace validation for PxScanMergeList against recorded runs of an
   instrumented optdebug build of PR #8793 (49ea25ec4e).
   The trace starts with a MergeStart event that fixes the initial worker
   tuple presence and dest state from the real run (P51), followed by each
   merge_list_ids action and MergeReturn. TranInterrupt and QueryCleanup
   may fire as Hidden steps (TranInterrupt happens on a sibling thread;
   QueryCleanup happens after merge_list_ids returns). *)
EXTENDS PxScanMergeList, PxScanMergeListTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

StartEv == TraceLog[1]

TInit ==
  /\ Init
  /\ i = 1
  /\ StartEv.a = "MergeStart"
  /\ hasTuples[0] = (StartEv.dest_tuples = 1)
  /\ destInitLive = (StartEv.dest_live = 1)
  /\ destOpen = (StartEv.dest_open = 1)
  /\ hasTuples[1] = (StartEv.t1 = 1)
  /\ hasTuples[2] = (StartEv.t2 = 1)
  /\ hasTuples[3] = (StartEv.t3 = 1)

Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "LoopDestroyEmpty"        /\ LoopDestroyEmpty        /\ idx = Ev.idx
     \/ Ev.a = "LoopTakeFirst"           /\ LoopTakeFirst           /\ idx = Ev.idx
     \/ Ev.a = "LoopConnectOk"           /\ LoopConnectOk           /\ idx = Ev.idx
     \/ Ev.a = "LoopConnectFail"         /\ LoopConnectFail         /\ idx = Ev.idx
     \/ Ev.a = "FinishLoop"              /\ FinishLoop
     \/ Ev.a = "AfterNoTmp"              /\ AfterNoTmp
     \/ Ev.a = "AfterCloseDest"          /\ AfterCloseDest
     \/ Ev.a = "AfterConnectDestOk"      /\ AfterConnectDestOk
     \/ Ev.a = "AfterConnectDestFail"    /\ AfterConnectDestFail
     \/ Ev.a = "AfterMoveToEmptyDestOk"  /\ AfterMoveToEmptyDestOk
     \/ Ev.a = "AfterMoveToEmptyDestOom" /\ AfterMoveToEmptyDestOom
     \/ Ev.a = "MergeReturn"             /\ phase = "done"
        /\ (errCode = "err" <=> Ev.err = 1)
        /\ QueryCleanup

Hidden == TranInterrupt /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
