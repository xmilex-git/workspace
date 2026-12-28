----------------------------- MODULE InnerRestart -----------------------------
(* CBRD-28237 / CUBRID PR 8904 at edb367ce8b. The leader of a parallel scan over a
   partitioned outer table and the TARGET_LIST inner of its NL join (semi, anti or a
   plain inner join on a derived list).

   status   : the inner's SCAN_ID status (scan_manager.c), "started" or "ended".
   lsidOpen : the inner's QFILE_LIST_SCAN_ID is opened (qfile_open_list_scan copied the
              list id; qfile_close_scan clears it). cnt is the thread's m_qlist_count
              share of this scan: +1 per open, -1 per close of an open scan.
   Per partition the outer runs either a parallel pass (the leader ends the inner in
   parallel_scan::manager::next, workers join on their own clones) or a serial pass
   (the leader joins: per outer row it resets the inner, then reads it). Between
   partitions the block iterator resets a per-outer-row inner.
   The reset is qexec_reset_sa_inner_scan_block's generic branch; Mutant selects it:
     "none"         head: S_ENDED -> scan_start_scan, else scan_reset_scan_block
     "base"         merge-base 860ee29c7e: always scan_reset_scan_block
     "always_start" head without the status test
     "no_status"    the restart reopens the list but leaves the status ended
     "skip_ended"   an ended inner is left alone (no rewind, no start)          *)
EXTENDS Integers

\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: P Int
\* apalache-type: R Int
\* apalache-type: Faults Bool
\* apalache-type: Mutant Str
\* apalache-type: phase Str
\* apalache-type: part Int
\* apalache-type: par Int -> Bool
\* apalache-type: perRow Bool
\* apalache-type: status Str
\* apalache-type: lsidOpen Bool
\* apalache-type: cnt Int
\* apalache-type: rows Int
\* apalache-type: doubleOpen Bool
\* apalache-type: badRead Bool
\* apalache-type: failed Bool
\* apalache-type: restarted Bool

CONSTANTS P, R, Faults, Mutant
VARIABLES phase, part, par, perRow, status, lsidOpen, cnt, rows, doubleOpen, badRead, failed, restarted

vars == <<phase, part, par, perRow, status, lsidOpen, cnt, rows, doubleOpen, badRead, failed, restarted>>

Phases == {"pass", "rows", "read", "move", "clear", "done"}

Init ==
  /\ phase = "pass"
  /\ part = 1
  /\ par \in [1..P -> BOOLEAN]
  /\ perRow \in BOOLEAN
  \* qexec_start_mainblock_iterations opened and started the inner: one open list scan
  /\ status = "started"
  /\ lsidOpen = TRUE
  /\ cnt = 1
  /\ rows = 0
  /\ doubleOpen = FALSE
  /\ badRead = FALSE
  /\ failed = FALSE
  /\ restarted = FALSE

DoStart == IF Mutant = "base" \/ Mutant = "skip_ended" THEN FALSE
           ELSE IF Mutant = "always_start" THEN TRUE
           ELSE status = "ended"

Closed == IF lsidOpen THEN 1 ELSE 0

(* qexec_reset_sa_inner_scan_block, generic branch; err: the open of the list scan fails *)
Reset(err, okPhase) ==
  /\ IF Mutant = "skip_ended" /\ status = "ended"
       THEN /\ UNCHANGED <<status, lsidOpen, cnt, doubleOpen, restarted>>
            /\ phase' = okPhase
     ELSE IF DoStart
       THEN \* scan_start_scan: S_LIST_SCAN opens the list scan, then status = S_STARTED
            /\ doubleOpen' = (doubleOpen \/ lsidOpen)
            /\ IF err
                 THEN /\ UNCHANGED <<status, lsidOpen, cnt, restarted>>
                      /\ phase' = "clear"
                 ELSE /\ cnt' = cnt + 1
                      /\ lsidOpen' = TRUE
                      /\ status' = IF Mutant = "no_status" THEN status ELSE "started"
                      /\ restarted' = (restarted \/ status = "ended")
                      /\ phase' = okPhase
       ELSE \* scan_reset_scan_block: qfile_close_scan (no-op when closed), qfile_open_list_scan
            /\ UNCHANGED <<status, doubleOpen, restarted>>
            /\ IF err
                 THEN /\ cnt' = cnt - Closed
                      /\ lsidOpen' = FALSE
                      /\ phase' = "clear"
                 ELSE /\ cnt' = cnt - Closed + 1
                      /\ lsidOpen' = TRUE
                      /\ phase' = okPhase
  /\ failed' = (failed \/ err)

Errs == IF Faults /\ ~failed THEN BOOLEAN ELSE {FALSE}

(* parallel_scan::manager::next, first open of a pass: scan_end_scan on every TARGET_LIST
   scan_ptr; scan_end_scan returns at once on an ended scan *)
MEnd ==
  /\ phase = "pass" /\ par[part]
  /\ IF status = "started"
       THEN /\ cnt' = cnt - Closed
            /\ lsidOpen' = FALSE
            /\ status' = "ended"
       ELSE UNCHANGED <<cnt, lsidOpen, status>>
  /\ phase' = "move"
  /\ UNCHANGED <<part, par, perRow, rows, doubleOpen, badRead, failed, restarted>>

SerialPass ==
  /\ phase = "pass" /\ ~par[part]
  /\ phase' = "rows" /\ rows' = 0
  /\ UNCHANGED <<part, par, perRow, status, lsidOpen, cnt, doubleOpen, badRead, failed, restarted>>

(* qexec_execute_scan_row_body / qexec_intprt_fnc: an outer row qualified *)
RowReset ==
  /\ phase = "rows" /\ rows < R
  /\ \E e \in Errs : Reset(e, "read")
  /\ UNCHANGED <<part, par, perRow, rows, badRead>>

(* the leader reads the inner's list for that row *)
Read ==
  /\ phase = "read"
  /\ badRead' = (badRead \/ ~lsidOpen)
  /\ rows' = rows + 1
  /\ phase' = "rows"
  /\ UNCHANGED <<part, par, perRow, status, lsidOpen, cnt, doubleOpen, failed, restarted>>

EndRows ==
  /\ phase = "rows"
  /\ phase' = "move"
  /\ UNCHANGED <<part, par, perRow, status, lsidOpen, cnt, rows, doubleOpen, badRead, failed, restarted>>

(* qexec_next_scan_block_iterations moves the outer to its next partition and resets a
   per-outer-row inner; another inner goes through qexec_next_scan_block_renew_memoize,
   which leaves it started on a freshly opened list scan (recorded run "plain": the first
   reset after MEnd sees S_STARTED and an open lsid) *)
MoveReset ==
  /\ phase = "move" /\ part < P /\ perRow
  /\ \E e \in Errs : Reset(e, "pass")
  /\ part' = part + 1
  /\ UNCHANGED <<par, perRow, rows, badRead>>

MovePlain ==
  /\ phase = "move" /\ part < P /\ ~perRow
  /\ phase' = "pass" /\ part' = part + 1
  /\ cnt' = cnt - Closed + 1
  /\ lsidOpen' = TRUE
  /\ status' = "started"
  /\ UNCHANGED <<par, perRow, rows, doubleOpen, badRead, failed, restarted>>

LastPart ==
  /\ phase = "move" /\ part = P
  /\ phase' = "clear"
  /\ UNCHANGED <<part, par, perRow, status, lsidOpen, cnt, rows, doubleOpen, badRead, failed, restarted>>

(* qexec_clear_xasl, SCAN_PROC: scan_end_scan, then scan_close_scan (which leaves the list
   scan alone) *)
Clear ==
  /\ phase = "clear"
  /\ IF status = "started"
       THEN /\ cnt' = cnt - Closed
            /\ lsidOpen' = FALSE
       ELSE UNCHANGED <<cnt, lsidOpen>>
  /\ status' = "ended"
  /\ phase' = "done"
  /\ UNCHANGED <<part, par, perRow, rows, doubleOpen, badRead, failed, restarted>>

Finished == phase = "done" /\ UNCHANGED vars

Next == MEnd \/ SerialPass \/ RowReset \/ Read \/ EndRows \/ MoveReset \/ MovePlain \/ LastPart \/ Clear \/ Finished

Spec == Init /\ [][Next]_vars

(* ---------------- properties ---------------- *)
TypeOK ==
  /\ phase \in Phases
  /\ part \in 1..P
  /\ par \in [1..P -> BOOLEAN]
  /\ perRow \in BOOLEAN
  /\ status \in {"started", "ended"}
  /\ lsidOpen \in BOOLEAN
  /\ cnt \in 0..2 * P * (R + 1)
  /\ rows \in 0..R
  /\ doubleOpen \in BOOLEAN /\ badRead \in BOOLEAN /\ failed \in BOOLEAN /\ restarted \in BOOLEAN

\* C1: the query ends with no list scan of the inner left open (m_qlist_count assert)
NoLeak == phase = "done" => cnt = 0
\* C2: no open of a list scan that is already open (its first list id copy would be lost)
NoDoubleOpen == ~doubleOpen
\* C3: a row the leader joins serially reads the inner's whole list (same answer as serial)
ReadOk == ~badRead

CntMatches == cnt = Closed
EndedClosed == status = "ended" => ~lsidOpen
DoneEnded == phase = "done" => status = "ended"
ReadReady == phase = "read" => lsidOpen
ReadRow == phase = "read" => rows < R

IndInv ==
  /\ TypeOK
  /\ CntMatches
  /\ EndedClosed
  /\ DoneEnded
  /\ ReadRow
  /\ ReadReady
  /\ NoLeak
  /\ NoDoubleOpen
  /\ ReadOk

(* witnesses *)
NotRestartThenRead == ~(restarted /\ phase = "read")
NotErrorEnd == ~(failed /\ phase = "done")
NotParallelAll == ~(phase = "done" /\ \A k \in 1..P : par[k])

(* Apalache: R open; P is the size of par's domain, fixed *)
CInit ==
  /\ P = 3
  /\ R \in Nat /\ R >= 1
  /\ Faults = TRUE
  /\ Mutant = "none"
=============================================================================
