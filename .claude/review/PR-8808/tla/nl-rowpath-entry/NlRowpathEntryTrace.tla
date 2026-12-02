------------------------ MODULE NlRowpathEntryTrace ------------------------
(***************************************************************************)
(* Trace validation of the row-path state (xasl->nl_state, PR #8808)       *)
(* against TLATRACE logs of an add-only instrumented optdebug build. One   *)
(* state per scan of a nested-loop chain (lvl 1 = the first scan with an   *)
(* entry, its outer is the chain's first scan). Every logged event must    *)
(* satisfy the guards of NlRowpathEntry: a state begins only when the scan *)
(* and the batches below hold nothing (RpBegin, RowPathSafe), a batch      *)
(* takes its first row only after the states above it were ended           *)
(* (BatchHold), and the batch gets back the rows left of the run (RpEnd).  *)
(***************************************************************************)
EXTENDS Integers, Sequences, NlRowpathEntryTraceData

CONSTANT TraceLog

VARIABLES idx, on, pass, span, nRows, replaying, rp, left, inRow, pend

vars == <<idx, on, pass, span, nRows, replaying, rp, left, inRow, pend>>

MaxL == 12
Lvls == 1..MaxL
Slots == 1..(MaxL + 2)

TInit ==
  /\ idx = 0
  /\ on = [l \in Slots |-> FALSE]
  /\ pass = [l \in Slots |-> FALSE]
  /\ span = [l \in Slots |-> FALSE]
  /\ nRows = [l \in Slots |-> 0]
  /\ replaying = [l \in Slots |-> FALSE]
  /\ rp = [l \in Slots |-> "off"]
  /\ left = [l \in Slots |-> 0]
  /\ inRow = [l \in Slots |-> FALSE]
  /\ pend = [l \in Slots |-> FALSE]

Ev == TraceLog[idx + 1]

RpOn(l) == rp[l] \in {"run", "thru"}

\* qexec_nl_row_path_holds_none: the following scan holds nothing, nor does a scan below it that stays open across
\* its outers' rows
HoldsNone(l) ==
  /\ nRows[l + 1] = 0 /\ ~replaying[l + 1]
  /\ \A x \in (l + 2)..MaxL : (\A y \in (l + 2)..x : span[y]) => nRows[x] = 0

\* qexec_nl_row_path_end_above: the scans a batch of scan l ends when it takes its first row
EndsAbove(i, l) == i = l - 1 \/ (i < l - 1 /\ \A x \in (i + 2)..l : span[x])

StepArm ==
  /\ Ev.a = "Arm"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ ~on[l] /\ nRows[l] = 0
        /\ (Ev.span = 1) => (l > 1 /\ on[l - 1])
        /\ on' = [on EXCEPT ![l] = TRUE]
        /\ pass' = [pass EXCEPT ![l] = (Ev.pass = 1)]
        /\ span' = [span EXCEPT ![l] = (Ev.span = 1)]
        /\ UNCHANGED <<nRows, replaying, rp, left, inRow, pend>>

StepBatchHold ==
  /\ Ev.a = "BatchHold"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ on[l] /\ ~pass[l] /\ ~replaying[l]
        /\ rp[l] = "off"
        /\ Ev.nrows = nRows[l] + 1
        /\ (Ev.nrows = 1) => \A i \in 1..(l - 1) : EndsAbove(i, l) => ~RpOn(i)
        /\ nRows' = [nRows EXCEPT ![l] = Ev.nrows]
        /\ UNCHANGED <<on, pass, span, replaying, rp, left, inRow, pend>>

\* qexec_nl_batch_add: a key with more OIDs than one buffer is not held by a batch that holds no row; no state is
\* touched, the states above stay as they are
StepBigPass ==
  /\ Ev.a = "BigPass"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ on[l] /\ ~pass[l] /\ ~replaying[l]
        /\ rp[l] = "off"
        /\ Ev.nrows = 0 /\ nRows[l] = 0
        /\ UNCHANGED <<on, pass, span, nRows, replaying, rp, left, inRow, pend>>

StepBatchReplay ==
  /\ Ev.a = "BatchReplay"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ on[l] /\ ~replaying[l] /\ nRows[l] >= 1 /\ Ev.nrows = nRows[l]
        /\ ~RpOn(l)
        /\ replaying' = [replaying EXCEPT ![l] = TRUE]
        /\ UNCHANGED <<on, pass, span, nRows, rp, left, inRow, pend>>

StepBatchEnd ==
  /\ Ev.a = "BatchEnd"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ Ev.nrows = nRows[l]
        /\ nRows' = [nRows EXCEPT ![l] = 0]
        /\ replaying' = [replaying EXCEPT ![l] = FALSE]
        /\ UNCHANGED <<on, pass, span, rp, left, inRow, pend>>

StepRpBegin ==
  /\ Ev.a = "RpBegin"
  /\ LET l == Ev.lvl
         thru == (~on[l] \/ pass[l])
     IN /\ l \in Lvls /\ rp[l] = "off"
        /\ nRows[l] = 0 /\ ~replaying[l]
        /\ HoldsNone(l)
        /\ (Ev.thru = 1) = thru
        /\ Ev.left >= 0 /\ (thru => Ev.left = 0)
        /\ rp' = [rp EXCEPT ![l] = IF thru THEN "thru" ELSE "run"]
        /\ left' = [left EXCEPT ![l] = Ev.left]
        /\ inRow' = [inRow EXCEPT ![l] = (Ev.inrow = 1)]
        /\ pend' = [pend EXCEPT ![l] = FALSE]
        /\ UNCHANGED <<on, pass, span, nRows, replaying>>

StepRpNew ==
  /\ Ev.a = "RpNew"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ RpOn(l) /\ ~inRow[l]
        /\ HoldsNone(l)
        /\ IF rp[l] = "run"
             THEN left[l] > 0 /\ Ev.left = left[l] - 1 /\ left' = [left EXCEPT ![l] = Ev.left]
             ELSE UNCHANGED left
        /\ inRow' = [inRow EXCEPT ![l] = TRUE]
        /\ UNCHANGED <<on, pass, span, nRows, replaying, rp, pend>>

StepRpRowEnd ==
  /\ Ev.a = "RpRowEnd"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ RpOn(l) /\ inRow[l]
        /\ HoldsNone(l)
        /\ inRow' = [inRow EXCEPT ![l] = FALSE]
        /\ UNCHANGED <<on, pass, span, nRows, replaying, rp, left, pend>>

StepRpEnd ==
  /\ Ev.a = "RpEnd"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ RpOn(l)
        /\ Ev.reason \in {"above", "passes_on", "run_end", "sq"}
        /\ (Ev.thru = 1) = (rp[l] = "thru")
        /\ (Ev.inrow = 1) = inRow[l]
        /\ rp[l] = "run" =>
             /\ Ev.left = left[l] /\ Ev.skip = left[l] /\ Ev.plain = 1 /\ (Ev.passing = 1) = inRow[l]
        /\ Ev.reason = "run_end" => (rp[l] = "run" /\ left[l] = 0 /\ ~inRow[l])
        /\ rp' = [rp EXCEPT ![l] = "off"]
        /\ left' = [left EXCEPT ![l] = 0]
        /\ inRow' = [inRow EXCEPT ![l] = FALSE]
        /\ pend' = [pend EXCEPT ![l] = inRow[l]]
        /\ UNCHANGED <<on, pass, span, nRows, replaying>>

\* qexec_execute_scan_row_path_ended: the row that was inside the row path when the state was ended returns
StepRpEndedMidRow ==
  /\ Ev.a = "RpEndedMidRow"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ rp[l] = "off" /\ pend[l]
        /\ pend' = [pend EXCEPT ![l] = FALSE]
        /\ UNCHANGED <<on, pass, span, nRows, replaying, rp, left, inRow>>

StepHeldSet ==
  /\ Ev.a = "HeldSet"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ rp[l] = "off" /\ on[l] /\ ~pass[l] /\ replaying[l]
        /\ rp' = [rp EXCEPT ![l] = "held"]
        /\ pend' = [pend EXCEPT ![l] = FALSE]
        /\ UNCHANGED <<on, pass, span, nRows, replaying, left, inRow>>

StepHeldEnd ==
  /\ Ev.a = "HeldEnd"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ rp[l] = "held" /\ replaying[l]
        /\ rp' = [rp EXCEPT ![l] = "off"]
        /\ UNCHANGED <<on, pass, span, nRows, replaying, left, inRow, pend>>

StepAlways ==
  /\ Ev.a = "Always"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ rp[l] = "off" /\ (~on[l] \/ pass[l]) /\ ~on[l + 1]
        /\ rp' = [rp EXCEPT ![l] = "always"]
        /\ UNCHANGED <<on, pass, span, nRows, replaying, left, inRow, pend>>

\* qexec_nl_batch_free: the batch and the state of a scan end with the execution
StepBatchFree ==
  /\ Ev.a = "BatchFree"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls
        /\ (Ev.state >= 2) = RpOn(l)
        /\ rp[l] = "run" => Ev.state = 2 * left[l] + 2 + (IF inRow[l] THEN 1 ELSE 0)
        /\ on' = [on EXCEPT ![l] = FALSE]
        /\ pass' = [pass EXCEPT ![l] = FALSE]
        /\ span' = [span EXCEPT ![l] = FALSE]
        /\ nRows' = [nRows EXCEPT ![l] = 0]
        /\ replaying' = [replaying EXCEPT ![l] = FALSE]
        /\ rp' = [rp EXCEPT ![l] = "off"]
        /\ left' = [left EXCEPT ![l] = 0]
        /\ inRow' = [inRow EXCEPT ![l] = FALSE]
        /\ pend' = [pend EXCEPT ![l] = FALSE]

TNext ==
  /\ idx < Len(TraceLog)
  /\ idx' = idx + 1
  /\ \/ StepArm
     \/ StepBatchHold
     \/ StepBatchReplay
     \/ StepBigPass
     \/ StepBatchEnd
     \/ StepRpBegin
     \/ StepRpNew
     \/ StepRpRowEnd
     \/ StepRpEnd
     \/ StepRpEndedMidRow
     \/ StepHeldSet
     \/ StepHeldEnd
     \/ StepAlways
     \/ StepBatchFree

TSpec == TInit /\ [][TNext]_vars

TraceNotDone == idx < Len(TraceLog)
=============================================================================
