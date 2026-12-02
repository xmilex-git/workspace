-------------------------- MODULE ParallelDriveTrace --------------------------
(* Trace validation: is a run of the instrumented head build (92c4c2dce + TLATRACE, MAP.md "Trace validation") a
   behavior of ParallelDrive's rules?  CS mode, the planner in csql.  Nl (qo_nljoin_cost, after the discounts): the
   outer is a scan (scan), a parallel heap scan (rp: qo_scan_runs_parallel), its rows reach 256 (big), divisor > 1
   (div), the outer is an NL (onl) and parallel_driven (odrv), and the NL's parallel_driven (drv).  Mark
   (qo_plan_child_parallel_mark of an NL parent): the parent's parallel_driven, the child is the outer, a scan, a
   parallel heap scan, and the label (block, scan, none). *)
EXTENDS ParallelDrive, ParallelDriveTraceData, Sequences

CONSTANTS TraceLog
VARIABLES i
TVars == <<vars, i>>

Ev == TraceLog[i + 1]

TInit == Init /\ i = 0

\* qo_plan_drives_parallel (head): a heap scan by its pages and rows, an NL by its own parallel_driven; a materialized
\* outer by its list size (not logged: either)
TNl ==
  /\ Ev.a = "Nl"
  /\ (Ev.scan = 1 => Ev.drv = (IF Ev.div = 1 /\ Ev.rp = 1 /\ Ev.big = 1 THEN 1 ELSE 0))
  /\ (Ev.onl = 1 => Ev.drv = (IF Ev.div = 1 /\ Ev.odrv = 1 THEN 1 ELSE 0))
  /\ (Ev.div = 0 => Ev.drv = 0)
\* the dump label of an NL's child: inside a parallel block, a parallel-read driving scan of a serial NL, or nothing
TMark ==
  /\ Ev.a = "Mark"
  /\ (Ev.m = "block" => (Ev.drv = 1 /\ Ev.outer = 1))
  /\ (Ev.m = "scan" => (Ev.drv = 0 /\ Ev.outer = 1 /\ Ev.scan = 1 /\ Ev.rp = 1))
  /\ ((Ev.drv = 1 /\ Ev.outer = 1 /\ Ev.scan = 1) => Ev.m = "block")
  \* a serial NL's outer heap scan read in parallel is labeled when the divisor is above 1; Mark does not log the
  \* divisor, which is above 1 for every Nl of this run (div=1)
  /\ ((Ev.drv = 0 /\ Ev.outer = 1 /\ Ev.scan = 1 /\ Ev.rp = 1) => Ev.m = "scan")

TNext == i < Len(TraceLog) /\ (TNl \/ TMark) /\ i' = i + 1 /\ UNCHANGED vars
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
