----------------------- MODULE InnerLookupKeepPageTrace -----------------------
(* Trace validation of PR #8960 (CBRD-28627, head 44a7729dd9) against the
   InnerLookupKeepPage protocol claims (C2, C3, C5, C6, C7).

   Each recorded event advances i by 1 (no stuttering) and checks the claim
   conditions at that code site:
   - PassStart: no heap page held (C5); keep=1 <=> cache_last_fix_page=1 (C3, C6)
   - ISet:      any held heap page is unfixed before leaf read (C2)
   - ILeaf:     leaf read executes with no heap page held (C2)
   - ILookup:   only inside an active pass; prev_pg matches held; with cache=1,
                now_pg = oid_pg and same-page consecutive OID reuses without fix (C3);
                with cache=0, page is released before returning (C6)
   - IEnd:      pass ends with held heap page released (C5)
   - Reset:     scan_reset_scan_block enters with no heap page held (C5)
   - EndScan:   scan_end_scan releases any held heap page (C5 / error fault)
   - WRow:      parallel index scan non-bitmap walker keeps no heap page (C7) *)
EXTENDS Integers, Sequences, InnerLookupKeepPageTraceData

CONSTANT TraceLog

VARIABLES i, held, inPass, keep, cache
TVars == <<i, held, inPass, keep, cache>>

TInit ==
  /\ i = 0
  /\ held = 0
  /\ inPass = FALSE
  /\ keep = FALSE
  /\ cache = FALSE

Ev == TraceLog[i + 1]

StepPassStart ==
  /\ Ev.a = "PassStart"
  /\ held = 0
  /\ Ev.held = 0
  /\ (Ev.keep = 1) <=> (Ev.cache = 1)
  /\ inPass' = TRUE
  /\ keep' = (Ev.keep = 1)
  /\ cache' = (Ev.cache = 1)
  /\ UNCHANGED held

StepISet ==
  /\ Ev.a = "ISet"
  /\ Ev.had = held
  /\ Ev.held = 0
  /\ held' = 0
  /\ UNCHANGED <<inPass, keep, cache>>

StepILeaf ==
  /\ Ev.a = "ILeaf"
  /\ held = 0
  /\ Ev.held = 0
  /\ UNCHANGED <<held, inPass, keep, cache>>

StepILookup ==
  /\ Ev.a = "ILookup"
  /\ inPass
  /\ Ev.prev_pg = held
  /\ IF cache
     THEN /\ Ev.now_pg = Ev.oid_pg
          /\ (held = Ev.oid_pg) => (Ev.reused = 1)
     ELSE /\ Ev.now_pg = 0
          /\ Ev.reused = 0
  /\ held' = Ev.now_pg
  /\ UNCHANGED <<inPass, keep, cache>>

StepIEnd ==
  /\ Ev.a = "IEnd"
  /\ inPass
  /\ Ev.had = held
  /\ Ev.held = 0
  /\ held' = 0
  /\ inPass' = FALSE
  /\ UNCHANGED <<keep, cache>>

StepReset ==
  /\ Ev.a = "Reset"
  /\ held = 0
  /\ Ev.held = 0
  /\ inPass' = FALSE
  /\ UNCHANGED <<held, keep, cache>>

StepEndScan ==
  /\ Ev.a = "EndScan"
  /\ Ev.had = held
  /\ Ev.held = 0
  /\ held' = 0
  /\ inPass' = FALSE
  /\ UNCHANGED <<keep, cache>>

StepWRow ==
  /\ Ev.a = "WRow"
  /\ Ev.keep = 0
  /\ Ev.held = 0
  /\ UNCHANGED <<held, inPass, keep, cache>>

TNext ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ StepPassStart
     \/ StepISet
     \/ StepILeaf
     \/ StepILookup
     \/ StepIEnd
     \/ StepReset
     \/ StepEndScan
     \/ StepWRow

TSpec == TInit /\ [][TNext]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
