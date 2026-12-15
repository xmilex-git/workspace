------------------------ MODULE WaveStopRelease ------------------------
(* CBRD-28689: a phase 2 worker of a parallel hash join that stops early (LIMIT, error, latch timeout) keeps the heap
   page of its inner scan while it waits at the wave barrier for the leader; a sibling worker queues for the same page
   behind a writer, the writer waits for the stopped worker, and the leader waits for the sibling: a ring that only
   the page latch timeout (300 s) ends. Code read on develop 328cd2326e.

   Roles. Workers: phase 2 workers (hjoin_p2_worker_task). For each probe record that matches, a worker runs the inner
   join chain (emit_row_work -> join_rows): the innermost scan reads NRows rows, all on page P. Leader: the query's
   main thread (hjoin_p2_px_dispatch_wave, hjoin_p2_px_finish). Writers: an UPDATE of a row on P (heap_update WRITE fix).

   The inner scan keeps P between its rows when Keep holds: an index lookup with keep_heap_page (CBRD-28627, within
   one OID set) or a sequential heap scan opened fixed (px open_inner_scan, before CBRD-28627 too); it lets P go at its
   S_END (scan_handle_single_scan). A worker whose write fills the LIMIT quota, or that sees the interrupt another
   worker raised, leaves join_rows with false and its scan where it stopped.

   Options (constant Fix; the user chose "revert_barrier", 2026-12-08):
     "none"        develop: the page goes only in finalize (scan_end_scan), after the leader ended the stage
     "at_stop"     join_rows lets the chain's pages go before it returns false
     "at_barrier"  wave_loop lets the chain's pages go after run_one_wave, before wave_pending--
     "no_keep"     the index lookup keeps no page (CBRD-28627 reverted); a fixed heap scan still keeps
     "revert_barrier"  both "no_keep" and "at_barrier": the design the user chose (2026-12-08)
   Mutant "no_end_release": the inner scan reaches S_END with P still held.

   Latches are pgbuf's (pgbuf_latch_bcb_upon_fix, pgbuf_wakeup_reader_writer, pgbuf_timed_sleep_error_handling), as in
   docs/tla/CBRD-28627: READ joins READ only while no thread waits; waiters queue in order; the last unfix hands the
   latch to the first waiter, and with a reader first, to every waiting reader; a waiter that gives up (latch
   timeout) leaves the queue. *)
EXTENDS Integers, FiniteSets

CONSTANTS Workers, Leaders, Writers, NRec, NRows, NWaves, LimitMin, LimitMax, InnerKinds, Faults, MaxW, MaxFault, Fix,
          Mutant

\* apalache-type: Workers Set(Str)
\* apalache-type: Leaders Set(Str)
\* apalache-type: Writers Set(Str)
\* apalache-type: NRec Int
\* apalache-type: NRows Int
\* apalache-type: NWaves Int
\* apalache-type: LimitMin Int
\* apalache-type: LimitMax Int
\* apalache-type: InnerKinds Set(Str)
\* apalache-type: Faults Set(Str)
\* apalache-type: MaxW Int
\* apalache-type: MaxFault Int
\* apalache-type: Fix Str
\* apalache-type: Mutant Str

ASSUME Assm ==
  /\ NRec \in Nat /\ NRec >= 1 /\ NRows \in Nat /\ NRows >= 1 /\ NWaves \in Nat /\ NWaves >= 1
  /\ LimitMin \in Nat /\ LimitMin >= 1 /\ LimitMax \in Nat /\ LimitMax >= LimitMin /\ MaxW \in Nat /\ MaxFault \in Nat
  /\ InnerKinds # {} /\ InnerKinds \subseteq {"index_keep", "heap_fixed"}
  /\ Faults \subseteq {"error", "timeout"}
  /\ Fix \in {"none", "at_stop", "at_barrier", "no_keep", "revert_barrier"}
  /\ Mutant \in {"none", "no_end_release"}

Threads == Workers \cup Leaders \cup Writers

VARIABLES pc, hold, pmode, wantM, qpos, resume, kind, limit, r, recLeft, drawn, irq, pending, gen, myGen, stageDone,
          wavesLeft, ops, faults

\* apalache-type: pc Str -> Str
\* apalache-type: hold Str -> Bool
\* apalache-type: pmode Str
\* apalache-type: wantM Str -> Str
\* apalache-type: qpos Str -> Int
\* apalache-type: resume Str -> Str
\* apalache-type: kind Str
\* apalache-type: limit Int
\* apalache-type: r Str -> Int
\* apalache-type: recLeft Int
\* apalache-type: drawn Int
\* apalache-type: irq Str
\* apalache-type: pending Int
\* apalache-type: gen Int
\* apalache-type: myGen Str -> Int
\* apalache-type: stageDone Bool
\* apalache-type: wavesLeft Int
\* apalache-type: ops Str -> Int
\* apalache-type: faults Int

vars == <<pc, hold, pmode, wantM, qpos, resume, kind, limit, r, recLeft, drawn, irq, pending, gen, myGen, stageDone,
          wavesLeft, ops, faults>>
latch == <<hold, pmode, wantM, qpos, resume>>
scan == <<kind, limit, r, recLeft, drawn, irq>>
wave == <<pending, gen, myGen, stageDone, wavesLeft>>
others == <<ops, faults>>

-----------------------------------------------------------------------------
(* The page latch of P *)

Waiters == {u \in Threads : wantM[u] # "-"}
IsFirst(u) == wantM[u] # "-" /\ qpos[u] = 1
FirstMode == IF \E u \in Threads : IsFirst(u) /\ wantM[u] = "W" THEN "W" ELSE "R"
PosAfter(G) ==
  [u \in Threads |->
     IF u \in G \/ wantM[u] = "-" THEN 0
     ELSE qpos[u] - Cardinality({g \in G : qpos[g] < qpos[u]})]

\* a READ request on a READ-latched page passes no waiter (pgbuf_latch_bcb_upon_fix, case 1)
CanGrant(m) == pmode = "N" \/ (m = "R" /\ pmode = "R" /\ Waiters = {})

\* an unconditional fix: granted at once, or the thread queues and sleeps
Fix1(t, m, next) ==
  IF CanGrant(m)
  THEN /\ hold' = [hold EXCEPT ![t] = TRUE]
       /\ pmode' = (IF pmode = "N" THEN m ELSE pmode)
       /\ pc' = [pc EXCEPT ![t] = next]
       /\ UNCHANGED <<wantM, qpos, resume>>
  ELSE /\ wantM' = [wantM EXCEPT ![t] = m]
       /\ qpos' = [qpos EXCEPT ![t] = Cardinality(Waiters) + 1]
       /\ resume' = [resume EXCEPT ![t] = next]
       /\ pc' = [pc EXCEPT ![t] = "wait"]
       /\ UNCHANGED <<hold, pmode>>

\* thread t lets P go; a P left with no holder goes to its first waiter, and with a reader first, to every waiting
\* reader
Release(t, next) ==
  LET freed == hold[t] /\ \A u \in Threads \ {t} : ~hold[u]
      G == IF freed THEN {u \in Waiters : IsFirst(u) \/ (FirstMode = "R" /\ wantM[u] = "R")} ELSE {}
  IN
  \* dead-ok: Release`) as called through `RelIf` from `WStop`'s "at_stop" arm (option `option-at-stop` only) and from
  /\ hold' = [u \in Threads |-> IF u = t THEN FALSE ELSE IF u \in G THEN TRUE ELSE hold[u]]
  /\ pmode' = (IF freed THEN (IF Waiters = {} THEN "N" ELSE FirstMode) ELSE pmode)
  /\ wantM' = [u \in Threads |-> IF u \in G THEN "-" ELSE wantM[u]]
  /\ pc' = [u \in Threads |-> IF u = t THEN next ELSE IF u \in G THEN resume[u] ELSE pc[u]]
  /\ qpos' = PosAfter(G)
  /\ resume' = [u \in Threads |-> IF u \in G THEN "-" ELSE resume[u]]

\* dead-ok: Goto`) as called from `IEnd`'s mutant arm (`no_end_release`), from `RelIf` inside
Goto(t, next) == pc' = [pc EXCEPT ![t] = next] /\ UNCHANGED latch

\* let P go when held, else only move
RelIf(t, next) == IF hold[t] THEN Release(t, next) ELSE Goto(t, next)

-----------------------------------------------------------------------------
(* A phase 2 worker (query_hash_join.c hjoin_p2_worker_task) *)

\* the inner scan keeps P between its rows: keep_heap_page of the index lookup (px open_inner_scan, CBRD-28627), or
\* the fixed sequential heap scan (open_inner_scan fixed_scan); with CBRD-28627 reverted only the heap scan keeps
Keep == IF Fix \in {"no_keep", "revert_barrier"} THEN kind = "heap_fixed" ELSE TRUE

\* dead-ok: Raise`) as called from `GiveUp`, and ``, ``, ``, ``, ``, ``, ``, ``, ``, ``, `` (`GiveUp`): the latch timeout fault,...
Raise(code) == irq' = (IF irq = "none" THEN code ELSE irq)

\* wave_loop: wave_cv.wait until a new wave or the end of the stage
WWake(w) ==
  /\ pc[w] = "w_idle" /\ (gen # myGen[w] \/ stageDone)
  /\ IF stageDone THEN Goto(w, "w_fin") /\ UNCHANGED myGen
     ELSE Goto(w, "w_rec") /\ myGen' = [myGen EXCEPT ![w] = gen]
  /\ UNCHANGED scan /\ UNCHANGED <<pending, gen, stageDone, wavesLeft>> /\ UNCHANGED others

\* run_large_pages_wave: the interrupt check, then the next probe record (next_page fetch_add); a record that
\* matches starts the inner chain again (emit_row_work: qexec_reset_sa_inner_scan_block)
WRec(w) ==
  /\ pc[w] = "w_rec"
  /\ IF irq # "none" \/ recLeft = 0
     THEN Goto(w, "w_end") /\ UNCHANGED <<recLeft, r>>
     ELSE /\ Goto(w, "i_fix")
          /\ recLeft' = recLeft - 1 /\ r' = [r EXCEPT ![w] = 1]
  /\ UNCHANGED <<kind, limit, drawn, irq>> /\ UNCHANGED wave /\ UNCHANGED others

\* heap_prepare_object_page: the page held is reused; else pgbuf_ordered_fix READ (heap_scan: the fixed scan's page)
IFix(w) ==
  /\ pc[w] = "i_fix"
  /\ IF hold[w] THEN Goto(w, "i_row") ELSE Fix1(w, "R", "i_row")
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED others

\* heap_get_visible_version copies the row; the page goes back to the scan cache (keep) or is let go
IRow(w) ==
  /\ pc[w] = "i_row"
  /\ IF Keep THEN Goto(w, "i_write") ELSE Release(w, "i_write")
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED others

\* fault: the lookup or its filter fails (S_ERROR); join_rows: set_worker_error, return false. A scan that keeps its
\* page still holds it; a lookup that keeps none let it go on the way out (heap_clean_get_context)
IFail(w) ==
  /\ pc[w] = "i_row" /\ "error" \in Faults /\ faults < MaxFault
  /\ IF Keep THEN Goto(w, "w_stop") ELSE Release(w, "w_stop")
  /\ Raise("error") /\ faults' = faults + 1
  /\ UNCHANGED <<kind, limit, r, recLeft, drawn>> /\ UNCHANGED wave /\ UNCHANGED ops

\* list_rh->write: ATOMIC_DRAW from the LIMIT quota; the row past the quota is skipped and INST_NUM_SATISFIED raised
IWrite(w) ==
  /\ pc[w] = "i_write"
  /\ Goto(w, "i_chk")
  /\ drawn' = drawn + 1
  /\ IF drawn + 1 > limit THEN Raise("limit") ELSE UNCHANGED irq
  /\ UNCHANGED <<kind, limit, r, recLeft>> /\ UNCHANGED wave /\ UNCHANGED others

\* join_rows: an interrupt (this worker's or another's) returns false; else the scan's next row or its S_END
IChk(w) ==
  /\ pc[w] = "i_chk"
  /\ IF irq # "none" THEN Goto(w, "w_stop") /\ UNCHANGED r
     ELSE IF r[w] < NRows THEN Goto(w, "i_fix") /\ r' = [r EXCEPT ![w] = @ + 1]
     ELSE Goto(w, "i_end") /\ UNCHANGED r
  /\ UNCHANGED <<kind, limit, recLeft, drawn, irq>> /\ UNCHANGED wave /\ UNCHANGED others

\* scan_handle_single_scan, S_END: the page the scan kept goes before the caller sees S_END (CBRD-28627 IEnd)
IEnd(w) ==
  /\ pc[w] = "i_end"
  /\ IF Mutant = "no_end_release" THEN Goto(w, "w_rec") ELSE RelIf(w, "w_rec")
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED others

\* join_rows returns false (option "at_stop": it lets the chain's pages go first)
WStop(w) ==
  /\ pc[w] = "w_stop"
  /\ IF Fix = "at_stop" THEN RelIf(w, "w_end") ELSE Goto(w, "w_end")
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED others

\* run_one_wave returned (options "at_barrier", "revert_barrier": wave_loop lets the chain's pages go first)
WEnd(w) ==
  /\ pc[w] = "w_end"
  /\ IF Fix \in {"at_barrier", "revert_barrier"} THEN RelIf(w, "w_bar") ELSE Goto(w, "w_bar")
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED others

\* wave_loop: wave_pending-- under wave_mu, done_cv.notify_one at zero
WBar(w) ==
  /\ pc[w] = "w_bar"
  /\ Goto(w, "w_idle") /\ pending' = pending - 1
  /\ UNCHANGED scan /\ UNCHANGED <<gen, myGen, stageDone, wavesLeft>> /\ UNCHANGED others

\* finalize: scan_end_scan of every inner spec (heap_scancache_end lets a kept page go)
WFin(w) ==
  /\ pc[w] = "w_fin"
  /\ RelIf(w, "done")
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED others

-----------------------------------------------------------------------------
(* The leader (hjoin_p2_px_dispatch_wave, hjoin_p2_px_finish) *)

\* the next wave while there is one and no interrupt (dispatch_wave returns stop_early or an error otherwise)
LDisp(l) ==
  /\ pc[l] = "l_disp"
  /\ IF wavesLeft > 0 /\ irq = "none"
     THEN /\ Goto(l, "l_wait")
          /\ pending' = Cardinality(Workers) /\ gen' = gen + 1 /\ wavesLeft' = wavesLeft - 1
          /\ recLeft' = NRec
     ELSE Goto(l, "l_fin") /\ UNCHANGED pending /\ UNCHANGED gen /\ UNCHANGED wavesLeft /\ UNCHANGED recLeft
  /\ UNCHANGED <<kind, limit, r, drawn, irq>> /\ UNCHANGED <<myGen, stageDone>> /\ UNCHANGED others

\* done_cv.wait until wave_pending == 0
LWait(l) ==
  /\ pc[l] = "l_wait" /\ pending = 0
  /\ Goto(l, "l_disp")
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED others

\* hjoin_p2_px_finish: stage_done = true, wave_cv.notify_all
LFin(l) ==
  /\ pc[l] = "l_fin"
  /\ Goto(l, "l_join") /\ stageDone' = TRUE
  /\ UNCHANGED scan /\ UNCHANGED <<pending, gen, myGen, wavesLeft>> /\ UNCHANGED others

\* worker_manager->wait_workers
LJoin(l) ==
  /\ pc[l] = "l_join" /\ \A w \in Workers : pc[w] = "done"
  /\ Goto(l, "done")
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED others

-----------------------------------------------------------------------------
(* A writer of a row on P (UPDATE: heap_update fixes P WRITE) *)

UFix(u) ==
  /\ pc[u] = "u_fix"
  /\ IF ops[u] < MaxW THEN Fix1(u, "W", "u_unfix") ELSE Goto(u, "done")
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED others

UUnfix(u) ==
  /\ pc[u] = "u_unfix"
  /\ Release(u, "u_fix") /\ ops' = [ops EXCEPT ![u] = @ + 1]
  /\ UNCHANGED scan /\ UNCHANGED wave /\ UNCHANGED faults

-----------------------------------------------------------------------------
(* Fault: a waiter gives up (page latch timeout). pgbuf_timed_sleep_error_handling: when it was first in the queue
   of a READ-latched page, the readers now at the head join the latch. A worker's lookup returns S_ERROR (join_rows:
   set_worker_error, return false); a writer's transaction aborts. *)

Lead(t) ==
  IF IsFirst(t) /\ pmode = "R"
  THEN {u \in Waiters \ {t} :
          wantM[u] = "R" /\ \A v \in Waiters \ {t} : wantM[v] = "W" => qpos[u] < qpos[v]}
  ELSE {}
GiveUp(t) ==
  /\ "timeout" \in Faults /\ pc[t] = "wait" /\ faults < MaxFault
  /\ LET L == Lead(t)
     \* dead-ok: Raise`) as called from `GiveUp`, and ``, ``, ``, ``, ``, ``, ``, ``, ``, ``, `` (`GiveUp`): the latch timeout fault,...
     IN /\ hold' = [u \in Threads |-> IF u \in L THEN TRUE ELSE hold[u]]
        /\ wantM' = [u \in Threads |-> IF u = t \/ u \in L THEN "-" ELSE wantM[u]]
        /\ pc' = [u \in Threads |->
                    IF u = t THEN (IF t \in Workers THEN "w_stop" ELSE "done")
                    ELSE IF u \in L THEN resume[u] ELSE pc[u]]
        /\ qpos' = PosAfter(L \cup {t})
        /\ resume' = [u \in Threads |-> IF u = t \/ u \in L THEN "-" ELSE resume[u]]
  /\ pmode' = pmode
  /\ IF t \in Workers THEN Raise("error") ELSE UNCHANGED irq
  /\ faults' = faults + 1
  /\ UNCHANGED <<kind, limit, r, recLeft, drawn>> /\ UNCHANGED wave /\ UNCHANGED ops

-----------------------------------------------------------------------------
Init ==
  /\ pc = [t \in Threads |-> IF t \in Workers THEN "w_idle" ELSE IF t \in Leaders THEN "l_disp" ELSE "u_fix"]
  /\ hold = [t \in Threads |-> FALSE] /\ pmode = "N"
  /\ wantM = [t \in Threads |-> "-"] /\ qpos = [t \in Threads |-> 0] /\ resume = [t \in Threads |-> "-"]
  /\ kind \in InnerKinds
  /\ limit \in LimitMin..LimitMax
  /\ r = [w \in Workers |-> 1]
  /\ recLeft = 0 /\ drawn = 0 /\ irq = "none"
  /\ pending = 0 /\ gen = 0 /\ myGen = [w \in Workers |-> 0] /\ stageDone = FALSE /\ wavesLeft = NWaves
  /\ ops = [u \in Writers |-> 0] /\ faults = 0

\* every thread is through: the system stops (not a deadlock)
Terminated == /\ \A t \in Threads : pc[t] = "done"
              /\ UNCHANGED vars

Next ==
  \/ \E w \in Workers : \/ WWake(w) \/ WRec(w) \/ IFix(w) \/ IRow(w) \/ IFail(w) \/ IWrite(w) \/ IChk(w) \/ IEnd(w)
                        \/ WStop(w) \/ WEnd(w) \/ WBar(w) \/ WFin(w)
  \/ \E l \in Leaders : LDisp(l) \/ LWait(l) \/ LFin(l) \/ LJoin(l)
  \/ \E u \in Writers : UFix(u) \/ UUnfix(u)
  \/ \E t \in Threads : GiveUp(t)
  \/ Terminated

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Properties *)

WPcs == {"w_idle", "w_rec", "i_fix", "i_row", "i_write", "i_chk", "i_end", "w_stop", "w_end", "w_bar", "w_fin",
         "wait", "done"}
LPcs == {"l_disp", "l_wait", "l_fin", "l_join", "done"}
UPcs == {"u_fix", "u_unfix", "wait", "done"}

TypeOK ==
  /\ DOMAIN pc = Threads /\ DOMAIN hold = Threads /\ DOMAIN wantM = Threads /\ DOMAIN qpos = Threads
  /\ DOMAIN resume = Threads
  /\ \A w \in Workers : pc[w] \in WPcs
  /\ \A l \in Leaders : pc[l] \in LPcs
  /\ \A u \in Writers : pc[u] \in UPcs
  /\ pmode \in {"N", "R", "W"}
  /\ \A t \in Threads : /\ hold[t] \in BOOLEAN /\ wantM[t] \in {"-", "R", "W"}
                       /\ qpos[t] >= 0 /\ qpos[t] <= Cardinality(Threads)
                       /\ resume[t] \in {"-", "i_row", "u_unfix"}
  /\ kind \in InnerKinds /\ limit >= LimitMin /\ limit <= LimitMax
  /\ DOMAIN r = Workers /\ DOMAIN myGen = Workers
  /\ \A w \in Workers : r[w] >= 1 /\ r[w] <= NRows /\ myGen[w] >= 0 /\ myGen[w] <= NWaves
  /\ recLeft >= 0 /\ recLeft <= NRec /\ drawn >= 0 /\ irq \in {"none", "limit", "error"}
  /\ pending >= 0 /\ pending <= Cardinality(Workers) /\ gen >= 0 /\ gen <= NWaves
  /\ stageDone \in BOOLEAN /\ wavesLeft >= 0 /\ wavesLeft <= NWaves
  /\ DOMAIN ops = Writers /\ \A u \in Writers : ops[u] >= 0 /\ ops[u] <= MaxW
  /\ faults >= 0 /\ faults <= MaxFault

\* C2: a worker that waits for the leader at the wave barrier holds no page
BarrierNoPage == \A w \in Workers : pc[w] = "w_idle" => ~hold[w]

\* C4: a worker that ends a wave without stopping early holds no page at its end (the scan's S_END let it go)
EndWaveNoPage == \A w \in Workers : pc[w] \in {"w_rec", "w_end", "w_bar"} /\ irq = "none" => ~hold[w]

\* witnesses (each expected violated)
NotStopHolding == ~\E w \in Workers : pc[w] = "w_stop" /\ hold[w]
NotSiblingBehindWriter ==
  ~\E w \in Workers, u \in Writers :
     /\ wantM[w] = "R" /\ wantM[u] = "W" /\ qpos[u] < qpos[w] /\ \E v \in Workers : hold[v]
NotWriterBehindKeep ==
  ~\E u \in Writers, w \in Workers : wantM[u] = "W" /\ hold[w] /\ pc[w] \in {"i_write", "i_chk", "i_fix"}
NotLimitDone == ~(irq = "limit" /\ \A t \in Threads : pc[t] = "done")
NotFailedDone == ~(irq = "error" /\ \A t \in Threads : pc[t] = "done")

-----------------------------------------------------------------------------
(* Inductive invariant (for the options that let the page go: "revert_barrier", "at_barrier", "at_stop"; Mutant
   "none") *)

\* P is latched exactly by its holders, a WRITE latch by one
LatchOK ==
  /\ (pmode = "N") = (\A t \in Threads : ~hold[t])
  /\ pmode = "W" => \A t, u \in Threads : hold[t] /\ hold[u] => t = u

\* a waiter waits on a latched P it does not hold, in a queue place of its own; a reader waits on a READ latch only
\* behind a writer (otherwise it would have joined)
WaitOK ==
  \A t \in Threads :
    /\ (pc[t] = "wait") = (wantM[t] # "-")
    /\ wantM[t] = "-" => qpos[t] = 0 /\ resume[t] = "-"
    /\ wantM[t] # "-" =>
         /\ resume[t] # "-" /\ ~hold[t] /\ pmode # "N"
         /\ qpos[t] >= 1 /\ qpos[t] <= Cardinality(Waiters)
         /\ \A u \in Threads : u # t /\ wantM[u] # "-" => qpos[u] # qpos[t]
         /\ (wantM[t] = "R" /\ pmode = "R") => \E u \in Threads : wantM[u] = "W" /\ qpos[u] < qpos[t]

\* what a worker holds at each place of its program
WPlace ==
  \A w \in Workers :
    /\ pc[w] \in {"w_idle", "w_rec", "w_bar", "w_fin", "done"} => ~hold[w]
    /\ pc[w] = "wait" => wantM[w] = "R" /\ resume[w] = "i_row" /\ (Keep => r[w] = 1)
    /\ pc[w] # "wait" => resume[w] = "-"
    /\ pc[w] = "i_fix" => hold[w] = (Keep /\ r[w] > 1)
    /\ pc[w] = "i_row" => hold[w]
    /\ pc[w] \in {"i_write", "i_chk", "i_end"} => hold[w] = Keep
    /\ pc[w] = "i_end" => r[w] = NRows
    /\ pc[w] = "w_end" => (hold[w] => irq # "none" /\ Fix \in {"at_barrier", "revert_barrier"})
    /\ pc[w] \in {"w_stop", "w_end"} => (hold[w] => Keep)
    /\ pc[w] = "w_stop" => irq # "none"
    /\ pc[w] = "i_chk" => drawn >= 1

\* the leader, the barrier count and the wave generation
LPlace ==
  \A l \in Leaders :
    /\ gen = NWaves - wavesLeft
    /\ stageDone = (pc[l] \in {"l_join", "done"})
    /\ \A w \in Workers : myGen[w] = gen \/ (myGen[w] = gen - 1 /\ pc[w] = "w_idle")
    /\ pc[l] \in {"l_disp", "l_fin"} =>
         pending = 0 /\ \A w \in Workers : pc[w] = "w_idle" /\ myGen[w] = gen
    /\ pc[l] = "l_wait" =>
         /\ gen >= 1
         /\ pending = Cardinality({w \in Workers : ~(pc[w] = "w_idle" /\ myGen[w] = gen)})
    /\ pc[l] \in {"l_join", "done"} =>
         pending = 0 /\ \A w \in Workers : pc[w] \in {"w_idle", "w_fin", "done"} /\ myGen[w] = gen
    /\ pc[l] = "done" => \A w \in Workers : pc[w] = "done"
    /\ \A w \in Workers : pc[w] \notin {"w_idle", "w_fin", "done"} => pc[l] = "l_wait"
    /\ gen = 0 => pc[l] = "l_disp" /\ recLeft = 0 /\ drawn = 0 /\ irq = "none"

\* a writer holds P only between its fix and unfix
UPlace ==
  \A u \in Writers :
    /\ pc[u] = "u_unfix" => hold[u] /\ pmode = "W" /\ ops[u] < MaxW
    /\ pc[u] = "wait" => wantM[u] = "W" /\ resume[u] = "u_unfix" /\ ops[u] < MaxW
    /\ pc[u] \in {"u_fix", "done"} => ~hold[u]
    /\ pc[u] # "wait" => resume[u] = "-"

\* the interrupt: LIMIT only after the quota is drawn, an error only by a fault
IrqOK ==
  /\ irq = "limit" => drawn > limit
  /\ irq = "none" => drawn <= limit
  /\ irq = "error" => faults >= 1

IndInv ==
  /\ TypeOK
  /\ LatchOK
  /\ WaitOK
  /\ WPlace
  /\ LPlace
  /\ UPlace
  /\ IrqOK
  /\ BarrierNoPage
  /\ EndWaveNoPage
=============================================================================
