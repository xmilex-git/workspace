------------------------- MODULE PageBatchCopyTrace -------------------------
(* Trace validation of PageBatchCopy: runs recorded by an optdebug build of PR #8868
   head c18bdd3fd7 with additive TLATRACE lines (heap_page_collect_visible,
   scan_batch_next_page, qexec_batch_scan_chain).  Each logged event names the action
   it records and its outcome: the page (mapped to its place in the chain), the slot
   the walk starts and ends at, the rows collected, the walk's answer, whether the
   copy was reused and whether the page is still held after the call.  The layout of
   each run's pages (record class per slot) comes from the same build's walk lines
   (PageBatchCopyTraceLayout).  The run has no concurrent writer (MaxW = 0); vacuum,
   a nested statement and the end of the execution are not logged. *)
EXTENDS PageBatchCopy, PageBatchCopyTraceData, PageBatchCopyTraceLayout, Sequences

CONSTANTS TraceLog, PIdx
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ /\ Ev.a = "Open"
        /\ Open
     \/ /\ Ev.a = "NextPage"
        /\ NextPage
        /\ ((Ev.refix = 1) <=> (cur > 0 /\ ~held))
        /\ ((Ev.end = 1) <=> (pc' = "endexec"))
        /\ (Ev.end = 0 => cur' = PIdx[Ev.pg])
     \/ /\ Ev.a = "Collect"
        /\ PIdx[Ev.pg] = cur /\ Ev.from = slot
        /\ Collect
        /\ code' = Ev.code /\ slot' = Ev.slot /\ Cardinality(chunk') = Ev.n
        /\ (held' <=> Ev.held = 1)
        /\ ((copies' = copies) <=> Ev.reuse = 1)
     \/ /\ Ev.a = "EvalDone"
        /\ EvalDone
     \/ /\ Ev.a = "EvalFallback"
        /\ EvalFallback
     \/ /\ Ev.a = "RowPath"
        /\ pc = "rowpath" /\ rowStart = Ev.start /\ (held <=> Ev.held = 1)
        /\ RowPath

Hidden ==
  /\ \/ EvalNested \/ EndExec \/ Vacuum \/ WriteUnlatch
     \/ \E p \in Pages : WriteLatch(p)
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
