------------------------ MODULE NlRowpathEntry ------------------------
(***************************************************************************)
(* PR #8808 (CBRD-28032): the entry of a join scan goes to its row path    *)
(* by a state kept in the XASL node (xasl->nl_state) instead of looking at *)
(* its batch on every visit. NlBatchRowpath (the same PR before this       *)
(* change) plus the state: rp1 "off" | "run" (a run of rows not held,      *)
(* rpLeft1 rows left, rpIn1 an outer row inside the row path) | "thru" (a  *)
(* scan that never holds a row) | "held" (a held row being joined takes    *)
(* the rows of the following scan at the entry).                           *)
(*                                                                         *)
(* skip1, plain1 and passing1 are the batch fields as the code leaves them *)
(* during a run (stale); what they stand for is AbsSkip / AbsPassing, and  *)
(* AbsSpec says every step is a step of NlBatchRowpath under that mapping. *)
(***************************************************************************)
EXTENDS Integers, FiniteSets

CONSTANTS N0,           \* root rows per execution
          M2,           \* matches per L1 child at L2 (M2 >= 2 exercises next_scan_on fast path)
          FirstRows,    \* QEXEC_NL_BATCH_FIRST_ROWS (code: 8; model: 2)
          FirstBackoff, \* QEXEC_NL_BATCH_FIRST_BACKOFF (code: 64; model: 2)
          MaxBackoff,   \* QEXEC_NL_BATCH_MAX_BACKOFF (code: 65536; model: 4)
          MaxCap1,      \* max row_target for L1 (model: 4)
          Cap2,         \* batch size for L2 (model: 2)
          MaxExec,      \* executions of the cached plan (P70)
          MaxErrors,    \* early stops (LIMIT / abort) allowed across a run
          Mutant        \* "none" | "no_passes_on" | "slot_when_below" | "hold_idle"
                        \* | "grow_target_warm" | "no_clear_nextscan" | "keep_on_restart"
                        \* | "plain_skip_error_defer"
                        \* | "no_end_above" | "begin_ignores_below" | "end_stale_skip"
                        \* | "keep_rp_on_restart" | "held_on_unheld"

\* apalache-type: N0 Int
\* apalache-type: M2 Int
\* apalache-type: FirstRows Int
\* apalache-type: FirstBackoff Int
\* apalache-type: MaxBackoff Int
\* apalache-type: MaxCap1 Int
\* apalache-type: Cap2 Int
\* apalache-type: MaxExec Int
\* apalache-type: MaxErrors Int
\* apalache-type: Mutant Str
\* apalache-type: on1 Bool
\* apalache-type: pass1 Bool
\* apalache-type: on2 Bool
\* apalache-type: span2 Bool
\* apalache-type: kind0 Int -> Str
\* apalache-type: errRow Int
\* apalache-type: exec Int
\* apalache-type: errs Int
\* apalache-type: phase Str
\* apalache-type: next0 Int
\* apalache-type: slot1 Str
\* apalache-type: plain1 Bool
\* apalache-type: passing1 Bool
\* apalache-type: replaying1 Bool
\* apalache-type: rowOpen1 Bool
\* apalache-type: nextScanOn1 Bool
\* apalache-type: b1 Int -> Int
\* apalache-type: n1 Int
\* apalache-type: i1 Int
\* apalache-type: cur1 Int
\* apalache-type: skip1 Int
\* apalache-type: backoff1 Int
\* apalache-type: idle1 Int
\* apalache-type: rowTarget1 Int
\* apalache-type: batchHinted1 Int
\* apalache-type: batchChecked1 Int
\* apalache-type: batchOids1 Int
\* apalache-type: b2 Int -> Int
\* apalache-type: n2 Int
\* apalache-type: i2 Int
\* apalache-type: m2 Int
\* apalache-type: replaying2 Bool
\* apalache-type: drain2 Bool
\* apalache-type: flush2 Bool
\* apalache-type: outerEnded2 Bool
\* apalache-type: aheadErr2 Bool
\* apalache-type: out <<Int, Int>> -> Int
\* apalache-type: lastRow Int
\* apalache-type: lastMatch Int
\* apalache-type: badOrder Bool
\* apalache-type: wastedIdleHolds Int
\* apalache-type: oversizedWarmBatch Bool
\* apalache-type: plainSkipBug Bool
\* apalache-type: slotBug Bool
\* apalache-type: fastHeldHits Int
\* apalache-type: plainEntries Int
\* apalache-type: slotPlainEntries Int
\* apalache-type: idleBackoffCount Int
\* apalache-type: errRaisedEarly Bool
\* apalache-type: rp1 Str
\* apalache-type: rpLeft1 Int
\* apalache-type: rpIn1 Bool
\* apalache-type: rpBug Bool
\* apalache-type: rpRunRows Int
\* apalache-type: rpEndsAbove Int
\* apalache-type: rpHeldHits Int
\* apalache-type: rpRunEnds Int

CInit ==
  /\ N0 = 4
  /\ M2 = 2
  /\ FirstRows = 2
  /\ FirstBackoff = 2
  /\ MaxBackoff = 4
  /\ MaxCap1 = 4
  /\ Cap2 = 2
  /\ MaxExec \in Nat /\ MaxExec >= 1
  /\ MaxErrors \in Nat
  /\ Mutant = "none"

VARIABLES on1, pass1, on2, span2,           \* plan-time batch config for L1 and L2
          kind0, errRow,                    \* per-root-row lookup class and optional error row
          exec, errs, phase,                \* execution count, early stops, "run" | "done" | "error" | "stopped"
          next0,                            \* next root row (1..N0+1)
          slot1,                            \* func_vector[1]: "scan" | "row_plain"
          plain1, passing1, replaying1, rowOpen1, nextScanOn1,
          b1, n1, i1, cur1,                 \* L1 held batch rows, count, replay index, current active outer row
          skip1, backoff1, idle1, rowTarget1,
          batchHinted1, batchChecked1, batchOids1,
          b2, n2, i2, m2,                   \* L2 held rows (carrying root id), count, replay index, next match 1..M2+1
          replaying2, drain2, flush2, outerEnded2, aheadErr2,
          out, lastRow, lastMatch, badOrder,
          wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
          fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount,
          errRaisedEarly,
          rp1, rpLeft1, rpIn1,              \* xasl->nl_state of L1: state, rows left of the run, outer row inside
          rpBug, rpRunRows, rpEndsAbove, rpHeldHits, rpRunEnds

cfgVars == <<on1, pass1, on2, span2, kind0, errRow>>
l1Vars == <<slot1, plain1, passing1, replaying1, rowOpen1, nextScanOn1,
            b1, n1, i1, cur1, skip1, backoff1, idle1, rowTarget1,
            batchHinted1, batchChecked1, batchOids1>>
l2Vars == <<b2, n2, i2, m2, replaying2, drain2, flush2, outerEnded2, aheadErr2>>
obsVars == <<out, lastRow, lastMatch, badOrder, wastedIdleHolds, oversizedWarmBatch,
             plainSkipBug, slotBug, fastHeldHits, plainEntries, slotPlainEntries,
             idleBackoffCount, errRaisedEarly>>
rpVars == <<rp1, rpLeft1, rpIn1, rpBug, rpRunRows, rpEndsAbove, rpHeldHits, rpRunEnds>>
vars == <<on1, pass1, on2, span2, kind0, errRow, exec, errs, phase, next0,
          slot1, plain1, passing1, replaying1, rowOpen1, nextScanOn1,
          b1, n1, i1, cur1, skip1, backoff1, idle1, rowTarget1,
          batchHinted1, batchChecked1, batchOids1,
          b2, n2, i2, m2, replaying2, drain2, flush2, outerEnded2, aheadErr2,
          out, lastRow, lastMatch, badOrder, wastedIdleHolds, oversizedWarmBatch,
          plainSkipBug, slotBug, fastHeldHits, plainEntries, slotPlainEntries,
          idleBackoffCount, errRaisedEarly,
          rp1, rpLeft1, rpIn1, rpBug, rpRunRows, rpEndsAbove, rpHeldHits, rpRunEnds>>

Roots == 1..N0
Matches == 1..M2
AllItems == Roots \X Matches
Kinds == {"idle", "warm", "cold", "big"}

Min(a, b) == IF a < b THEN a ELSE b
Max(a, b) == IF a > b THEN a ELSE b

\* Rows that must be emitted if execution runs to completion (all rows before errRow, or all if errRow = 0)
ValidLimit == IF errRow = 0 THEN N0 ELSE errRow - 1
ValidItems == {x \in AllItems : x[1] <= ValidLimit}

\* Config pairs permitted by qexec_nl_batch_arm
ValidPlan ==
  /\ on1 \in BOOLEAN /\ pass1 \in BOOLEAN /\ on2 \in BOOLEAN /\ span2 \in BOOLEAN
  /\ pass1 => on1
  /\ span2 => (on1 /\ on2)

FreshExecState ==
  /\ phase = "run"
  /\ next0 = 1
  /\ slot1 = "scan"
  /\ plain1 = FALSE /\ passing1 = FALSE /\ replaying1 = FALSE /\ rowOpen1 = FALSE /\ nextScanOn1 = FALSE
  /\ b1 = [k \in 1..MaxCap1 |-> 0] /\ n1 = 0 /\ i1 = 0 /\ cur1 = 0
  /\ skip1 = 0 /\ backoff1 = 0 /\ idle1 = 0 /\ rowTarget1 = FirstRows
  /\ batchHinted1 = 0 /\ batchChecked1 = 0 /\ batchOids1 = 0
  /\ b2 = [k \in 1..Cap2 |-> 0] /\ n2 = 0 /\ i2 = 0 /\ m2 = 0
  /\ replaying2 = FALSE /\ drain2 = FALSE /\ flush2 = FALSE /\ outerEnded2 = FALSE /\ aheadErr2 = FALSE
  /\ out = [x \in AllItems |-> 0]
  /\ lastRow = 0 /\ lastMatch = 0 /\ badOrder = FALSE
  /\ wastedIdleHolds = 0 /\ oversizedWarmBatch = FALSE /\ plainSkipBug = FALSE /\ slotBug = FALSE
  /\ fastHeldHits = 0 /\ plainEntries = 0 /\ slotPlainEntries = 0 /\ idleBackoffCount = 0
  /\ errRaisedEarly = FALSE
  /\ rp1 = "off" /\ rpLeft1 = 0 /\ rpIn1 = FALSE
  /\ rpBug = FALSE /\ rpRunRows = 0 /\ rpEndsAbove = 0 /\ rpHeldHits = 0 /\ rpRunEnds = 0

ResetExecState ==
  /\ phase' = "run"
  /\ next0' = 1
  /\ slot1' = "scan"
  /\ plain1' = FALSE /\ passing1' = FALSE /\ replaying1' = FALSE /\ rowOpen1' = FALSE /\ nextScanOn1' = FALSE
  /\ b1' = [k \in 1..MaxCap1 |-> 0] /\ n1' = 0 /\ i1' = 0 /\ cur1' = 0
  /\ skip1' = 0 /\ backoff1' = 0 /\ idle1' = 0 /\ rowTarget1' = FirstRows
  /\ batchHinted1' = 0 /\ batchChecked1' = 0 /\ batchOids1' = 0
  /\ b2' = [k \in 1..Cap2 |-> 0] /\ n2' = 0 /\ i2' = 0 /\ m2' = 0
  /\ replaying2' = FALSE /\ drain2' = FALSE /\ flush2' = FALSE /\ outerEnded2' = FALSE /\ aheadErr2' = FALSE
  /\ out' = [x \in AllItems |-> 0]
  /\ lastRow' = 0 /\ lastMatch' = 0 /\ badOrder' = FALSE
  /\ wastedIdleHolds' = 0 /\ oversizedWarmBatch' = FALSE /\ plainSkipBug' = FALSE /\ slotBug' = FALSE
  /\ fastHeldHits' = 0 /\ plainEntries' = 0 /\ slotPlainEntries' = 0 /\ idleBackoffCount' = 0
  /\ errRaisedEarly' = FALSE
  \* qexec_nl_batch_free resets xasl->nl_state
  /\ IF Mutant = "keep_rp_on_restart"
       THEN UNCHANGED <<rp1, rpLeft1, rpIn1>>
       ELSE rp1' = "off" /\ rpLeft1' = 0 /\ rpIn1' = FALSE
  /\ rpBug' = FALSE /\ rpRunRows' = 0 /\ rpEndsAbove' = 0 /\ rpHeldHits' = 0 /\ rpRunEnds' = 0

Init ==
  /\ ValidPlan
  /\ kind0 \in [Roots -> Kinds]
  /\ errRow \in 0..N0
  /\ exec = 1
  /\ errs = 0
  /\ FreshExecState

\* Helper: emit one match <<r, m>> in order
Emit(r, m) ==
  /\ out' = [out EXCEPT ![<<r, m>>] = @ + 1]
  /\ badOrder' = (badOrder \/ (r < lastRow) \/ (r = lastRow /\ m <= lastMatch))
  /\ lastRow' = r
  /\ lastMatch' = m

\* Helper: update backoff and row_target at end of a batch with hinted = 0
NextBackoff(b) == Min(Max(b * 2, FirstBackoff), MaxBackoff)


\* the entry of L1 takes its outer rows by the state, without looking at the batch
RpRows == rp1 \in {"run", "thru"}
\* what the batch fields stand for while a run keeps them in the state
AbsSkip == IF rp1 = "run" THEN rpLeft1 ELSE skip1
AbsPassing == IF rp1 = "run" THEN rpIn1 ELSE passing1

\* =========================================================================
\* L2 actions (inner scan of L1): either direct (on2 = FALSE) or batched
\* =========================================================================

\* L1 is currently open on row cur1 > 0 with nextScanOn1 = FALSE and hands cur1 to L2.
\* Case A: L2 does not batch (on2 = FALSE) -> L2 starts emitting cur1's matches (m2 = 1),
\* setting nextScanOn1 = TRUE (emit match 1 now, remaining matches via subsequent calls).
L2DirectStart ==
  /\ phase = "run" /\ ~on2 /\ cur1 > 0 /\ ~nextScanOn1 /\ m2 = 0
  /\ Emit(cur1, 1)
  /\ UNCHANGED rpVars
  /\ m2' = 2
  /\ nextScanOn1' = TRUE
  /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                 slot1, plain1, passing1, replaying1, rowOpen1,
                 b1, n1, i1, cur1, skip1, backoff1, idle1, rowTarget1,
                 batchHinted1, batchChecked1, batchOids1,
                 b2, n2, i2, replaying2, drain2, flush2, outerEnded2, aheadErr2,
                 wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                 fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>


\* L2 (direct or replaying) emits next match m2 <= M2 when called via nextScanOn1 = TRUE.
\* Models qexec_execute_scan entry fast-path when replaying1 /\ rowOpen1 (lines 14920-14932)
\* or plain1 entry (line 14949) or slot1 = "row_plain".
L2EmitNext ==
  /\ phase = "run"
  /\ IF on2
       THEN replaying2 /\ i2 >= 1 /\ i2 <= n2 /\ m2 >= 1 /\ m2 <= M2 /\ (nextScanOn1 \/ drain2 \/ outerEnded2)
       ELSE nextScanOn1 /\ cur1 > 0 /\ m2 >= 1 /\ m2 <= M2
  /\ IF on2 /\ (drain2 \/ outerEnded2) /\ plain1
       THEN /\ plainSkipBug' = TRUE
            /\ UNCHANGED <<m2, out, lastRow, lastMatch, badOrder,
                           fastHeldHits, plainEntries, slotPlainEntries>>
       ELSE /\ plainSkipBug' = plainSkipBug
            /\ LET r == IF on2 THEN b2[i2] ELSE cur1
               IN Emit(r, m2)
            /\ m2' = m2 + 1
            /\ fastHeldHits' = IF (slot1 = "scan" /\ ~plain1 /\ replaying1 /\ rowOpen1 /\ nextScanOn1)
                               THEN fastHeldHits + 1 ELSE fastHeldHits
            /\ plainEntries' = IF (slot1 = "scan" /\ plain1) THEN plainEntries + 1 ELSE plainEntries
            /\ slotPlainEntries' = IF slot1 = "row_plain" THEN slotPlainEntries + 1 ELSE slotPlainEntries
  \* qexec_execute_scan_by_batch: a held row whose rows keep coming up sets the state; the entry then takes them
  /\ rp1' = IF /\ rp1 = "off" /\ slot1 = "scan" /\ ~plain1 /\ on1 /\ ~pass1 /\ nextScanOn1
                /\ ~(on2 /\ outerEnded2)
                /\ (Mutant = "held_on_unheld" \/ (~passing1 /\ replaying1 /\ rowOpen1))
             THEN "held" ELSE rp1
  /\ rpHeldHits' = IF rp1 = "held" THEN rpHeldHits + 1 ELSE rpHeldHits
  /\ rpBug' = (rpBug \/ (on2 /\ (drain2 \/ outerEnded2) /\ rp1 /= "off"))
  /\ UNCHANGED <<rpLeft1, rpIn1, rpRunRows, rpEndsAbove, rpRunEnds>>
  /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                 slot1, plain1, passing1, replaying1, rowOpen1, nextScanOn1,
                 b1, n1, i1, cur1, skip1, backoff1, idle1, rowTarget1,
                 batchHinted1, batchChecked1, batchOids1,
                 b2, n2, i2, replaying2, drain2, flush2, outerEnded2, aheadErr2,
                 wastedIdleHolds, oversizedWarmBatch, slotBug,
                 idleBackoffCount, errRaisedEarly>>


\* L2 (direct) finishes cur1 (m2 > M2) and returns S_END to L1.
\* A row inside the row path by the state ends there: the state leaves the row, the batch is not touched.
L2DirectEnd ==
  /\ phase = "run" /\ ~on2 /\ cur1 > 0 /\ nextScanOn1 /\ m2 > M2
  /\ m2' = 0
  /\ nextScanOn1' = IF (Mutant = "no_clear_nextscan" /\ slot1 = "scan" /\ ~plain1 /\ replaying1 /\ rowOpen1)
                    THEN TRUE ELSE FALSE
  /\ IF replaying1 /\ rowOpen1
       THEN /\ rowOpen1' = FALSE /\ i1' = i1 + 1 /\ cur1' = 0 /\ passing1' = FALSE /\ plain1' = plain1
       ELSE /\ cur1' = 0 /\ rowOpen1' = FALSE /\ i1' = i1
            /\ passing1' = IF RpRows THEN passing1 ELSE FALSE
            /\ plain1' = IF (~RpRows /\ slot1 = "scan" /\ ~plain1 /\ on1 /\ ~pass1 /\ skip1 > 0)
                         THEN TRUE ELSE plain1
  \* qexec_execute_scan, QEXEC_NL_ROW_PATH_HELD_ROW: S_END from the following scan ends the state
  /\ rp1' = IF rp1 = "held" THEN "off" ELSE rp1
  /\ rpIn1' = IF RpRows THEN FALSE ELSE rpIn1
  /\ UNCHANGED <<rpLeft1, rpBug, rpRunRows, rpEndsAbove, rpHeldHits, rpRunEnds>>
  /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                 slot1, replaying1, b1, n1, skip1, backoff1, idle1, rowTarget1,
                 batchHinted1, batchChecked1, batchOids1,
                 b2, n2, i2, replaying2, drain2, flush2, outerEnded2, aheadErr2,
                 out, lastRow, lastMatch, badOrder, wastedIdleHolds, oversizedWarmBatch,
                 plainSkipBug, slotBug, fastHeldHits, plainEntries, slotPlainEntries,
                 idleBackoffCount, errRaisedEarly>>

\* L2 batches (on2 = TRUE). L1 hands cur1 to L2; L2 holds cur1 in b2.
\* The first row a batch takes ends the state of its outer (qexec_nl_row_path_end_above in qexec_nl_batch_add):
\* the batch gets back the rows left of the run (skip), plain and whether an outer row is inside the row path.
\* A state still on when L2 returns S_END (rpStill) takes the short return of qexec_execute_scan: no flush.
L2BatchAdd ==
  /\ phase = "run" /\ on2 /\ cur1 > 0 /\ ~nextScanOn1 /\ ~replaying2 /\ ~drain2 /\ ~outerEnded2 /\ n2 < Cap2
  /\ LET nn2 == n2 + 1
         nb2 == [b2 EXCEPT ![nn2] = cur1]
         endNow == (n2 = 0 /\ rp1 /= "off" /\ Mutant /= "no_end_above")
         runEnd == (endNow /\ rp1 = "run")
         rpStill == (RpRows /\ ~endNow)
         sk == IF runEnd THEN (IF Mutant = "end_stale_skip" THEN skip1 ELSE rpLeft1) ELSE skip1
         pl == IF runEnd THEN TRUE ELSE plain1
         pa == IF runEnd THEN rpIn1 ELSE passing1
     IN /\ rp1' = IF endNow THEN "off" ELSE rp1
        /\ rpLeft1' = IF endNow THEN 0 ELSE rpLeft1
        /\ rpEndsAbove' = IF endNow THEN rpEndsAbove + 1 ELSE rpEndsAbove
        /\ UNCHANGED <<rpRunRows, rpHeldHits, rpRunEnds>>
        /\ IF nn2 = Cap2
             THEN \* batch closes immediately and emits first match of b2[1]
                  /\ b2' = nb2 /\ n2' = nn2 /\ replaying2' = TRUE /\ i2' = 1 /\ m2' = 2
                  /\ nextScanOn1' = TRUE
                  /\ Emit(nb2[1], 1)
                  /\ skip1' = sk /\ plain1' = pl /\ passing1' = pa
                  /\ rpIn1' = IF endNow THEN FALSE ELSE rpIn1
                  /\ rpBug' = rpBug
                  /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                                 slot1, replaying1, rowOpen1,
                                 b1, n1, i1, cur1, backoff1, idle1, rowTarget1,
                                 batchHinted1, batchChecked1, batchOids1,
                                 drain2, flush2, outerEnded2, aheadErr2,
                                 wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                                 fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>
             ELSE \* held, L2 returns S_END to L1
                  /\ b2' = nb2 /\ n2' = nn2
                  /\ IF ~span2
                       THEN IF slot1 = "row_plain"
                              THEN \* BUG under mutant slot_when_below: row_plain skips outer_body flush
                                   /\ slotBug' = TRUE /\ rpBug' = rpBug /\ rpIn1' = rpIn1
                                   /\ cur1' = 0 /\ passing1' = FALSE /\ rowOpen1' = FALSE /\ i1' = i1
                                   /\ UNCHANGED <<replaying2, i2, m2, flush2, outerEnded2, plain1, skip1, nextScanOn1,
                                                  out, lastRow, lastMatch, badOrder>>
                            ELSE IF rpStill
                              THEN \* BUG: the entry returned by the state, the flush of a batch that does not stay
                                   \* open across its outer's rows was skipped
                                   /\ rpBug' = TRUE /\ slotBug' = slotBug /\ rpIn1' = FALSE
                                   /\ cur1' = 0 /\ rowOpen1' = FALSE /\ i1' = i1
                                   /\ UNCHANGED <<replaying2, i2, m2, flush2, outerEnded2, plain1, skip1, passing1,
                                                  nextScanOn1, out, lastRow, lastMatch, badOrder>>
                              ELSE \* qexec_execute_scan_outer_end (through qexec_execute_scan_row_path_ended when
                                   \* the state was ended by this row): non-span flushes L2 right now
                                   /\ slotBug' = slotBug /\ rpBug' = rpBug
                                   /\ rpIn1' = IF endNow THEN FALSE ELSE rpIn1
                                   /\ flush2' = TRUE /\ replaying2' = TRUE /\ i2' = 1 /\ m2' = 2
                                   /\ outerEnded2' = TRUE
                                   /\ plain1' = IF Mutant = "no_passes_on" THEN pl ELSE FALSE
                                   /\ skip1' = sk /\ passing1' = pa
                                   /\ Emit(nb2[1], 1)
                                   /\ UNCHANGED <<cur1, rowOpen1, i1, nextScanOn1>>
                       ELSE \* span2 = TRUE: L1 finishes cur1 while L2 stays open
                            /\ slotBug' = slotBug /\ rpBug' = rpBug
                            /\ rpIn1' = IF (endNow \/ rpStill) THEN FALSE ELSE rpIn1
                            /\ IF replaying1 /\ rowOpen1
                                 THEN /\ rowOpen1' = FALSE /\ i1' = i1 + 1 /\ cur1' = 0 /\ passing1' = FALSE
                                      /\ plain1' = pl /\ skip1' = sk
                                 ELSE IF rpStill
                                   THEN /\ cur1' = 0 /\ rowOpen1' = FALSE /\ i1' = i1
                                        /\ UNCHANGED <<passing1, plain1, skip1>>
                                   ELSE /\ cur1' = 0 /\ passing1' = FALSE /\ rowOpen1' = FALSE /\ i1' = i1
                                        /\ skip1' = sk
                                        /\ plain1' = IF (slot1 = "scan" /\ ~pl /\ on1 /\ ~pass1 /\ sk > 0
                                                         /\ ~drain2 /\ ~outerEnded2)
                                                     THEN TRUE ELSE pl
                            /\ UNCHANGED <<replaying2, i2, m2, flush2, outerEnded2, nextScanOn1,
                                           out, lastRow, lastMatch, badOrder>>
                  /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                                 slot1, replaying1, b1, n1, backoff1, idle1, rowTarget1,
                                 batchHinted1, batchChecked1, batchOids1,
                                 drain2, aheadErr2, wastedIdleHolds, oversizedWarmBatch,
                                 plainSkipBug, fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount,
                                 errRaisedEarly>>

\* L2 advances to next held row in b2 while replaying2 = TRUE and m2 > M2
L2ReplayAdvance ==
  /\ phase = "run" /\ on2 /\ replaying2 /\ m2 > M2
  \* S_END from the following scan ends the state of a held row being joined (QEXEC_NL_ROW_PATH_HELD_ROW)
  /\ rp1' = IF (i2 >= n2 /\ rp1 = "held") THEN "off" ELSE rp1
  /\ rpIn1' = IF (i2 >= n2 /\ RpRows) THEN FALSE ELSE rpIn1
  /\ rpBug' = (rpBug \/ ((drain2 \/ outerEnded2) /\ rp1 /= "off"))
  /\ UNCHANGED <<rpLeft1, rpRunRows, rpEndsAbove, rpHeldHits, rpRunEnds>>
  /\ IF i2 < n2
       THEN \* open next held row b2[i2 + 1] and emit its match 1
            /\ IF (drain2 \/ outerEnded2) /\ plain1
                 THEN \* BUG under mutant no_passes_on: L1 entered plain path instead of draining L2!
                      /\ plainSkipBug' = TRUE
                      /\ UNCHANGED <<i2, m2, out, lastRow, lastMatch, badOrder>>
                 ELSE /\ plainSkipBug' = plainSkipBug
                      /\ i2' = i2 + 1 /\ m2' = 2
                      /\ Emit(b2[i2 + 1], 1)
            /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                           slot1, plain1, passing1, replaying1, rowOpen1, nextScanOn1,
                           b1, n1, i1, cur1, skip1, backoff1, idle1, rowTarget1,
                           batchHinted1, batchChecked1, batchOids1,
                           b2, n2, replaying2, drain2, flush2, outerEnded2, aheadErr2,
                           wastedIdleHolds, oversizedWarmBatch, slotBug,
                           fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>
       ELSE \* L2 finished all held rows in b2!
            IF (drain2 \/ outerEnded2) /\ plain1
              THEN /\ plainSkipBug' = TRUE
                   /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                                  l1Vars, l2Vars, out, lastRow, lastMatch, badOrder,
                                  wastedIdleHolds, oversizedWarmBatch, slotBug,
                                  fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>
              ELSE /\ plainSkipBug' = plainSkipBug
                   /\ b2' = [k \in 1..Cap2 |-> 0] /\ n2' = 0 /\ i2' = 0 /\ m2' = 0
                   /\ replaying2' = FALSE /\ flush2' = FALSE /\ drain2' = FALSE /\ outerEnded2' = FALSE
                   /\ IF aheadErr2
                        THEN \* deferred error raised now that all held rows have been emitted!
                             /\ aheadErr2' = FALSE /\ phase' = "error"
                             /\ nextScanOn1' = FALSE /\ cur1' = 0 /\ passing1' = FALSE /\ rowOpen1' = FALSE
                             /\ UNCHANGED <<slot1, plain1, replaying1, b1, n1, i1,
                                            skip1, backoff1, idle1, rowTarget1,
                                            batchHinted1, batchChecked1, batchOids1>>
                        ELSE /\ aheadErr2' = FALSE /\ phase' = phase
                             /\ nextScanOn1' = IF (Mutant = "no_clear_nextscan" /\ ~drain2 /\ ~outerEnded2
                                                   /\ slot1 = "scan" /\ ~plain1 /\ replaying1 /\ rowOpen1)
                                               THEN TRUE ELSE FALSE
                             /\ IF drain2
                                  THEN \* finished draining L2 after L1 batch end or root end
                                       /\ UNCHANGED <<slot1, plain1, passing1, replaying1, rowOpen1,
                                                      b1, n1, i1, cur1, skip1, backoff1, idle1, rowTarget1,
                                                      batchHinted1, batchChecked1, batchOids1>>
                                  ELSE IF replaying1 /\ rowOpen1
                                    THEN /\ rowOpen1' = FALSE /\ i1' = i1 + 1 /\ cur1' = 0 /\ passing1' = FALSE
                                         /\ UNCHANGED <<slot1, plain1, replaying1, b1, n1,
                                                        skip1, backoff1, idle1, rowTarget1,
                                                        batchHinted1, batchChecked1, batchOids1>>
                                    ELSE /\ cur1' = 0 /\ passing1' = FALSE /\ rowOpen1' = FALSE /\ i1' = i1
                                         /\ plain1' = IF (slot1 = "scan" /\ ~plain1 /\ on1 /\ ~pass1 /\ skip1 > 0)
                                                      THEN TRUE ELSE plain1
                                         /\ UNCHANGED <<slot1, replaying1, b1, n1,
                                                        skip1, backoff1, idle1, rowTarget1,
                                                        batchHinted1, batchChecked1, batchOids1>>
                   /\ UNCHANGED <<cfgVars, exec, errs, next0,
                                  out, lastRow, lastMatch, badOrder,
                                  wastedIdleHolds, oversizedWarmBatch, slotBug,
                                  fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>


\* =========================================================================
\* L1 actions: arrival of a new outer row next0 <= N0 (when L1 is idle)
\* =========================================================================
L1Idle ==
  /\ phase = "run" /\ cur1 = 0 /\ ~nextScanOn1 /\ ~replaying1 /\ ~replaying2 /\ ~drain2 /\ ~outerEnded2


\* A new outer row at the entry of L1 while its state is on (qexec_execute_scan): one test, a decrement, the row
\* path. A run with no row left gives the batch back its fields (qexec_nl_row_path_end) and, in the same call,
\* qexec_execute_scan_by_batch leaves the run (plain = false); the next step takes the row by the batch.
\* A value error of the row goes up at once: nothing is held below (RowPathSafe).
L1NextOuterRowPath ==
  /\ L1Idle /\ next0 <= N0 /\ ~(next0 = errRow /\ n1 > 0) /\ RpRows
  /\ IF rp1 = "run" /\ rpLeft1 = 0
       THEN \* the old spec raises the error of an error row before it leaves the run: the same here
            /\ rp1' = "off" /\ rpLeft1' = 0 /\ rpIn1' = FALSE /\ rpRunEnds' = rpRunEnds + 1
            /\ skip1' = IF Mutant = "end_stale_skip" THEN skip1 ELSE 0
            /\ passing1' = rpIn1
            /\ plain1' = (next0 = errRow)
            /\ IF next0 = errRow /\ n2 = 0
                 THEN phase' = "error" /\ errRaisedEarly' = FALSE
                 ELSE UNCHANGED <<phase, errRaisedEarly>>
            /\ UNCHANGED <<rpBug, rpRunRows, rpEndsAbove, rpHeldHits>>
            /\ UNCHANGED <<cfgVars, exec, errs, next0,
                           slot1, replaying1, rowOpen1, nextScanOn1,
                           b1, n1, i1, cur1, backoff1, idle1, rowTarget1,
                           batchHinted1, batchChecked1, batchOids1,
                           l2Vars, out, lastRow, lastMatch, badOrder,
                           wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                           fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount>>
       ELSE IF next0 = errRow
         THEN /\ phase' = "error"
              /\ errRaisedEarly' = (n2 > 0)
              /\ UNCHANGED <<cfgVars, exec, errs, next0, l1Vars, l2Vars, rpVars,
                             out, lastRow, lastMatch, badOrder,
                             wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                             fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount>>
         ELSE /\ cur1' = next0 /\ next0' = next0 + 1
              /\ rpLeft1' = IF rp1 = "run" THEN rpLeft1 - 1 ELSE rpLeft1
              /\ rpIn1' = TRUE /\ rpRunRows' = rpRunRows + 1
              /\ plainEntries' = IF rp1 = "run" THEN plainEntries + 1 ELSE plainEntries
              /\ UNCHANGED <<rp1, rpBug, rpEndsAbove, rpHeldHits, rpRunEnds>>
              /\ UNCHANGED <<cfgVars, exec, errs, phase,
                             slot1, plain1, passing1, replaying1, rowOpen1, nextScanOn1,
                             b1, n1, i1, skip1, backoff1, idle1, rowTarget1,
                             batchHinted1, batchChecked1, batchOids1,
                             l2Vars, out, lastRow, lastMatch, badOrder,
                             wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                             fastHeldHits, slotPlainEntries, idleBackoffCount, errRaisedEarly>>

\* qexec_nl_row_path_begin, at the two exits of qexec_execute_scan_by_batch that follow the row path: between two
\* outer rows, or with an outer row inside the row path and its rows coming from a scan that does not batch. The
\* scan is inside a run of rows not held or never holds one, holds nothing, and the batch below holds nothing and
\* passes nothing on (qexec_nl_row_path_holds_none).
RpBegin ==
  /\ phase = "run" /\ rp1 = "off" /\ slot1 = "scan" /\ next0 > 1
  /\ (~on1 \/ pass1 \/ plain1)
  /\ n1 = 0 /\ ~replaying1
  /\ ~replaying2 /\ ~flush2 /\ ~drain2 /\ ~outerEnded2
  /\ (n2 = 0 \/ Mutant = "begin_ignores_below")
  /\ \/ (cur1 = 0 /\ ~nextScanOn1)
     \/ (cur1 > 0 /\ nextScanOn1 /\ ~on2)
  /\ rp1' = IF (~on1 \/ pass1) THEN "thru" ELSE "run"
  /\ rpLeft1' = IF (~on1 \/ pass1) THEN 0 ELSE skip1
  /\ rpIn1' = IF (~on1 \/ pass1) THEN (cur1 > 0) ELSE passing1
  /\ UNCHANGED <<rpBug, rpRunRows, rpEndsAbove, rpHeldHits, rpRunEnds>>
  /\ UNCHANGED <<cfgVars, exec, errs, phase, next0, l1Vars, l2Vars, obsVars>>

\* A new outer row at the entry of L1 with the state off: qexec_execute_scan_by_batch (the entry before the change)

\* L1 takes a new root row r = next0 via slot_plain, plain fast-path, through/skip, or batch add.
\* Note: if r = errRow, L1 hits a value error while processing r!
L1NextOuterByBatch ==
  /\ L1Idle /\ next0 <= N0 /\ ~(next0 = errRow /\ n1 > 0) /\ ~RpRows
  /\ UNCHANGED rpVars
  /\ LET r == next0
         k == kind0[r]
         through == ~on1 \/ pass1
     IN IF r = errRow
          THEN \* Value error on outer row r at L1 (n1 = 0 by guard; n1 > 0 uses L1FlushForError)
               IF on2 /\ n2 > 0 /\ ~(plain1 /\ Mutant = "plain_skip_error_defer") /\ slot1 /= "row_plain"
                 THEN \* qexec_nl_batch_error_ahead defers error until L2 drains!
                      /\ aheadErr2' = TRUE /\ flush2' = TRUE /\ drain2' = TRUE
                      /\ replaying2' = TRUE /\ i2' = 1 /\ m2' = 2
                      /\ plain1' = IF Mutant = "no_passes_on" THEN plain1 ELSE FALSE
                      /\ Emit(b2[1], 1)
                      /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                                     slot1, passing1, replaying1, rowOpen1, nextScanOn1,
                                     b1, n1, i1, cur1, skip1, backoff1, idle1, rowTarget1,
                                     batchHinted1, batchChecked1, batchOids1,
                                     b2, n2, outerEnded2,
                                     wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                                     fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>
                 ELSE \* No held rows to drain (or mutant skipped defer!) -> raise error now
                      /\ phase' = "error"
                      /\ errRaisedEarly' = (n2 > 0)
                      /\ UNCHANGED <<cfgVars, exec, errs, next0, l1Vars, l2Vars,
                                     out, lastRow, lastMatch, badOrder,
                                     wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                                     fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount>>
          ELSE \* Normal outer row r
               IF slot1 = "row_plain"
                 THEN \* Direct slot call (qexec_execute_scan_row_plain)
                      /\ cur1' = r /\ next0' = r + 1
                      /\ slotPlainEntries' = slotPlainEntries + 1
                      /\ UNCHANGED <<cfgVars, exec, errs, phase,
                                     slot1, plain1, passing1, replaying1, rowOpen1, nextScanOn1,
                                     b1, n1, i1, skip1, backoff1, idle1, rowTarget1,
                                     batchHinted1, batchChecked1, batchOids1,
                                     l2Vars, out, lastRow, lastMatch, badOrder,
                                     wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                                     fastHeldHits, plainEntries, idleBackoffCount, errRaisedEarly>>
               ELSE IF plain1
                 THEN \* qexec_execute_scan lines 14890-14902: inside warm backoff run!
                      IF skip1 > 0
                        THEN /\ skip1' = skip1 - 1 /\ passing1' = TRUE /\ cur1' = r /\ next0' = r + 1
                             /\ plainEntries' = plainEntries + 1
                             /\ UNCHANGED <<cfgVars, exec, errs, phase,
                                            slot1, plain1, replaying1, rowOpen1, nextScanOn1,
                                            b1, n1, i1, backoff1, idle1, rowTarget1,
                                            batchHinted1, batchChecked1, batchOids1,
                                            l2Vars, out, lastRow, lastMatch, badOrder,
                                            wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                                            fastHeldHits, slotPlainEntries, idleBackoffCount, errRaisedEarly>>
                        ELSE \* skip1 reached 0 -> exit plain1! (next step re-enters !plain1 for r)
                             /\ plain1' = FALSE
                             /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                                            slot1, passing1, replaying1, rowOpen1, nextScanOn1,
                                            b1, n1, i1, cur1, skip1, backoff1, idle1, rowTarget1,
                                            batchHinted1, batchChecked1, batchOids1,
                                            l2Vars, obsVars>>
               ELSE IF through
                 THEN \* !on1 \/ pass1: never holds; settle slot1 if ~on2 (or under mutant slot_when_below)
                      /\ slot1' = IF (~on2 \/ Mutant = "slot_when_below") THEN "row_plain" ELSE slot1
                      /\ cur1' = r /\ next0' = r + 1
                      /\ UNCHANGED <<cfgVars, exec, errs, phase,
                                     plain1, passing1, replaying1, rowOpen1, nextScanOn1,
                                     b1, n1, i1, skip1, backoff1, idle1, rowTarget1,
                                     batchHinted1, batchChecked1, batchOids1,
                                     l2Vars, obsVars>>
               ELSE IF skip1 > 0 /\ n1 = 0
                 THEN \* qexec_nl_batch_skips_row: take row unheld; arm plain1 after row if skip1' > 0
                      /\ skip1' = skip1 - 1 /\ passing1' = TRUE /\ cur1' = r /\ next0' = r + 1
                      /\ UNCHANGED <<cfgVars, exec, errs, phase,
                                     slot1, plain1, replaying1, rowOpen1, nextScanOn1,
                                     b1, n1, i1, backoff1, idle1, rowTarget1,
                                     batchHinted1, batchChecked1, batchOids1,
                                     l2Vars, obsVars>>
               ELSE IF n1 = 0 /\ k = "idle" /\ Mutant /= "hold_idle"
                 THEN \* PR #8808 idle pass-through (query_executor.c:14024-14036): do not hold!
                      /\ LET nid == idle1 + 1
                         IN IF nid >= FirstRows
                              THEN /\ idle1' = 0
                                   /\ backoff1' = NextBackoff(backoff1)
                                   /\ skip1' = NextBackoff(backoff1)
                                   /\ rowTarget1' = FirstRows
                                   /\ idleBackoffCount' = idleBackoffCount + 1
                              ELSE /\ idle1' = nid
                                   /\ UNCHANGED <<backoff1, skip1, rowTarget1, idleBackoffCount>>
                      /\ passing1' = TRUE /\ cur1' = r /\ next0' = r + 1
                      /\ UNCHANGED <<cfgVars, exec, errs, phase,
                                     slot1, plain1, replaying1, rowOpen1, nextScanOn1,
                                     b1, n1, i1, batchHinted1, batchChecked1, batchOids1,
                                     l2Vars, out, lastRow, lastMatch, badOrder,
                                     wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                                     fastHeldHits, plainEntries, slotPlainEntries, errRaisedEarly>>
               ELSE IF n1 = 0 /\ k = "big" /\ Mutant /= "hold_big"
                 THEN \* qexec_nl_batch_add: more OIDs than one buffer and no row held ahead: the row is not held
                      \* (its row path goes on from the buffer, scan_index_nl_batch_keep_first) and the batch
                      \* backs off as one that named no page
                      /\ idle1' = 0
                      /\ backoff1' = NextBackoff(backoff1)
                      /\ skip1' = NextBackoff(backoff1)
                      /\ rowTarget1' = FirstRows
                      /\ passing1' = TRUE /\ cur1' = r /\ next0' = r + 1
                      /\ UNCHANGED <<cfgVars, exec, errs, phase,
                                     slot1, plain1, replaying1, rowOpen1, nextScanOn1,
                                     b1, n1, i1, batchHinted1, batchChecked1, batchOids1,
                                     l2Vars, out, lastRow, lastMatch, badOrder,
                                     wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                                     fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>
               ELSE \* Hold row r in L1's batch (qexec_nl_batch_add)
                    /\ LET nn1 == n1 + 1
                           nb1 == [b1 EXCEPT ![nn1] = r]
                           \* behind rows that are all joined from their OIDs the index is kept for a "big" row
                           \* (scan_index_nl_batch_keep) and its first OIDs are the batch's; otherwise it has none
                           kept == (k = "big" /\ \A j \in 1..MaxCap1 : (j <= n1) => kind0[b1[j]] /= "idle")
                           addOid == IF (k = "idle" \/ (k = "big" /\ ~kept)) THEN 0 ELSE 1
                           addChk == IF (k = "idle" \/ (k = "big" /\ ~kept)) THEN 0 ELSE 1
                           addHnt == IF k = "cold" THEN 1 ELSE 0
                           \* a key with more OIDs than one buffer closes the batch it is held in (closed)
                           isFull == (nn1 = rowTarget1 \/ k = "big")
                       IN /\ b1' = nb1 /\ n1' = nn1 /\ next0' = r + 1 /\ idle1' = 0
                          /\ batchOids1' = batchOids1 + addOid
                          /\ batchChecked1' = batchChecked1 + addChk
                          /\ batchHinted1' = batchHinted1 + addHnt
                          /\ wastedIdleHolds' = IF (n1 = 0 /\ k \in {"idle", "big"})
                                                THEN wastedIdleHolds + 1 ELSE wastedIdleHolds
                          /\ IF isFull
                               THEN /\ rowTarget1' = Min(rowTarget1 * 2, MaxCap1)
                                    /\ replaying1' = TRUE /\ i1' = 1 /\ rowOpen1' = FALSE
                               ELSE /\ UNCHANGED <<rowTarget1, replaying1, i1, rowOpen1>>
                    /\ UNCHANGED <<cfgVars, exec, errs, phase,
                                   slot1, plain1, passing1, nextScanOn1, cur1, skip1, backoff1,
                                   l2Vars, out, lastRow, lastMatch, badOrder,
                                   oversizedWarmBatch, plainSkipBug, slotBug,
                                   fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>

L1NextOuter == L1NextOuterRowPath \/ L1NextOuterByBatch

\* Before reading errRow at root/L1 while L1 still holds rows (n1 > 0), L1 flushes its held batch first
\* (models qexec_next_root_row / qexec_nl_batch_error_ahead flushing L1 before reporting the error on errRow).
L1FlushForError ==
  /\ L1Idle /\ next0 = errRow /\ errRow > 0 /\ n1 > 0
  /\ replaying1' = TRUE /\ i1' = 1 /\ rowOpen1' = FALSE
  /\ UNCHANGED rpVars
  /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                 slot1, plain1, passing1, nextScanOn1,
                 b1, n1, cur1, skip1, backoff1, idle1, rowTarget1,
                 batchHinted1, batchChecked1, batchOids1,
                 l2Vars, obsVars>>

\* L1 opens next held row b1[i1] during replay (qexec_execute_scan_join:15135)
L1OpenHeldRow ==
  /\ phase = "run" /\ replaying1 /\ ~rowOpen1 /\ i1 >= 1 /\ i1 <= n1 /\ cur1 = 0 /\ ~nextScanOn1 /\ ~replaying2 /\ ~drain2
  /\ cur1' = b1[i1] /\ rowOpen1' = TRUE
  /\ UNCHANGED rpVars
  /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                 slot1, plain1, passing1, replaying1, nextScanOn1,
                 b1, n1, i1, skip1, backoff1, idle1, rowTarget1,
                 batchHinted1, batchChecked1, batchOids1,
                 l2Vars, obsVars>>

\* L1 finishes replaying its batch (i1 > n1): updates backoff/rowTarget1, drops rows,
\* and if span2 /\ n2 > 0, drains L2 (qexec_execute_scan_batch:15000 + passes_on)!
L1EndBatch ==
  /\ phase = "run" /\ replaying1 /\ ~rowOpen1 /\ i1 > n1 /\ cur1 = 0 /\ ~nextScanOn1 /\ ~replaying2 /\ ~drain2
  /\ LET warmOrSparse == (batchChecked1 > 1 \/ batchOids1 * 2 < n1)
         newBackoff == IF batchHinted1 > 0 THEN 0 ELSE NextBackoff(backoff1)
         newSkip == IF batchHinted1 > 0 THEN skip1 ELSE NextBackoff(backoff1)
         newTarget == IF batchHinted1 = 0 /\ warmOrSparse /\ Mutant /= "grow_target_warm"
                      THEN FirstRows ELSE rowTarget1
     IN /\ backoff1' = newBackoff
        /\ skip1' = newSkip
        /\ rowTarget1' = newTarget
        /\ oversizedWarmBatch' = (oversizedWarmBatch \/ (batchHinted1 = 0 /\ warmOrSparse /\ newTarget > FirstRows))
  /\ b1' = [k \in 1..MaxCap1 |-> 0] /\ n1' = 0 /\ i1' = 0 /\ replaying1' = FALSE
  /\ batchHinted1' = 0 /\ batchChecked1' = 0 /\ batchOids1' = 0
  /\ UNCHANGED rpVars
  /\ IF span2 /\ n2 > 0
       THEN \* qexec_execute_scan_batch L15007-15010: flush & drain L2, clear plain1!
            /\ flush2' = TRUE /\ drain2' = TRUE /\ replaying2' = TRUE /\ i2' = 1 /\ m2' = 2
            /\ plain1' = IF Mutant = "no_passes_on" THEN plain1 ELSE FALSE
            /\ Emit(b2[1], 1)
            /\ UNCHANGED <<b2, n2, outerEnded2, aheadErr2>>
       ELSE /\ UNCHANGED <<plain1, l2Vars, out, lastRow, lastMatch, badOrder>>
  /\ UNCHANGED <<cfgVars, exec, errs, phase, next0,
                 slot1, passing1, rowOpen1, nextScanOn1, cur1, idle1,
                 wastedIdleHolds, plainSkipBug, slotBug,
                 fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>

\* Root scan ends (next0 > N0): flush L1 if n1 > 0, else drain L2 if n2 > 0 (qexec_next_root_row), else done.
\* qexec_nl_batch_passes_on ends the state of the outer too; a run still on there is the assert of that function.
RootEnd ==
  /\ L1Idle /\ next0 > N0
  /\ IF n1 > 0
       THEN /\ replaying1' = TRUE /\ i1' = 1 /\ rowOpen1' = FALSE
            /\ UNCHANGED <<phase, plain1, skip1, passing1, l2Vars, out, lastRow, lastMatch, badOrder, slotBug, rpVars>>
       ELSE IF n2 > 0
         THEN IF slot1 = "row_plain"
                THEN \* BUG under mutant slot_when_below: row_plain cannot drain L2
                     /\ slotBug' = TRUE /\ phase' = "done"
                     /\ UNCHANGED <<plain1, skip1, passing1, replaying1, i1, rowOpen1, l2Vars,
                                    out, lastRow, lastMatch, badOrder, rpVars>>
                ELSE \* qexec_nl_batch_drain_below + qexec_nl_batch_passes_on
                     /\ slotBug' = slotBug
                     /\ flush2' = TRUE /\ drain2' = TRUE /\ replaying2' = TRUE /\ i2' = 1 /\ m2' = 2
                     /\ plain1' = IF Mutant = "no_passes_on" THEN (IF rp1 = "run" THEN TRUE ELSE plain1) ELSE FALSE
                     /\ skip1' = IF rp1 = "run" THEN rpLeft1 ELSE skip1
                     /\ passing1' = IF rp1 = "run" THEN rpIn1 ELSE passing1
                     /\ rp1' = "off" /\ rpLeft1' = 0 /\ rpIn1' = FALSE
                     /\ rpBug' = (rpBug \/ RpRows)
                     /\ UNCHANGED <<rpRunRows, rpEndsAbove, rpHeldHits, rpRunEnds>>
                     /\ Emit(b2[1], 1)
                     /\ UNCHANGED <<phase, replaying1, i1, rowOpen1, b2, n2, outerEnded2, aheadErr2>>
         ELSE /\ phase' = "done"
              /\ UNCHANGED <<plain1, skip1, passing1, replaying1, i1, rowOpen1, l2Vars,
                             out, lastRow, lastMatch, badOrder, slotBug, rpVars>>
  /\ UNCHANGED <<cfgVars, exec, errs, next0,
                 slot1, nextScanOn1, b1, n1, cur1, backoff1, idle1, rowTarget1,
                 batchHinted1, batchChecked1, batchOids1,
                 wastedIdleHolds, oversizedWarmBatch, plainSkipBug,
                 fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>

\* Early stop (e.g., LIMIT or user interrupt) at any point during execution
EarlyStop ==
  /\ phase = "run" /\ errs < MaxErrors
  /\ errs' = errs + 1
  /\ phase' = "stopped"
  /\ UNCHANGED <<cfgVars, exec, next0, l1Vars, l2Vars, obsVars, rpVars>>

\* Cached plan re-execution (qexec_execute_mainblock_internal: fresh func_vector + qexec_nl_batch_free)
Restart ==
  /\ phase \in {"done", "stopped", "error"} /\ exec < MaxExec
  /\ exec' = exec + 1
  /\ IF Mutant = "keep_on_restart"
       THEN \* BUG: keep stale nl_batch / slot1 across execution!
            /\ phase' = "run" /\ next0' = 1 /\ out' = [x \in AllItems |-> 0]
            /\ lastRow' = 0 /\ lastMatch' = 0 /\ badOrder' = FALSE
            /\ UNCHANGED <<cfgVars, errs, l1Vars, l2Vars, rpVars,
                           wastedIdleHolds, oversizedWarmBatch, plainSkipBug, slotBug,
                           fastHeldHits, plainEntries, slotPlainEntries, idleBackoffCount, errRaisedEarly>>
       ELSE /\ ResetExecState
            /\ UNCHANGED <<cfgVars, errs>>

Terminated == phase \in {"done", "stopped", "error"} /\ exec = MaxExec /\ UNCHANGED vars

Next ==
  \/ L2DirectStart
  \/ L2EmitNext
  \/ L2DirectEnd
  \/ L2BatchAdd
  \/ L2ReplayAdvance
  \/ L1NextOuter
  \/ RpBegin
  \/ L1FlushForError
  \/ L1OpenHeldRow
  \/ L1EndBatch
  \/ RootEnd
  \/ EarlyStop
  \/ Restart
  \/ Terminated

Spec == Init /\ [][Next]_vars

\* the same PR before the state: every step of this spec is one of its steps, or changes none of its variables
Abs == INSTANCE NlBatchRowpath WITH skip1 <- AbsSkip, passing1 <- AbsPassing
AbsSpec == Abs!Spec

\* =========================================================================
\* Safety claims (C1..C5) — every claim is a named conjunct of IndInv (P64)
\* =========================================================================

\* C1: Exact row equivalence, order preservation, and error deferral
NoExtra == \A x \in AllItems : out[x] <= (IF x \in ValidItems THEN 1 ELSE 0)
InOrder == ~badOrder
AllReturned == (phase \in {"done", "error"}) => \A x \in AllItems : out[x] = (IF x \in ValidItems THEN 1 ELSE 0)
ErrorOrder == ~errRaisedEarly /\ (phase = "done" => errRow = 0) /\ (phase = "error" => errRow > 0)

\* C2: plain1 never coexists with drain2, outerEnded2, n1 > 0, or non-batching L1
PlainSafe ==
  /\ ~plainSkipBug
  /\ plain1 => (on1 /\ ~pass1 /\ slot1 = "scan" /\ n1 = 0 /\ ~replaying1 /\ ~drain2 /\ ~outerEnded2)

\* C3: slot1 = "row_plain" only when L1 never holds and L2 never holds
SlotSafe ==
  /\ ~slotBug
  /\ (slot1 = "row_plain") => ((~on1 \/ pass1) /\ ~on2 /\ n1 = 0 /\ n2 = 0 /\ ~plain1)

\* C4: No wasted hold of idle row on empty batch; warm/sparse batch resets row_target
NoWastedIdleHold == wastedIdleHolds = 0
\* witnesses of the two ways of a key with more OIDs than one buffer
NotBigPass == ~(cur1 > 0 /\ kind0[cur1] = "big" /\ passing1 /\ n1 = 0 /\ ~replaying1 /\ skip1 = backoff1 /\ backoff1 > 0)
NotBigHeldBehind == ~(n1 >= 2 /\ kind0[b1[n1]] = "big" /\ replaying1)
WarmTargetReset == ~oversizedWarmBatch

\* C5: Clean state invariants (held fast-path nextScanOn1 coherence & clean restart)
HeldFastSafe ==
  /\ (nextScanOn1 /\ ~on2) => (cur1 > 0 /\ m2 >= 2)
  /\ (nextScanOn1 /\ on2) => (replaying2 /\ i2 >= 1 /\ i2 <= n2 /\ m2 >= 2)
  /\ (phase = "run" /\ next0 = 1 /\ out = [x \in AllItems |-> 0] /\ ~replaying1 /\ ~replaying2) => (n1 = 0 /\ n2 = 0)

\* C1: while the entry of L1 takes outer rows by the state, L1 holds no row and L2 holds none and passes none on
RowPathSafe ==
  /\ ~rpBug
  /\ RpRows =>
       /\ slot1 = "scan" /\ n1 = 0 /\ ~replaying1 /\ ~rowOpen1
       /\ n2 = 0 /\ ~replaying2 /\ ~flush2 /\ ~drain2 /\ ~outerEnded2 /\ ~aheadErr2
       /\ (rpIn1 <=> cur1 > 0)
  /\ rp1 = "run" => (on1 /\ ~pass1 /\ plain1)
  /\ rp1 = "thru" => ((~on1 \/ pass1) /\ on2 /\ rpLeft1 = 0)
  /\ rp1 \in {"off", "held"} => (rpLeft1 = 0 /\ ~rpIn1)

\* C4: the entry takes the rows of the following scan for a held row only: one being joined, whose rows are coming
\* up, with nothing being passed on through the following scan
HeldSafe ==
  rp1 = "held" => (slot1 = "scan" /\ on1 /\ ~pass1 /\ ~plain1 /\ replaying1 /\ rowOpen1 /\ nextScanOn1
                   /\ ~drain2 /\ ~outerEnded2)

\* well-formedness: a scan that never holds a row over a scan that does not batch has its row path as its entry
\* after its first row (the state is QEXEC_NL_ROW_PATH_ALWAYS, never a run)
SlotSettled == ((~on1 \/ pass1) /\ ~on2 /\ next0 > 1) => slot1 = "row_plain"

\* =========================================================================
\* Inductive Invariant (TypeOK + Structural Well-Formedness + C1..C5)
\* =========================================================================
TypeOK ==
  /\ ValidPlan
  /\ kind0 \in [Roots -> Kinds]
  /\ errRow \in 0..N0
  /\ exec \in Int /\ exec >= 1 /\ exec <= MaxExec
  /\ errs \in Int /\ errs >= 0 /\ errs <= MaxErrors
  /\ phase \in {"run", "done", "error", "stopped"}
  /\ next0 \in 1..(N0 + 1)
  /\ slot1 \in {"scan", "row_plain"}
  /\ plain1 \in BOOLEAN /\ passing1 \in BOOLEAN /\ replaying1 \in BOOLEAN
  /\ rowOpen1 \in BOOLEAN /\ nextScanOn1 \in BOOLEAN
  /\ b1 \in [1..MaxCap1 -> 0..N0]
  /\ n1 \in 0..MaxCap1 /\ i1 \in 0..(MaxCap1 + 1) /\ cur1 \in 0..N0
  /\ skip1 \in 0..MaxBackoff /\ backoff1 \in 0..MaxBackoff /\ idle1 \in 0..(FirstRows - 1)
  /\ rowTarget1 \in FirstRows..MaxCap1
  /\ batchHinted1 \in 0..MaxCap1 /\ batchChecked1 \in 0..MaxCap1 /\ batchOids1 \in 0..MaxCap1
  /\ b2 \in [1..Cap2 -> 0..N0]
  /\ n2 \in 0..Cap2 /\ i2 \in 0..(Cap2 + 1) /\ m2 \in 0..(M2 + 1)
  /\ replaying2 \in BOOLEAN /\ drain2 \in BOOLEAN /\ flush2 \in BOOLEAN
  /\ outerEnded2 \in BOOLEAN /\ aheadErr2 \in BOOLEAN
  /\ out \in [AllItems -> 0..2]
  /\ lastRow \in 0..N0 /\ lastMatch \in 0..M2 /\ badOrder \in BOOLEAN
  /\ wastedIdleHolds \in Int /\ wastedIdleHolds >= 0
  /\ oversizedWarmBatch \in BOOLEAN /\ plainSkipBug \in BOOLEAN /\ slotBug \in BOOLEAN
  /\ fastHeldHits \in Int /\ fastHeldHits >= 0
  /\ plainEntries \in Int /\ plainEntries >= 0
  /\ slotPlainEntries \in Int /\ slotPlainEntries >= 0
  /\ idleBackoffCount \in Int /\ idleBackoffCount >= 0
  /\ errRaisedEarly \in BOOLEAN
  /\ rp1 \in {"off", "run", "thru", "held"}
  /\ rpLeft1 \in 0..MaxBackoff /\ rpIn1 \in BOOLEAN /\ rpBug \in BOOLEAN
  /\ rpRunRows \in Int /\ rpRunRows >= 0
  /\ rpEndsAbove \in Int /\ rpEndsAbove >= 0
  /\ rpHeldHits \in Int /\ rpHeldHits >= 0
  /\ rpRunEnds \in Int /\ rpRunEnds >= 0

\* Structural well-formedness for inductive check
LiveRun == phase \in {"run", "done", "error"}

L1Struct ==
  LiveRun =>
    /\ (~on1 \/ pass1) => (n1 = 0 /\ ~replaying1 /\ ~rowOpen1 /\ ~AbsPassing /\ ~plain1 /\ AbsSkip = 0)
    /\ replaying1 => (n1 >= 1 /\ i1 >= 1 /\ i1 <= n1 + 1 /\ ~AbsPassing /\ ~plain1)
    /\ ~replaying1 => (i1 = 0 /\ ~rowOpen1 /\ n1 < rowTarget1 /\ (n1 > 0 => cur1 = 0))
    /\ rowOpen1 => (replaying1 /\ i1 >= 1 /\ i1 <= n1 /\ cur1 = b1[i1])
    /\ ~rowOpen1 => (cur1 = 0 \/ (~replaying1 /\ (AbsPassing \/ ~on1 \/ pass1)))
    /\ AbsPassing => (n1 = 0 /\ ~replaying1 /\ cur1 > 0 /\ cur1 = next0 - 1)
    /\ \A k \in 1..MaxCap1 : k <= n1 => (b1[k] >= 1 /\ b1[k] < next0 /\ b1[k] <= ValidLimit)
    /\ \A k \in 1..MaxCap1 : k > n1 => b1[k] = 0
    /\ \A j, k \in 1..MaxCap1 : (j < k /\ k <= n1) => b1[j] < b1[k]
    /\ batchHinted1 <= batchChecked1 /\ batchChecked1 <= batchOids1 /\ batchOids1 <= n1
    /\ errRow > 0 => next0 <= errRow
    /\ phase = "done" => (next0 = N0 + 1 /\ n1 = 0 /\ n2 = 0 /\ cur1 = 0 /\ ~replaying1 /\ ~replaying2)
    /\ phase = "error" => (errRow > 0 /\ next0 = errRow /\ n1 = 0 /\ n2 = 0 /\ cur1 = 0 /\ ~replaying1 /\ ~replaying2 /\ ~aheadErr2)

L2Struct ==
  LiveRun =>
    /\ ~on2 =>
         /\ n2 = 0 /\ ~replaying2 /\ ~drain2 /\ ~flush2 /\ ~outerEnded2 /\ ~aheadErr2 /\ i2 = 0
         /\ (~nextScanOn1 => m2 = 0)
         /\ (nextScanOn1 => (cur1 > 0 /\ m2 >= 2 /\ m2 <= M2 + 1))
    /\ on2 =>
         /\ (~replaying2 => (n2 < Cap2 /\ i2 = 0 /\ m2 = 0 /\ ~drain2 /\ ~flush2 /\ ~outerEnded2 /\ ~aheadErr2 /\ ~nextScanOn1))
         /\ (replaying2 => (n2 >= 1 /\ i2 >= 1 /\ i2 <= n2 /\ m2 >= 2 /\ m2 <= M2 + 1 /\ (nextScanOn1 \/ drain2 \/ outerEnded2)))
         /\ ~(drain2 /\ outerEnded2)
         /\ (drain2 => (replaying2 /\ cur1 = 0 /\ ~replaying1 /\ ~rowOpen1 /\ ~AbsPassing /\ ~nextScanOn1 /\ n1 = 0))
         /\ (outerEnded2 => (replaying2 /\ ~drain2 /\ ~span2 /\ cur1 > 0 /\ ~nextScanOn1 /\ b2[n2] = cur1))
         /\ (aheadErr2 => (drain2 /\ errRow > 0 /\ next0 = errRow /\ n1 = 0 /\ cur1 = 0))
         /\ (~span2 /\ n2 > 0 => replaying2)
         /\ (nextScanOn1 => (replaying2 /\ ~drain2 /\ ~outerEnded2 /\ cur1 > 0 /\ b2[n2] = cur1))
         /\ \A k \in 1..Cap2 : k <= n2 => (b2[k] >= 1 /\ b2[k] < next0 /\ b2[k] <= ValidLimit)
         /\ \A k \in 1..Cap2 : k > n2 => b2[k] = 0
         /\ \A j, k \in 1..Cap2 : (j < k /\ k <= n2) => b2[j] < b2[k]

\* Exact accounting of every row r in 1..N0 across (out, L2 buffer, L1 buffer, cur1, unread)
RowAccount ==
  LiveRun =>
    /\ \A r \in Roots :
         LET inL1 == replaying1 /\ \E k \in 1..MaxCap1 : k >= i1 /\ k <= n1 /\ b1[k] = r
             heldL1 == ~replaying1 /\ \E k \in 1..MaxCap1 : k <= n1 /\ b1[k] = r
             inL2 == on2 /\ \E k \in 1..Cap2 : (IF replaying2 THEN k > i2 ELSE k >= 1) /\ k <= n2 /\ b2[k] = r
             activeL2 == on2 /\ replaying2 /\ i2 >= 1 /\ i2 <= n2 /\ b2[i2] = r
             activeDirect == ~on2 /\ cur1 = r /\ nextScanOn1
             pendingCur == cur1 = r /\ ~nextScanOn1 /\ ~outerEnded2
         IN /\ (r >= next0 \/ r > ValidLimit) =>
                 (\A m \in Matches : out[<<r, m>>] = 0) /\ ~inL1 /\ ~heldL1 /\ ~inL2 /\ ~activeL2 /\ ~activeDirect /\ ~pendingCur
            /\ (r < next0 /\ r <= ValidLimit) =>
                 IF activeL2 \/ activeDirect
                   THEN \A m \in Matches : out[<<r, m>>] = IF m < m2 THEN 1 ELSE 0
                   ELSE IF heldL1 \/ (inL1 /\ ~(rowOpen1 /\ b1[i1] = r)) \/ inL2 \/ pendingCur
                     THEN \A m \in Matches : out[<<r, m>>] = 0
                     ELSE \A m \in Matches : out[<<r, m>>] = 1
    \* Ordering between emitted lastRow/lastMatch and all buffered/pending rows
    /\ (lastRow = 0 => (lastMatch = 0 /\ \A x \in AllItems : out[x] = 0))
    /\ (lastRow > 0 =>
         /\ lastMatch >= 1 /\ out[<<lastRow, lastMatch>>] = 1
         /\ \A x \in AllItems : out[x] = 1 => (x[1] < lastRow \/ (x[1] = lastRow /\ x[2] <= lastMatch))
         /\ \A x \in AllItems : (x[1] < lastRow \/ (x[1] = lastRow /\ x[2] <= lastMatch)) => out[x] = 1)
    \* Relative ordering of L2 held rows < current L1 < remaining L1 held rows < next0
    /\ \A k \in 1..Cap2 : k <= n2 =>
         /\ (cur1 > 0 /\ ~nextScanOn1 /\ ~outerEnded2 => b2[k] < cur1)
         /\ \A j \in 1..MaxCap1 : (j <= n1 /\ (~replaying1 \/ j > i1 \/ (j = i1 /\ ~rowOpen1))) => b2[k] < b1[j]
    /\ (cur1 > 0 /\ ~replaying1) => (n1 = 0 /\ cur1 = next0 - 1)
    /\ (rowOpen1 /\ replaying1) => \A j \in 1..MaxCap1 : (j > i1 /\ j <= n1) => cur1 < b1[j]

IndInv ==
  /\ TypeOK
  /\ L1Struct
  /\ L2Struct
  /\ RowAccount
  /\ NoExtra
  /\ InOrder
  /\ AllReturned
  /\ ErrorOrder
  /\ PlainSafe
  /\ SlotSafe
  /\ NoWastedIdleHold
  /\ WarmTargetReset
  /\ HeldFastSafe
  /\ RowPathSafe
  /\ HeldSafe
  /\ SlotSettled

\* =========================================================================
\* Witnesses (negated reachability invariants)
\* =========================================================================
NotPlainRun == ~(plainEntries >= 2 /\ phase = "done")
NotPlainDrain == ~(on1 /\ ~pass1 /\ on2 /\ span2 /\ plain1 /\ n2 > 0)
NotPlainNonSpan == ~(on1 /\ ~pass1 /\ on2 /\ ~span2 /\ plain1 /\ cur1 > 0 /\ ~nextScanOn1)
NotPlainErrDefer == ~(on1 /\ ~pass1 /\ on2 /\ span2 /\ plain1 /\ n2 > 0 /\ errRow > 0 /\ next0 = errRow)
NotSlotPlain == ~(slotPlainEntries >= 2 /\ phase = "done")
NotIdleBackoff == ~(idleBackoffCount >= 1 /\ phase = "done")
NotHeldFast == ~(fastHeldHits >= 2 /\ phase = "done")
NotSecondExec == ~(exec = 2 /\ phase = "done")
NotRpRun == ~(rpRunRows >= 1 /\ phase = "done")
NotRpRunTwo == ~(rpRunRows >= 2 /\ phase = "done")
NotRpRunEnd == ~(rpRunEnds >= 1 /\ phase = "done")
NotRpEndAbove == ~(rpEndsAbove >= 1 /\ phase = "done")
NotRpEndAboveRun == ~(rp1 = "run" /\ rpIn1 /\ on2 /\ cur1 > 0 /\ rpLeft1 > 0)
NotRpThru == ~(rp1 = "thru" /\ cur1 > 0)
NotRpHeld == ~(rpHeldHits >= 2 /\ phase = "done")
NotRpErrInRun == ~(phase = "error" /\ RpRows)
NotRpSecondExec == ~(exec = 2 /\ rp1 = "run")
=============================================================================
