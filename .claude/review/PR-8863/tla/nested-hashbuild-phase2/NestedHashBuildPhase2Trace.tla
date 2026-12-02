-------------------- MODULE NestedHashBuildPhase2Trace --------------------
(* Trace validation: checks whether real runs recorded by an instrumented
   optdebug build of PR #8863 HEAD 5fa02e7204 (src/query/query_hash_join.c)
   are valid behaviors of NestedHashBuildPhase2.
   Each logged event must match the action it names, its process, and its
   recorded state outcomes; per-row worker inserts (WorkerInsert) and
   per-partition append steps (LeaderAppendStep) run in Hidden between
   logged milestones. Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS NestedHashBuildPhase2, NestedHashBuildPhase2TraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ /\ Ev.a = "StartP2"
        /\ StartP2
        /\ (bsSpilled' <=> Ev.spilled = 1)
        /\ (bsRtfOn' <=> Ev.rtf = 1)
        /\ (wantRtf' <=> Ev.want_rtf = 1)
        /\ ((p1Rows' # {}) <=> Ev.p1 = 1)
        /\ ((resParts' = 0) <=> Ev.res_parts = 0)
     \/ /\ Ev.a = "WorkerError"
        /\ WorkerError(Ev.p)
     \/ /\ Ev.a = "WorkerFinish"
        /\ WorkerFinish(Ev.p)
        /\ ((interrupt # "NONE") <=> Ev.err = 1)
        /\ (Ev.err = 0 => (WorkerHasRows(Ev.p) <=> Ev.rows > 0))
        /\ (Ev.err = 0 => (wRtfOn[Ev.p] <=> Ev.wrtf = 1))
     \/ /\ Ev.a = "LeaderJoinAndMergeRtf"
        /\ LeaderJoinAndMergeRtf
        /\ \/ /\ Ev.out = "append"
              /\ phase' = "AppendLoop"
              /\ (inFilter' <=> Ev.in_filter = 1)
              /\ (bsRtfOn' <=> Ev.rtf = 1)
           \/ /\ Ev.out = "abort"
              /\ phase' = "AbortCleanup"
     \/ /\ Ev.a = "LeaderAppendDone"
        /\ Ev.err = 0
        /\ LeaderAppendDone
        /\ (didFast <=> Ev.fast = 1)
        /\ (didRows <=> Ev.rows = 1)
        /\ (didShrink <=> Ev.shrunk = 1)
        /\ (bsSpilled <=> Ev.spilled = 1)
        /\ (bsRtfOn <=> Ev.rtf = 1)
     \/ /\ Ev.a = "LeaderBuildEnd"
        /\ LeaderBuildEnd
        /\ (bsSpilled' <=> Ev.spilled = 1)
        /\ (bsRtfOn' <=> Ev.rtf = 1)
     \/ /\ Ev.a = "LeaderAbortCleanup"
        /\ LeaderAbortCleanup

Hidden ==
  /\ \/ \E w \in Workers : WorkerInsert(w)
     \/ LeaderAppendStep
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
