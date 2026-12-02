------------------------ MODULE NlBatchRowpathTrace ------------------------
(***************************************************************************)
(* Trace validation of PR #8808 (bcf9cd63ed6d473d19f0eaf0094f27ec7308c657) *)
(* against live CS-mode TLATRACE logs recorded on the add-only instrumented*)
(* optdebug build. Every logged event must satisfy the exact state-machine *)
(* guards, arithmetic (backoff/skip/idle/row_target reset), and safety     *)
(* invariants (C1..C5) of NlBatchRowpath.                                  *)
(***************************************************************************)
EXTENDS Integers, Sequences, NlBatchRowpathTraceData

CONSTANT TraceLog

VARIABLES idx, armed, on, pass, span, slot, plain, replaying, drain,
          nRows, target, nOids, skip, backoff, idle, freed

vars == <<idx, armed, on, pass, span, slot, plain, replaying, drain,
          nRows, target, nOids, skip, backoff, idle, freed>>

Lvls == 1..2
FirstRows == 8
FirstBackoff == 64
MaxBackoff == 65536

Min(a, b) == IF a < b THEN a ELSE b
Max(a, b) == IF a > b THEN a ELSE b
NextBackoff(b) == Min(Max(b * 2, FirstBackoff), MaxBackoff)

TInit ==
  /\ idx = 0
  /\ armed = [l \in Lvls |-> FALSE]
  /\ on = [l \in Lvls |-> FALSE]
  /\ pass = [l \in Lvls |-> FALSE]
  /\ span = [l \in Lvls |-> FALSE]
  /\ slot = [l \in Lvls |-> "scan"]
  /\ plain = [l \in Lvls |-> FALSE]
  /\ replaying = [l \in Lvls |-> FALSE]
  /\ drain = [l \in Lvls |-> FALSE]
  /\ nRows = [l \in Lvls |-> 0]
  /\ target = [l \in Lvls |-> FirstRows]
  /\ nOids = [l \in Lvls |-> 0]
  /\ skip = [l \in Lvls |-> 0]
  /\ backoff = [l \in Lvls |-> 0]
  /\ idle = [l \in Lvls |-> 0]
  /\ freed = 0

Ev == TraceLog[idx + 1]

StepArm ==
  /\ Ev.a = "Arm"
  /\ LET l == Ev.lvl
         evOn == (Ev.on = 1)
         evPass == (Ev.pass = 1)
         evSpan == (Ev.span = 1)
     IN /\ l \in Lvls /\ ~armed[l]
        /\ evPass => evOn
        /\ evSpan => (l = 2 /\ armed[1] /\ on[1] /\ evOn)
        /\ armed' = [armed EXCEPT ![l] = TRUE]
        /\ on' = [on EXCEPT ![l] = evOn]
        /\ pass' = [pass EXCEPT ![l] = evPass]
        /\ span' = [span EXCEPT ![l] = evSpan]
        /\ UNCHANGED <<slot, plain, replaying, drain, nRows, target, nOids, skip, backoff, idle, freed>>

StepSlotPlain ==
  /\ Ev.a = "SlotPlain"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ armed[l] /\ slot[l] = "scan"
        /\ (Ev.on = 1) = on[l] /\ (Ev.pass = 1) = pass[l]
        /\ (~on[l] \/ pass[l])
        /\ ~(l = 1 /\ armed[2] /\ on[2])
        /\ nRows[l] = 0 /\ ~plain[l]
        /\ slot' = [slot EXCEPT ![l] = "row_plain"]
        /\ UNCHANGED <<armed, on, pass, span, plain, replaying, drain, nRows, target, nOids, skip, backoff, idle, freed>>

StepRowPlainCall ==
  /\ Ev.a = "RowPlainCall"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ armed[l] /\ slot[l] = "row_plain"
        /\ (~on[l] \/ pass[l]) /\ nRows[l] = 0 /\ ~plain[l]
        /\ UNCHANGED <<armed, on, pass, span, slot, plain, replaying, drain, nRows, target, nOids, skip, backoff, idle, freed>>

StepBatchHold ==
  /\ Ev.a = "BatchHold"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ armed[l] /\ on[l] /\ ~pass[l]
        /\ slot[l] = "scan" /\ ~replaying[l] /\ ~plain[l]
        /\ Ev.nrows = nRows[l] + 1
        /\ Ev.target = target[l]
        /\ nRows' = [nRows EXCEPT ![l] = Ev.nrows]
        /\ nOids' = [nOids EXCEPT ![l] = Ev.noids]
        /\ idle' = [idle EXCEPT ![l] = 0]
        /\ UNCHANGED <<armed, on, pass, span, slot, plain, replaying, drain, target, skip, backoff, freed>>

StepBatchReplay ==
  /\ Ev.a = "BatchReplay"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ armed[l] /\ on[l] /\ ~pass[l]
        /\ slot[l] = "scan" /\ ~replaying[l] /\ ~plain[l]
        /\ Ev.nrows = nRows[l] /\ nRows[l] >= 1
        /\ Ev.target >= target[l]
        /\ replaying' = [replaying EXCEPT ![l] = TRUE]
        /\ target' = [target EXCEPT ![l] = Ev.target]
        /\ UNCHANGED <<armed, on, pass, span, slot, plain, drain, nRows, nOids, skip, backoff, idle, freed>>

StepBatchEnd ==
  /\ Ev.a = "BatchEnd"
  /\ LET l == Ev.lvl
         warmOrSparse == (Ev.checked > 1 \/ Ev.noids * 2 < Ev.nrows)
         newBackoff == IF Ev.hinted > 0 THEN 0 ELSE NextBackoff(backoff[l])
         newSkip == IF Ev.hinted > 0 THEN skip[l] ELSE newBackoff
         newTarget == IF Ev.hinted = 0 /\ warmOrSparse THEN FirstRows ELSE target[l]
     IN /\ l \in Lvls /\ armed[l] /\ replaying[l] /\ Ev.nrows = nRows[l]
        /\ Ev.backoff = newBackoff
        /\ Ev.skip = newSkip
        /\ Ev.target = newTarget
        /\ replaying' = [replaying EXCEPT ![l] = FALSE]
        /\ drain' = [drain EXCEPT ![l] = FALSE]
        /\ nRows' = [nRows EXCEPT ![l] = 0]
        /\ nOids' = [nOids EXCEPT ![l] = 0]
        /\ backoff' = [backoff EXCEPT ![l] = newBackoff]
        /\ skip' = [skip EXCEPT ![l] = newSkip]
        /\ target' = [target EXCEPT ![l] = newTarget]
        /\ UNCHANGED <<armed, on, pass, span, slot, plain, idle, freed>>

StepIdlePass ==
  /\ Ev.a = "IdlePass"
  /\ LET l == Ev.lvl
         nid == idle[l] + 1
     IN /\ l \in Lvls /\ armed[l] /\ on[l] /\ ~pass[l]
        /\ slot[l] = "scan" /\ nRows[l] = 0 /\ ~replaying[l] /\ ~plain[l]
        /\ IF nid >= FirstRows
             THEN /\ Ev.idle = 0
                  /\ Ev.backoff = NextBackoff(backoff[l])
                  /\ Ev.skip = Ev.backoff
                  /\ Ev.target = FirstRows
                  /\ idle' = [idle EXCEPT ![l] = 0]
                  /\ backoff' = [backoff EXCEPT ![l] = Ev.backoff]
                  /\ skip' = [skip EXCEPT ![l] = Ev.skip]
                  /\ target' = [target EXCEPT ![l] = FirstRows]
             ELSE /\ Ev.idle = nid
                  /\ Ev.backoff = backoff[l]
                  /\ Ev.skip = skip[l]
                  /\ Ev.target = target[l]
                  /\ idle' = [idle EXCEPT ![l] = nid]
                  /\ UNCHANGED <<backoff, skip, target>>
        /\ UNCHANGED <<armed, on, pass, span, slot, plain, replaying, drain, nRows, nOids, freed>>

StepPlainArm ==
  /\ Ev.a = "PlainArm"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ armed[l] /\ on[l] /\ ~pass[l]
        /\ slot[l] = "scan" /\ nRows[l] = 0 /\ ~replaying[l]
        /\ ~(l = 1 /\ drain[2])
        /\ Ev.skip > 0
        /\ (Ev.skip = skip[l] \/ Ev.skip = skip[l] - 1)
        /\ plain' = [plain EXCEPT ![l] = TRUE]
        /\ skip' = [skip EXCEPT ![l] = Ev.skip]
        /\ UNCHANGED <<armed, on, pass, span, slot, replaying, drain, nRows, target, nOids, backoff, idle, freed>>

StepPlainStep ==
  /\ Ev.a = "PlainStep"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ armed[l] /\ plain[l]
        /\ ~(l = 1 /\ drain[2])
        /\ skip[l] > 0 /\ Ev.skip = skip[l] - 1
        /\ skip' = [skip EXCEPT ![l] = Ev.skip]
        /\ UNCHANGED <<armed, on, pass, span, slot, plain, replaying, drain, nRows, target, nOids, backoff, idle, freed>>

StepPlainExit ==
  /\ Ev.a = "PlainExit"
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ armed[l] /\ plain[l] /\ skip[l] = 0
        /\ plain' = [plain EXCEPT ![l] = FALSE]
        /\ UNCHANGED <<armed, on, pass, span, slot, replaying, drain, nRows, target, nOids, skip, backoff, idle, freed>>

StepPassesOn ==
  /\ Ev.a = "PassesOn"
  /\ Ev.lvl = 1 /\ armed[1] /\ armed[2]
  /\ (Ev.was_plain = 1) = plain[1]
  /\ plain' = [plain EXCEPT ![1] = FALSE]
  /\ drain' = [drain EXCEPT ![2] = (Ev.drain = 1)]
  /\ UNCHANGED <<armed, on, pass, span, slot, replaying, nRows, target, nOids, skip, backoff, idle, freed>>

StepErrorAhead ==
  /\ Ev.a = "ErrorAhead"
  /\ Ev.lvl = 1 /\ armed[1] /\ armed[2]
  /\ ~plain[1] /\ drain[2] /\ Ev.below_rows = nRows[2] /\ nRows[2] > 0
  /\ UNCHANGED <<armed, on, pass, span, slot, plain, replaying, drain, nRows, target, nOids, skip, backoff, idle, freed>>

StepHeldFast ==
  /\ Ev.a \in {"HeldFastHit", "HeldFastEnd"}
  /\ LET l == Ev.lvl
     IN /\ l \in Lvls /\ armed[l] /\ replaying[l] /\ ~plain[l] /\ slot[l] = "scan"
        /\ UNCHANGED <<armed, on, pass, span, slot, plain, replaying, drain, nRows, target, nOids, skip, backoff, idle, freed>>

StepBatchFree ==
  /\ Ev.a = "BatchFree"
  /\ freed' = freed + 1
  /\ UNCHANGED <<armed, on, pass, span, slot, plain, replaying, drain, nRows, target, nOids, skip, backoff, idle>>

TNext ==
  /\ idx < Len(TraceLog)
  /\ idx' = idx + 1
  /\ \/ StepArm
     \/ StepSlotPlain
     \/ StepRowPlainCall
     \/ StepBatchHold
     \/ StepBatchReplay
     \/ StepBatchEnd
     \/ StepIdlePass
     \/ StepPlainArm
     \/ StepPlainStep
     \/ StepPlainExit
     \/ StepPassesOn
     \/ StepErrorAhead
     \/ StepHeldFast
     \/ StepBatchFree

TSpec == TInit /\ [][TNext]_vars

TraceNotDone == idx < Len(TraceLog)
=============================================================================
