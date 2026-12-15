------------------------ MODULE InnerLookupKeepPage ------------------------
(* CBRD-28627: the innermost index lookup of a block keeps its heap page while it reads one OID set, and lets it go
   before it reads the next leaf (design on develop 132b68bc7f).

   An index scan reads its OIDs from the leaves a set at a time (call_get_next_index_oidset: the leaf is latched
   only inside that call) and then looks each OID up in the heap (scan_next_index_lookup_heap ->
   heap_get_visible_version). Today the lookup lets the heap page go after every row (cache_last_fix_page is false).
   The design keeps it (cache_last_fix_page = the block's keep answer) while the scan works through the set, so a
   run of OIDs on one page fixes the page once, and lets it go where the scan reads a leaf again (the head of
   call_get_next_index_oidset), where the scan ends (scan_handle_single_scan, S_END, and the scan's end on error),
   and before a lookup whose OID is on another page (heap_prepare_object_page). A block that starts another
   statement or waits for each row (qexec_block_waits_per_row) gives no keep answer: its lookup lets the page go
   after each row, as today.

   Roles. HWs: the innermost index lookup of a block (serial, or a parallel scan worker's join chain: one rule).
   IWs: workers of a parallel index scan of the same index (another query), which look their rows up in the heap
   with the leaf latched (px leaf_slot_walker::lookup_heap_row); each walks leaves from its first leaf up to the
   last. WFs: writers of a leaf (an INSERT), WHs: writers of a heap page (an UPDATE of a column no index holds).

   Data. Leaves 1 and 2, heap pages 3 and 4. An outer row makes the lookup read two OID sets: set 1 from leaf 1
   with OIDs on pages <<3, 3>>, set 2 from leaf 2 with OIDs on pages <<4, 3>>: 4 OIDs, 3 runs of one page within
   a set. A parallel index scan finds on each leaf one OID on page 3.

   Latches are pgbuf's (pgbuf_latch_bcb_upon_fix, pgbuf_wakeup_reader_writer, pgbuf_timed_sleep_error_handling):
   READ joins READ only while no thread waits; a waiter queues in order, and the last unfix hands the latch over
   (with a reader first, to every waiting reader); a waiter that gives up (latch timeout) leaves the queue with an
   error.

   Mutants. "per_row": the lookup lets the page go after each row (develop). "keep_across": the page is kept over
   the next leaf read (the worker before CBRD-28426). "no_end_release": the scan ends with the page held.
   "keep_when_waits": a block that starts a statement for each row keeps the page too. "walker_keeps": the
   parallel index scan's walker reads the block's keep answer (px_scan_task.cpp copies the leader's flag).
   "stale_page": a lookup reads its row from the page it holds without checking it is the OID's page. *)
EXTENDS Integers, FiniteSets

CONSTANTS HWs, IWs, WFs, WHs, NOuter, MaxW, MaxFault, Faults, WaitsSet, Mutant

\* apalache-type: HWs Set(Str)
\* apalache-type: IWs Set(Str)
\* apalache-type: WFs Set(Str)
\* apalache-type: WHs Set(Str)
\* apalache-type: NOuter Int
\* apalache-type: MaxW Int
\* apalache-type: MaxFault Int
\* apalache-type: Faults Set(Str)
\* apalache-type: WaitsSet Set(Bool)
\* apalache-type: Mutant Str

ASSUME Assm ==
  /\ NOuter \in Nat /\ NOuter >= 1 /\ MaxW \in Nat /\ MaxFault \in Nat
  /\ Faults \subseteq {"error", "timeout", "early_stop"}
  /\ WaitsSet # {} /\ WaitsSet \subseteq BOOLEAN
  /\ Mutant \in {"none", "per_row", "keep_across", "no_end_release", "keep_when_waits", "walker_keeps",
                 "stale_page"}

Threads == HWs \cup IWs \cup WFs \cup WHs
Leaves == {1, 2}
Heaps == {3, 4}
Pages == {1, 2, 3, 4}
NoPage == 0
NSets == 2
SetLen == 2
\* the leaf an OID set is read from, and the heap page of its OID co
SetLeaf(sn) == sn
SetPage(sn, on) == IF sn = 1 THEN 3 ELSE IF on = 1 THEN 4 ELSE 3
\* the place of OID co of set cs in the outer row's OIDs, and the runs of one page within a set up to it
OidsUpTo(sn, on) == (sn - 1) * SetLen + on
RunsAt(k) == IF k = 0 THEN 0 ELSE IF k <= 2 THEN 1 ELSE k - 1
OidsPerRow == 4
RunsPerRow == 3
\* the one OID a parallel index scan finds on a leaf
IWPage(l) == 3

VARIABLES pc, hold, pmode, wantP, wantM, qpos, resume, row, cs, co, got, waits, rowFix, lf, ops, wpage, faults,
          failed, saved, wrongRead

\* apalache-type: pc Str -> Str
\* apalache-type: hold Str -> (Int -> Bool)
\* apalache-type: pmode Int -> Str
\* apalache-type: wantP Str -> Int
\* apalache-type: wantM Str -> Str
\* apalache-type: qpos Str -> Int
\* apalache-type: resume Str -> Str
\* apalache-type: row Str -> Int
\* apalache-type: cs Str -> Int
\* apalache-type: co Str -> Int
\* apalache-type: got Str -> Bool
\* apalache-type: waits Str -> Bool
\* apalache-type: rowFix Str -> Int
\* apalache-type: lf Str -> Int
\* apalache-type: ops Str -> Int
\* apalache-type: wpage Str -> Int
\* apalache-type: faults Int
\* apalache-type: failed Str -> Bool
\* apalache-type: saved Bool
\* apalache-type: wrongRead Bool

vars == <<pc, hold, pmode, wantP, wantM, qpos, resume, row, cs, co, got, waits, rowFix, lf, ops, wpage, faults,
          failed, saved, wrongRead>>
latch == <<hold, pmode, wantP, wantM, qpos, resume>>
scan == <<row, cs, co, got, waits, rowFix>>
others == <<lf, ops, wpage, faults, failed, saved, wrongRead>>

-----------------------------------------------------------------------------
(* Page latches *)

Waiters(p) == {u \in Threads : wantP[u] = p}
IsFirst(u, p) == wantP[u] = p /\ qpos[u] = 1
\* the queue places after the waiters of G left
PosAfter(G) ==
  [u \in Threads |->
     IF u \in G \/ wantP[u] = NoPage THEN 0
     ELSE qpos[u] - Cardinality({g \in G : wantP[g] = wantP[u] /\ qpos[g] < qpos[u]})]
FirstMode(p) == IF \E u \in Threads : IsFirst(u, p) /\ wantM[u] = "W" THEN "W" ELSE "R"

\* a READ request on a READ-latched page passes no waiter (pgbuf_latch_bcb_upon_fix, case 1)
CanGrant(p, m) == pmode[p] = "N" \/ (m = "R" /\ pmode[p] = "R" /\ Waiters(p) = {})

\* an unconditional fix: granted at once, or the thread queues and sleeps
Fix(t, p, m, next) ==
  IF CanGrant(p, m)
  THEN /\ hold' = [hold EXCEPT ![t][p] = TRUE]
       /\ pmode' = [pmode EXCEPT ![p] = IF @ = "N" THEN m ELSE @]
       /\ pc' = [pc EXCEPT ![t] = next]
       /\ UNCHANGED <<wantP, wantM, qpos, resume>>
  ELSE /\ wantP' = [wantP EXCEPT ![t] = p]
       /\ wantM' = [wantM EXCEPT ![t] = m]
       /\ qpos' = [qpos EXCEPT ![t] = Cardinality(Waiters(p)) + 1]
       /\ resume' = [resume EXCEPT ![t] = next]
       /\ pc' = [pc EXCEPT ![t] = "wait"]
       /\ UNCHANGED <<hold, pmode>>

\* thread t lets go every page of PS it holds; a page left with no holder goes to its first waiter, and with a
\* reader first, to every waiting reader
Freed(t, PS) == {p \in PS : hold[t][p] /\ \A u \in Threads \ {t} : ~hold[u][p]}
Granted(t, PS) ==
  {u \in Threads : wantP[u] \in Freed(t, PS)
                   /\ (IsFirst(u, wantP[u]) \/ (FirstMode(wantP[u]) = "R" /\ wantM[u] = "R"))}
Release(t, PS, next) ==
  LET G == Granted(t, PS)
      F == Freed(t, PS)
  IN
  /\ hold' = [u \in Threads |-> [p \in Pages |->
               IF u = t /\ p \in PS THEN FALSE
               ELSE IF u \in G /\ wantP[u] = p THEN TRUE ELSE hold[u][p]]]
  /\ pmode' = [p \in Pages |-> IF p \in F THEN (IF Waiters(p) = {} THEN "N" ELSE FirstMode(p)) ELSE pmode[p]]
  /\ wantP' = [u \in Threads |-> IF u \in G THEN NoPage ELSE wantP[u]]
  /\ wantM' = [u \in Threads |-> IF u \in G THEN "-" ELSE wantM[u]]
  /\ pc' = [u \in Threads |-> IF u = t THEN next ELSE IF u \in G THEN resume[u] ELSE pc[u]]
  /\ qpos' = PosAfter(G)
  /\ resume' = [u \in Threads |-> IF u \in G THEN "-" ELSE resume[u]]

\* dead-ok: Goto` as called from that arm (TLC attributes the call's sub-expression to the operator's line).
Goto(t, next) == pc' = [pc EXCEPT ![t] = next] /\ UNCHANGED latch

HeldHeap(t) == IF hold[t][3] THEN 3 ELSE IF hold[t][4] THEN 4 ELSE NoPage
NoHeap(t) == ~hold[t][3] /\ ~hold[t][4]
NoLeaf(t) == ~hold[t][1] /\ ~hold[t][2]

-----------------------------------------------------------------------------
(* The innermost index lookup (scan_manager.c scan_next_index_scan) *)

\* the block's answer (qexec_execute_mainblock_internal fixed_scan_xasl, px open_inner_scan chain_waits), as the
\* lookup reads it (cache_last_fix_page around scan_next_index_lookup_heap)
Keep(h) == IF Mutant = "per_row" THEN FALSE ELSE (~waits[h] \/ Mutant = "keep_when_waits")

\* the outer scan gives the next row: the inner scan starts again (scan_reset_scan_block)
OStart(h) ==
  /\ pc[h] = "o_next" /\ row[h] < NOuter
  /\ Goto(h, "i_set")
  /\ row' = [row EXCEPT ![h] = @ + 1] /\ cs' = [cs EXCEPT ![h] = 1] /\ co' = [co EXCEPT ![h] = 1]
  /\ got' = [got EXCEPT ![h] = FALSE] /\ rowFix' = [rowFix EXCEPT ![h] = 0]
  /\ UNCHANGED waits /\ UNCHANGED others

\* the outer scan is through: the block ends its scans (scan_end_scan -> heap_scancache_end)
ODone(h) ==
  /\ pc[h] = "o_next" /\ row[h] = NOuter
  /\ Release(h, Pages, "done")
  /\ UNCHANGED scan /\ UNCHANGED others

\* the head of call_get_next_index_oidset: the heap page goes before the leaf is read
ISet(h) ==
  /\ pc[h] = "i_set"
  /\ IF HeldHeap(h) # NoPage /\ Mutant # "keep_across" THEN Release(h, Heaps, "i_leaf") ELSE Goto(h, "i_leaf")
  /\ UNCHANGED scan /\ UNCHANGED others

\* btree_range_scan latches the leaf of the set
ILeaf(h) ==
  /\ pc[h] = "i_leaf"
  /\ Fix(h, SetLeaf(cs[h]), "R", "i_copy")
  /\ UNCHANGED scan /\ UNCHANGED others

\* the set's OIDs are copied to the scan's OID buffer and the leaf is let go
ICopy(h) ==
  /\ pc[h] = "i_copy"
  /\ Release(h, Leaves, "i_oid")
  /\ UNCHANGED scan /\ UNCHANGED others

\* heap_prepare_object_page: the page held is reused for an OID on it, let go for an OID on another page
IOid(h) ==
  /\ pc[h] = "i_oid"
  /\ LET p == SetPage(cs[h], co[h])
         q == HeldHeap(h)
     IN IF q = NoPage THEN Goto(h, "i_fix") /\ UNCHANGED wrongRead
        ELSE IF q = p THEN Goto(h, "i_row") /\ UNCHANGED wrongRead
        \* dead-ok: the `stale_page` arm of `IOid` (mutant only; sets the violation ghost `wrongRead`).
        ELSE IF Mutant = "stale_page" THEN Goto(h, "i_row") /\ wrongRead' = TRUE
        ELSE Release(h, {q}, "i_fix") /\ UNCHANGED wrongRead
  /\ UNCHANGED scan /\ UNCHANGED <<lf, ops, wpage, faults, failed, saved>>

\* pgbuf_ordered_fix of the OID's page; the ghost counts the fixes of this outer row
IFix(h) ==
  /\ pc[h] = "i_fix"
  /\ Fix(h, SetPage(cs[h], co[h]), "R", "i_row")
  /\ rowFix' = [rowFix EXCEPT ![h] = @ + 1]
  /\ UNCHANGED <<row, cs, co, got, waits>> /\ UNCHANGED others

\* the row is copied (COPY) and the data filter evaluated; a lookup without the keep answer has let the page go
\* (heap_clean_get_context, cache_last_fix_page false)
IRow(h) ==
  /\ pc[h] = "i_row"
  /\ \E q \in BOOLEAN :
       /\ LET next == IF q THEN "i_out" ELSE "i_adv"
          IN IF Keep(h) THEN Goto(h, next) ELSE Release(h, Heaps, next)
       /\ got' = [got EXCEPT ![h] = @ \/ q]
  /\ UNCHANGED <<row, cs, co, waits, rowFix>> /\ UNCHANGED others

\* fault: the lookup or the filter fails (S_ERROR)
IFail(h) ==
  /\ pc[h] = "i_row" /\ "error" \in Faults /\ faults < MaxFault
  /\ Goto(h, "i_err")
  /\ faults' = faults + 1
  /\ UNCHANGED scan /\ UNCHANGED <<lf, ops, wpage, failed, saved, wrongRead>>

\* the row goes to the block; a block that starts a statement for the row (a correlated subquery on the same
\* index, a stored function) reads the index there
IOut(h) ==
  /\ pc[h] = "i_out"
  /\ Goto(h, IF waits[h] THEN "n_leaf" ELSE "i_adv")
  /\ UNCHANGED scan /\ UNCHANGED others

NLeaf(h) ==
  /\ pc[h] = "n_leaf"
  /\ Fix(h, 1, "R", "n_unfix")
  /\ UNCHANGED scan /\ UNCHANGED others

NUnfix(h) ==
  /\ pc[h] = "n_unfix"
  /\ Release(h, Leaves, "i_adv")
  /\ UNCHANGED scan /\ UNCHANGED others

\* the next OID of the set, the next set, or the end of the range (BTREE_END_OF_SCAN)
IAdv(h) ==
  /\ pc[h] = "i_adv"
  /\ IF co[h] < SetLen
     THEN Goto(h, "i_oid") /\ co' = [co EXCEPT ![h] = @ + 1] /\ UNCHANGED cs
     ELSE IF cs[h] < NSets
     THEN Goto(h, "i_set") /\ cs' = [cs EXCEPT ![h] = @ + 1] /\ co' = [co EXCEPT ![h] = 1]
     ELSE Goto(h, "i_end") /\ UNCHANGED cs /\ UNCHANGED co
  /\ UNCHANGED <<row, got, waits, rowFix>> /\ UNCHANGED others

\* fault: a single fetch or semi join inner ends at its first row (scan_handle_single_scan, single_fetched)
EarlyStop(h) ==
  /\ pc[h] = "i_adv" /\ "early_stop" \in Faults /\ got[h]
  /\ Goto(h, "i_stop")
  /\ UNCHANGED scan /\ UNCHANGED others

\* S_END through scan_handle_single_scan: the page goes before the outer scans move
IEnd(h) ==
  /\ pc[h] \in {"i_end", "i_stop"}
  /\ IF Mutant = "no_end_release" THEN Goto(h, "o_next") ELSE Release(h, Heaps, "o_next")
  /\ saved' = (saved \/ (pc[h] = "i_end" /\ rowFix[h] < OidsPerRow))
  /\ UNCHANGED scan /\ UNCHANGED <<lf, ops, wpage, faults, failed, wrongRead>>

\* the statement ends with the error: scan_end_scan lets every page go
IErr(h) ==
  /\ pc[h] = "i_err"
  /\ Release(h, Pages, "done")
  /\ failed' = [failed EXCEPT ![h] = TRUE]
  /\ UNCHANGED scan /\ UNCHANGED <<lf, ops, wpage, faults, saved, wrongRead>>

-----------------------------------------------------------------------------
(* A parallel index scan's worker: lookups under the leaf (px leaf_slot_walker::lookup_heap_row) *)

WLeaf(w) ==
  /\ pc[w] = "w_leaf"
  /\ Fix(w, lf[w], "R", "w_heap")
  /\ UNCHANGED scan /\ UNCHANGED others

WHeap(w) ==
  /\ pc[w] = "w_heap"
  /\ IF hold[w][IWPage(lf[w])] THEN Goto(w, "w_row") ELSE Fix(w, IWPage(lf[w]), "R", "w_row")
  /\ UNCHANGED scan /\ UNCHANGED others

\* the row was copied; the walker lets the heap page go unless it keeps it
WRow(w) ==
  /\ pc[w] = "w_row"
  /\ IF Mutant = "walker_keeps" THEN Goto(w, "w_unleaf") ELSE Release(w, Heaps, "w_unleaf")
  /\ UNCHANGED scan /\ UNCHANGED others

WUnleaf(w) ==
  /\ pc[w] = "w_unleaf"
  /\ Release(w, Leaves, IF lf[w] < 2 THEN "w_next" ELSE "w_end")
  /\ UNCHANGED scan /\ UNCHANGED others

WNext(w) ==
  /\ pc[w] = "w_next"
  /\ Goto(w, "w_leaf")
  /\ lf' = [lf EXCEPT ![w] = @ + 1]
  /\ UNCHANGED scan /\ UNCHANGED <<ops, wpage, faults, failed, saved, wrongRead>>

WEnd(w) ==
  /\ pc[w] \in {"w_end", "w_err"}
  /\ Release(w, Pages, "done")
  /\ failed' = [failed EXCEPT ![w] = @ \/ pc[w] = "w_err"]
  /\ UNCHANGED scan /\ UNCHANGED <<lf, ops, wpage, faults, saved, wrongRead>>

-----------------------------------------------------------------------------
(* Writers: an INSERT writes a leaf, an UPDATE a heap page; one page at a time *)

XFix(x) ==
  /\ pc[x] = "x_start" /\ ops[x] < MaxW
  /\ \E p \in (IF x \in WFs THEN Leaves ELSE Heaps) :
       /\ Fix(x, p, "W", "x_unfix")
       /\ wpage' = [wpage EXCEPT ![x] = p]
  /\ UNCHANGED scan /\ UNCHANGED <<lf, ops, faults, failed, saved, wrongRead>>

XUnfix(x) ==
  /\ pc[x] = "x_unfix"
  /\ Release(x, {wpage[x]}, "x_start")
  /\ ops' = [ops EXCEPT ![x] = @ + 1]
  /\ UNCHANGED scan /\ UNCHANGED <<lf, wpage, faults, failed, saved, wrongRead>>

XDone(x) ==
  /\ pc[x] = "x_start" /\ ops[x] = MaxW
  /\ Goto(x, "done")
  /\ UNCHANGED scan /\ UNCHANGED others

XAbort(x) ==
  /\ pc[x] = "x_abort"
  /\ Release(x, Pages, "done")
  /\ failed' = [failed EXCEPT ![x] = TRUE]
  /\ UNCHANGED scan /\ UNCHANGED <<lf, ops, wpage, faults, saved, wrongRead>>

-----------------------------------------------------------------------------
(* Fault: a waiter gives up (page latch timeout, interrupt). pgbuf_timed_sleep_error_handling: when it was first
   in the queue of a READ-latched page, the readers now at the head join the latch. *)

OnGiveUp(t) == IF t \in HWs THEN "i_err" ELSE IF t \in IWs THEN "w_err" ELSE "x_abort"
Lead(t) ==
  IF IsFirst(t, wantP[t]) /\ pmode[wantP[t]] = "R"
  THEN {u \in Waiters(wantP[t]) \ {t} :
          wantM[u] = "R" /\ \A v \in Waiters(wantP[t]) \ {t} : wantM[v] = "W" => qpos[u] < qpos[v]}
  ELSE {}
GiveUp(t) ==
  /\ "timeout" \in Faults /\ pc[t] = "wait" /\ faults < MaxFault
  /\ LET L == Lead(t)
     IN /\ hold' = [u \in Threads |-> [p \in Pages |-> IF u \in L /\ p = wantP[t] THEN TRUE ELSE hold[u][p]]]
        /\ wantP' = [u \in Threads |-> IF u = t \/ u \in L THEN NoPage ELSE wantP[u]]
        /\ wantM' = [u \in Threads |-> IF u = t \/ u \in L THEN "-" ELSE wantM[u]]
        /\ pc' = [u \in Threads |-> IF u = t THEN OnGiveUp(t) ELSE IF u \in L THEN resume[u] ELSE pc[u]]
        /\ qpos' = PosAfter(L \cup {t})
        /\ resume' = [u \in Threads |-> IF u = t \/ u \in L THEN "-" ELSE resume[u]]
  /\ pmode' = pmode
  /\ faults' = faults + 1
  /\ UNCHANGED scan /\ UNCHANGED <<lf, ops, wpage, failed, saved, wrongRead>>

-----------------------------------------------------------------------------
Init ==
  /\ pc = [t \in Threads |-> IF t \in HWs THEN "o_next" ELSE IF t \in IWs THEN "w_leaf" ELSE "x_start"]
  /\ hold = [t \in Threads |-> [p \in Pages |-> FALSE]]
  /\ pmode = [p \in Pages |-> "N"]
  /\ wantP = [t \in Threads |-> NoPage] /\ wantM = [t \in Threads |-> "-"]
  /\ qpos = [t \in Threads |-> 0] /\ resume = [t \in Threads |-> "-"]
  /\ row = [h \in HWs |-> 0] /\ cs = [h \in HWs |-> 1] /\ co = [h \in HWs |-> 1]
  /\ got = [h \in HWs |-> FALSE] /\ rowFix = [h \in HWs |-> 0]
  /\ waits \in [HWs -> WaitsSet]
  \* the dispatcher may hand a worker any leaf first
  /\ lf \in [IWs -> Leaves]
  /\ ops = [x \in WFs \cup WHs |-> 0] /\ wpage = [x \in WFs \cup WHs |-> NoPage]
  /\ faults = 0 /\ failed = [t \in Threads |-> FALSE] /\ saved = FALSE /\ wrongRead = FALSE

\* every thread is through: the system stops (not a deadlock)
Terminated == /\ \A t \in Threads : pc[t] = "done"
              /\ UNCHANGED vars

Next ==
  \/ \E h \in HWs : \/ OStart(h) \/ ODone(h) \/ ISet(h) \/ ILeaf(h) \/ ICopy(h) \/ IOid(h) \/ IFix(h)
                    \/ IRow(h) \/ IFail(h) \/ IOut(h) \/ NLeaf(h) \/ NUnfix(h) \/ IAdv(h) \/ EarlyStop(h)
                    \/ IEnd(h) \/ IErr(h)
  \/ \E w \in IWs : WLeaf(w) \/ WHeap(w) \/ WRow(w) \/ WUnleaf(w) \/ WNext(w) \/ WEnd(w)
  \/ \E x \in WFs \cup WHs : XFix(x) \/ XUnfix(x) \/ XDone(x) \/ XAbort(x)
  \/ \E t \in Threads : GiveUp(t)
  \/ Terminated

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Properties *)

HPcs == {"o_next", "i_set", "i_leaf", "i_copy", "i_oid", "i_fix", "i_row", "i_out", "n_leaf", "n_unfix", "i_adv",
         "i_end", "i_stop", "i_err", "wait", "done"}
WPcs == {"w_leaf", "w_heap", "w_row", "w_unleaf", "w_next", "w_end", "w_err", "wait", "done"}
XPcs == {"x_start", "x_unfix", "x_abort", "wait", "done"}
Resumes == {"-", "i_copy", "i_row", "n_unfix", "w_heap", "w_row", "x_unfix"}

TypeOK ==
  /\ DOMAIN pc = Threads /\ DOMAIN hold = Threads /\ DOMAIN pmode = Pages
  /\ DOMAIN wantP = Threads /\ DOMAIN wantM = Threads /\ DOMAIN qpos = Threads /\ DOMAIN resume = Threads
  /\ \A t \in Threads : DOMAIN hold[t] = Pages
  /\ \A h \in HWs : pc[h] \in HPcs
  /\ \A w \in IWs : pc[w] \in WPcs
  /\ \A x \in WFs \cup WHs : pc[x] \in XPcs
  /\ \A p \in Pages : pmode[p] \in {"N", "R", "W"}
  /\ \A t \in Threads : /\ wantP[t] \in {NoPage} \cup Pages /\ wantM[t] \in {"-", "R", "W"}
                       /\ qpos[t] >= 0 /\ qpos[t] <= Cardinality(Threads) /\ resume[t] \in Resumes
  /\ DOMAIN row = HWs /\ DOMAIN cs = HWs /\ DOMAIN co = HWs /\ DOMAIN got = HWs /\ DOMAIN waits = HWs
  /\ DOMAIN rowFix = HWs
  /\ \A h \in HWs : /\ row[h] >= 0 /\ row[h] <= NOuter /\ cs[h] \in 1..NSets /\ co[h] \in 1..SetLen
                    /\ rowFix[h] >= 0 /\ rowFix[h] <= OidsPerRow
  /\ DOMAIN lf = IWs /\ \A w \in IWs : lf[w] \in Leaves
  /\ DOMAIN ops = WFs \cup WHs /\ DOMAIN wpage = WFs \cup WHs
  /\ \A x \in WFs \cup WHs : ops[x] >= 0 /\ ops[x] <= MaxW /\ wpage[x] \in {NoPage} \cup Pages
  /\ faults >= 0 /\ faults <= MaxFault /\ DOMAIN failed = Threads
  /\ saved \in BOOLEAN /\ wrongRead \in BOOLEAN

\* C2: the lookup reads a leaf (its next OID set) with no heap page held
ScanLeafNoHeap == \A h \in HWs : (pc[h] = "i_copy" \/ (pc[h] = "wait" /\ resume[h] = "i_copy")) => NoHeap(h)

\* C3: with the keep answer, one fix per run of one page within an OID set; without it, one per OID (develop)
FixBound == \A h \in HWs : rowFix[h] <= (IF waits[h] THEN OidsPerRow ELSE RunsPerRow)

\* C4: a row is read from its own page
SameRows == ~wrongRead

\* C5: no page of the inner scan is held when the outer scan moves
EndNoPage == \A h \in HWs : pc[h] = "o_next" => NoHeap(h) /\ NoLeaf(h)

\* C6: a statement a block starts for a row starts with no heap page of the lookup held
NestedNoHeap ==
  \A h \in HWs : (pc[h] \in {"n_leaf", "n_unfix"} \/ (pc[h] = "wait" /\ resume[h] = "n_unfix")) => NoHeap(h)

\* C7: a parallel index scan's worker reads a leaf with no heap page held
WalkerLeafNoHeap == \A w \in IWs : (pc[w] = "w_heap" \/ (pc[w] = "wait" /\ resume[w] = "w_heap")) => NoHeap(w)

-----------------------------------------------------------------------------
(* Inductive invariant *)

\* a page is latched exactly by its holders, a WRITE latch by one
LatchOK ==
  \A p \in Pages :
    /\ (pmode[p] = "N") = (\A t \in Threads : ~hold[t][p])
    /\ pmode[p] = "W" => \A t, u \in Threads : hold[t][p] /\ hold[u][p] => t = u

\* a waiter waits on a latched page it does not hold, in a queue place of its own; a reader waits on a READ latch
\* only behind a writer (otherwise it would have joined)
WaitOK ==
  \A t \in Threads :
    /\ (pc[t] = "wait") = (wantP[t] # NoPage)
    /\ wantP[t] = NoPage => wantM[t] = "-" /\ qpos[t] = 0 /\ resume[t] = "-"
    /\ wantP[t] # NoPage =>
         /\ wantM[t] \in {"R", "W"} /\ resume[t] # "-" /\ ~hold[t][wantP[t]] /\ pmode[wantP[t]] # "N"
         /\ qpos[t] >= 1 /\ qpos[t] <= Cardinality(Waiters(wantP[t]))
         /\ \A u \in Threads : u # t /\ wantP[u] = wantP[t] => qpos[u] # qpos[t]
         /\ (wantM[t] = "R" /\ pmode[wantP[t]] = "R") =>
              \E u \in Threads : wantP[u] = wantP[t] /\ wantM[u] = "W" /\ qpos[u] < qpos[t]

\* the lookup reads a set from its first OID: ISet starts it there (call_get_next_index_oidset fills the buffer anew)
HSetStart ==
  \A h \in HWs :
    pc[h] \in {"i_set", "i_leaf", "i_copy"} \/ (pc[h] = "wait" /\ resume[h] = "i_copy") => co[h] = 1

\* what the lookup holds at each place of its program
HPlace ==
  \A h \in HWs :
    LET k == OidsUpTo(cs[h], co[h])
        p == SetPage(cs[h], co[h])
        prev == SetPage(cs[h], co[h] - 1)
    IN
    /\ pc[h] \in {"o_next", "i_leaf", "i_fix", "n_leaf", "done"} => NoHeap(h) /\ NoLeaf(h)
    /\ pc[h] = "wait" => NoHeap(h) /\ NoLeaf(h) /\ resume[h] \in {"i_copy", "i_row", "n_unfix"}
    /\ pc[h] = "wait" /\ resume[h] = "i_copy" => wantP[h] = SetLeaf(cs[h]) /\ wantM[h] = "R"
    /\ pc[h] = "wait" /\ resume[h] = "i_row" => wantP[h] = p /\ wantM[h] = "R"
    /\ pc[h] = "wait" /\ resume[h] = "n_unfix" => wantP[h] = 1 /\ wantM[h] = "R" /\ waits[h]
    /\ pc[h] # "wait" => resume[h] = "-"
    /\ pc[h] = "i_set" => NoLeaf(h) /\ co[h] = 1
                          /\ (IF Keep(h) /\ cs[h] > 1 THEN \A q \in Heaps : hold[h][q] = (q = SetPage(cs[h] - 1, SetLen))
                              ELSE NoHeap(h))
    /\ pc[h] = "i_copy" => NoHeap(h) /\ \A l \in Leaves : hold[h][l] = (l = SetLeaf(cs[h]))
    /\ pc[h] = "i_oid" => NoLeaf(h)
                          /\ (IF Keep(h) /\ co[h] > 1 THEN \A q \in Heaps : hold[h][q] = (q = prev) ELSE NoHeap(h))
    \* a lookup that keeps its page fixes again only for an OID on another page than the one before it in the set
    /\ pc[h] = "i_fix" /\ Keep(h) /\ co[h] > 1 => p # prev
    /\ pc[h] = "i_row" => NoLeaf(h) /\ \A q \in Heaps : hold[h][q] = (q = p)
    /\ pc[h] \in {"i_out", "i_adv", "i_end", "i_stop"} =>
         NoLeaf(h) /\ (IF Keep(h) THEN \A q \in Heaps : hold[h][q] = (q = p) ELSE NoHeap(h))
    /\ pc[h] = "n_unfix" => NoHeap(h) /\ \A l \in Leaves : hold[h][l] = (l = 1)
    /\ pc[h] \in {"n_leaf", "n_unfix"} \/ (pc[h] = "wait" /\ resume[h] = "n_unfix") => waits[h]
    /\ pc[h] = "i_err" => NoLeaf(h) /\ \A q \in Heaps : hold[h][q] => q = p
    /\ pc[h] = "i_end" => cs[h] = NSets /\ co[h] = SetLen
    /\ pc[h] = "i_stop" => got[h]
    /\ pc[h] \notin {"o_next", "done"} => row[h] >= 1
    \* the fixes of this outer row so far: the OIDs before this one, or up to it once it is looked up
    /\ pc[h] \in {"i_set", "i_leaf", "i_copy", "i_oid", "i_fix"} \/ (pc[h] = "wait" /\ resume[h] = "i_copy") =>
         rowFix[h] <= (IF waits[h] THEN k - 1 ELSE RunsAt(k - 1))
    /\ pc[h] \in {"i_row", "i_out", "i_adv", "n_leaf", "n_unfix", "i_end", "i_stop", "i_err"}
       \/ (pc[h] = "wait" /\ resume[h] \in {"i_row", "n_unfix"}) =>
         rowFix[h] <= (IF waits[h] THEN k ELSE RunsAt(k))

\* what a parallel index scan's worker holds
WPlace ==
  \A w \in IWs :
    /\ pc[w] \in {"w_leaf", "w_next", "w_end", "done"} => NoHeap(w) /\ NoLeaf(w)
    /\ pc[w] = "wait" => resume[w] \in {"w_heap", "w_row"} /\ wantM[w] = "R"
    /\ pc[w] = "wait" /\ resume[w] = "w_heap" => NoHeap(w) /\ NoLeaf(w) /\ wantP[w] = lf[w]
    /\ pc[w] = "wait" /\ resume[w] = "w_row" =>
         NoHeap(w) /\ wantP[w] = IWPage(lf[w]) /\ \A l \in Leaves : hold[w][l] = (l = lf[w])
    /\ pc[w] # "wait" => resume[w] = "-"
    /\ pc[w] \in {"w_heap", "w_unleaf"} => NoHeap(w) /\ \A l \in Leaves : hold[w][l] = (l = lf[w])
    /\ pc[w] = "w_row" => \A q \in Pages : hold[w][q] = (q = lf[w] \/ q = IWPage(lf[w]))
    /\ pc[w] = "w_err" => NoHeap(w) /\ \A l \in Leaves : hold[w][l] => l = lf[w]
    /\ pc[w] \in {"w_next"} => lf[w] < 2
    /\ pc[w] = "w_end" => lf[w] = 2

\* what a writer holds
XPlace ==
  \A x \in WFs \cup WHs :
    /\ pc[x] \in {"x_start", "x_abort", "done"} => NoHeap(x) /\ NoLeaf(x)
    /\ pc[x] = "wait" => NoHeap(x) /\ NoLeaf(x) /\ resume[x] = "x_unfix" /\ wantM[x] = "W" /\ wantP[x] = wpage[x]
    /\ pc[x] # "wait" => resume[x] = "-"
    /\ pc[x] \in {"x_unfix", "wait"} => wpage[x] \in (IF x \in WFs THEN Leaves ELSE Heaps) /\ ops[x] < MaxW
    /\ pc[x] = "x_unfix" => \A q \in Pages : hold[x][q] = (q = wpage[x])
    /\ pc[x] = "done" => TRUE

IndInv ==
  /\ TypeOK
  /\ LatchOK
  /\ WaitOK
  /\ HPlace
  /\ HSetStart
  /\ WPlace
  /\ XPlace
  /\ ScanLeafNoHeap
  /\ FixBound
  /\ SameRows
  /\ EndNoPage
  /\ NestedNoHeap
  /\ WalkerLeafNoHeap

-----------------------------------------------------------------------------
(* Witnesses: each Not<Outcome> is expected violated *)

\* an outer row's lookup fixed fewer heap pages than it read OIDs
NotSaved == ~saved
\* a writer waits for a heap page the lookup keeps between two of its rows
NotWriterBehindKeep ==
  ~\E h \in HWs, x \in WHs : pc[h] \in {"i_out", "i_adv"} /\ wantP[x] = SetPage(cs[h], co[h])
                               /\ hold[h][SetPage(cs[h], co[h])]
\* every thread is through without an error
NotAllDone == ~\A t \in Threads : pc[t] = "done" /\ ~failed[t]
\* a lookup that failed let every page go
NotFailedClean == ~\E h \in HWs : failed[h] /\ pc[h] = "done"
=============================================================================
