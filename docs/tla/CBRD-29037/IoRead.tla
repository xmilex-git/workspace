------------------------------- MODULE IoRead -------------------------------
(* Data page disk reads counted by the page buffer (page_buffer.c pgbuf_claim_bcb_for_fix) and the two
   readers of the count: statdump's Num_data_page_ioreads (perfmon PSTAT_PB_NUM_IOREADS) and the batched
   nested-loop join's miss signal (scan_manager.c scan_next_index_lookup_heap compares a counter before
   and after the heap lookup).  Two threads of one transaction look up heap pages: the leader "L" (its
   perfmon destination is the transaction's array) and a parallel worker "W" (its own array when the
   statement is traced or watched, else none: perfmon_parallel_stats_needed).  A statdump of another
   transaction watches the whole time, so perfmon is tracking (perfmon_is_perf_tracking).
   Design is the counting design under decision; Mutant breaks one part of the develop design.  Rows says
   whether a transaction's tran_stats row keeps its address when perfmon_expand_tran_stats grows the table
   ("move": develop, the values are copied to a new block; "stable"); NX bounds those expansions.  Borrow
   adds a third thread H that borrows the transaction index (a GROUP BY or other parallel helper) and reads
   one page from disk: "none" (no such read), "array" (its perfmon add goes to its own array or the global
   value only), "row" (into the transaction's tran_stats row, as a borrowed thread without an array does
   whenever that row is written).  Fold says where a thread outside the query (H: a daemon such as a vacuum
   worker, a request that is not a query) adds its reads in the fold designs: "none" or "own" (at the end of its
   own loop or request).  NW bounds the times statdump stops or starts watching. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Design, Mutant, ArrMode, Rows, Borrow, Fold, K, NP, NE, NX, NW
\* apalache-type: Design Str
\* apalache-type: Mutant Str
\* apalache-type: ArrMode Str
\* apalache-type: Rows Str
\* apalache-type: Borrow Str
\* apalache-type: Fold Str
\* apalache-type: K Int
\* apalache-type: NP Int
\* apalache-type: NE Int
\* apalache-type: NX Int
\* apalache-type: NW Int

Thr == {"L", "W"}
Pages == 1..NP
Look == {"fix", "read", "store", "wait", "end"}      \* inside one heap lookup's before/after window

VARIABLES buf, pc, page, nlk, tcnt, gstat, tstat, wstat, tlw, wlw, wArr, merged, pend, nx, hcnt, hr, before, ev,
          missed, own, pr, phys, nev, sigErr, sigOwn, twoMech, waited, wmiss,
          watch, nw, wphys, tphys, fdone, hfold, rdg, gacc, snap
\* apalache-type: buf Int -> Str
\* apalache-type: pc Str -> Str
\* apalache-type: page Str -> Int
\* apalache-type: nlk Str -> Int
\* apalache-type: tcnt Str -> Int
\* apalache-type: gstat Int
\* apalache-type: tstat Int
\* apalache-type: wstat Int
\* apalache-type: tlw Int
\* apalache-type: wlw Int
\* apalache-type: wArr Bool
\* apalache-type: merged Bool
\* apalache-type: pend Str
\* apalache-type: nx Int
\* apalache-type: hcnt Int
\* apalache-type: hr Int
\* apalache-type: before Str -> Int
\* apalache-type: ev Str -> Int
\* apalache-type: missed Str -> Bool
\* apalache-type: own Str -> Bool
\* apalache-type: pr Str -> Int
\* apalache-type: phys Int
\* apalache-type: nev Int
\* apalache-type: sigErr Bool
\* apalache-type: sigOwn Bool
\* apalache-type: twoMech Bool
\* apalache-type: waited Bool
\* apalache-type: wmiss Bool
\* apalache-type: watch Bool
\* apalache-type: nw Int
\* apalache-type: wphys Int
\* apalache-type: tphys Str -> Int
\* apalache-type: fdone Str -> Bool
\* apalache-type: hfold Bool
\* apalache-type: rdg Bool
\* apalache-type: gacc Int
\* apalache-type: snap Int

vars == <<buf, pc, page, nlk, tcnt, gstat, tstat, wstat, tlw, wlw, wArr, merged, pend, nx, hcnt, hr, before, ev,
          missed, own, pr, phys, nev, sigErr, sigOwn, twoMech, waited, wmiss,
          watch, nw, wphys, tphys, fdone, hfold, rdg, gacc, snap>>
fvars == <<watch, nw, wphys, tphys, fdone, hfold, rdg, gacc, snap>>

\* buf[p]: "out" (not in the buffer), "loading" (a holder reads it: pgbuf_lock_page holder), "in".
\* tcnt[t]: the thread entry counter (develop: pgbuf_io_read_cnt; fold_*: the one counter).
\* gstat, tstat, wstat: perfmon PSTAT_PB_NUM_IOREADS in global_stats, tran_stats[tran] and W's m_px_stats.
\* wArr: W got its own array (trace or watch of the transaction at the statement start); the leader's
\*   tran_stats is written in develop under the same condition (is_watching[tran] or on_trace).
\* before[t]: the counter the lookup compares, read before the heap call.  ev[t]: reads and finished
\*   waits of t in the current lookup.  missed[t]: this lookup did not find its page in the buffer.
\* tlw, wlw: perfmon PSTAT_LK_NUM_WAITED_ON_PAGES (Num_page_locks_waits) in L's tran_stats row and W's array,
\*   read only by perfmon_lockwait.
\* watch: someone watches statistics (perfmon_is_perf_tracking: n_watchers > 0).  nw: watch changes so far.
\* wphys: physical reads made while watched (ghost; = phys when nobody stops watching).
\* tphys[t]: the fold designs' thread entry field of disk reads (all volumes); hcnt holds
\*   H's; pull counts there only the reads made while someone watches.  fdone[t]: t's query end folded it;
\*   hfold: H folded.  rdg: a read step wrote the global value (ghost of the cost claim).
\* gacc, snap: pull_snap's value kept at the last watch stop and the thread field sum at the last watch start.
\* own[t]: this lookup read its page from disk itself.
\* pr[t], phys: physical reads by t and in all (ghosts).  sigErr: a lookup's signal differed from
\*   missed; sigOwn: from own (ghosts).  twoMech: one physical read raised both the thread entry counter
\*   and perfmon.
\* pend: L loaded its tran_stats row to add a read ("cur"), and the table grew since ("stale": the add
\*   lands in the retired block).  nx: expansions so far.

\* The designs where the batched join reads perfmon instead of the thread entry counter: perfmon_always
\* counts PSTAT_PB_NUM_IOREADS into the thread's own values whether or not anyone watches and removes the
\* thread entry counter; perfmon_wait also counts there the waits for another thread's read; perfmon_lockwait
\* keeps reads there and has the join add the page lock waits perfmon already counts (pgbuf_lock_page).
PerfmonSig == Design \in {"perfmon_always", "perfmon_wait", "perfmon_lockwait"}

\* The value scan_next_index_lookup_heap compares around the heap call.
Sig(t) ==
  IF PerfmonSig
  THEN IF t = "L" THEN tstat + tlw ELSE IF wArr THEN wstat + wlw ELSE 0
  ELSE tcnt[t]

\* The designs the owner proposed on 2026-12-17 (round 1 again): the thread entry counters stay (pgbuf_io_read_cnt
\* of misses for the join, a field of disk reads), a read writes no global value; fold_end adds a thread's disk
\* reads to Num_data_page_ioreads at its query end when someone watches; pull counts in the thread field only the
\* reads made while someone watches (the check perfmon_inc_stat_for_trace makes today) and sums the fields of every
\* thread entry when statdump reads the value (the walk of pgbuf_monitor_sum_fix_req).  pull_snap (the owner's
\* second question): the field is raised on every read with no watch check, and the watched window is rebuilt
\* from the sum taken when watching starts (n_watchers 0 -> 1) and added when it stops (1 -> 0).
FoldSig == Design \in {"fold_end", "pull", "pull_snap"}
SumT == tphys["L"] + tphys["W"] + hcnt

\* statdump's Num_data_page_ioreads (the global value).
GView ==
  IF Design \in {"fold_read", "fold_wait"} THEN tcnt["L"] + tcnt["W"] + hcnt
  ELSE IF Design = "pull" THEN SumT
  ELSE IF Design = "pull_snap" THEN gacc + (IF watch THEN SumT - snap ELSE 0)
  ELSE gstat

PerfmonCounts == Design \in {"develop", "perfmon_always", "perfmon_wait", "perfmon_lockwait"}
ThreadCounts == Design \in {"develop", "fold_read", "fold_wait", "fold_end", "pull", "pull_snap"}

\* L's tran_stats row gets the read: develop only while watched or traced, the perfmon designs always.
LLocal == wArr \/ PerfmonSig

Init ==
  /\ buf = [p \in Pages |-> "out"]
  /\ pc = [t \in Thr |-> "idle"]
  /\ page = [t \in Thr |-> 0]
  /\ nlk = [t \in Thr |-> 0]
  /\ tcnt = [t \in Thr |-> 0]
  /\ gstat = 0 /\ tstat = 0 /\ wstat = 0 /\ tlw = 0 /\ wlw = 0
  /\ wArr \in IF ArrMode = "always" THEN {TRUE} ELSE BOOLEAN
  /\ merged = FALSE
  /\ pend = "none"
  /\ nx = 0
  /\ hcnt = 0 /\ hr = 0
  /\ before = [t \in Thr |-> 0]
  /\ ev = [t \in Thr |-> 0]
  /\ missed = [t \in Thr |-> FALSE]
  /\ own = [t \in Thr |-> FALSE]
  /\ pr = [t \in Thr |-> 0]
  /\ phys = 0
  /\ nev = 0
  /\ sigErr = FALSE /\ sigOwn = FALSE /\ twoMech = FALSE /\ waited = FALSE /\ wmiss = FALSE
  /\ watch = TRUE /\ nw = 0 /\ wphys = 0 /\ tphys = [t \in Thr |-> 0] /\ fdone = [t \in Thr |-> FALSE]
  /\ hfold = FALSE /\ rdg = FALSE /\ gacc = 0 /\ snap = 0

\* scan_next_index_lookup_heap: io_before is read, then heap_get_visible_version fixes the page.
Start(t) ==
  /\ pc[t] = "idle" /\ nlk[t] < K
  /\ \E p \in Pages : page' = [page EXCEPT ![t] = p]
  /\ before' = [before EXCEPT ![t] = Sig(t)]
  /\ ev' = [ev EXCEPT ![t] = 0]
  /\ missed' = [missed EXCEPT ![t] = FALSE]
  /\ own' = [own EXCEPT ![t] = FALSE]
  /\ nlk' = [nlk EXCEPT ![t] = @ + 1]
  /\ pc' = [pc EXCEPT ![t] = "fix"]
  /\ UNCHANGED <<buf, tcnt, gstat, tstat, wstat, tlw, wlw, wArr, merged, pend, nx, hcnt, hr, pr, phys, nev, sigErr, sigOwn, twoMech,
                 waited, wmiss>>
  /\ UNCHANGED fvars

\* pgbuf_fix: the hash chain has the page (hit), or pgbuf_claim_bcb_for_fix: pgbuf_lock_page makes t the
\* holder and t reads the page (dwb_read_page / fileio_read), or another thread holds it and t sleeps.
\* A read raises the counters: the thread entry counter, perfmon's global value (atomic), W's own array; L's
\* tran_stats row is a plain add through the row pointer, so it is its own step (Store).
Fix(t) ==
  /\ pc[t] = "fix"
  /\ LET p == page[t] IN
     \/ /\ buf[p] = "in"
        /\ pc' = [pc EXCEPT ![t] = "end"]
        /\ UNCHANGED <<buf, tcnt, gstat, wstat, pend, ev, missed, own, pr, phys, twoMech, waited, wmiss>>
        /\ UNCHANGED fvars
     \/ /\ buf[p] = "out"
        /\ buf' = [buf EXCEPT ![p] = "loading"]
        /\ LET st == PerfmonCounts /\ t = "L" /\ LLocal IN
           /\ pc' = [pc EXCEPT ![t] = IF st THEN "store" ELSE "read"]
           /\ pend' = IF st THEN "cur" ELSE pend
        /\ ev' = [ev EXCEPT ![t] = @ + 1]
        /\ missed' = [missed EXCEPT ![t] = TRUE]
        /\ own' = [own EXCEPT ![t] = TRUE]
        /\ pr' = [pr EXCEPT ![t] = @ + 1]
        /\ phys' = phys + 1
        /\ wphys' = IF watch THEN wphys + 1 ELSE wphys
        /\ tcnt' = IF ThreadCounts THEN [tcnt EXCEPT ![t] = @ + 1] ELSE tcnt
        /\ tphys' = IF Design \in {"fold_end", "pull_snap"} \/ (Design = "pull" /\ (watch \/ Mutant = "pull_all")) THEN [tphys EXCEPT ![t] = @ + 1] ELSE tphys
        \* perfmon_inc_stat_for_trace adds to the global value only while someone watches
        /\ gstat' = IF PerfmonCounts /\ watch THEN gstat + 1 ELSE gstat
        /\ rdg' = (rdg \/ (PerfmonCounts /\ watch))
        /\ UNCHANGED <<watch, nw, fdone, hfold, gacc, snap>>
        /\ wstat' = IF PerfmonCounts /\ t = "W" /\ wArr THEN wstat + 1 ELSE wstat
        /\ twoMech' = (twoMech \/ (ThreadCounts /\ PerfmonCounts))
        /\ wmiss' = (wmiss \/ t = "W")
        /\ UNCHANGED waited
     \/ /\ buf[p] = "loading"
        /\ pc' = [pc EXCEPT ![t] = "wait"]
        /\ missed' = [missed EXCEPT ![t] = TRUE]
        /\ waited' = TRUE
        /\ wmiss' = (wmiss \/ t = "W")
        /\ UNCHANGED <<buf, tcnt, gstat, wstat, pend, ev, own, pr, phys, twoMech>>
        /\ UNCHANGED fvars
  /\ UNCHANGED <<page, nlk, wArr, merged, tstat, tlw, wlw, nx, hcnt, hr, before, nev, sigErr, sigOwn>>

\* L's add to its tran_stats row: lands in the current block, or in the retired block when the table grew
\* after L loaded the row pointer (lost).
Store(t) ==
  /\ pc[t] = "store"
  \* dead-ok: fold_read and fold_wait add to no perfmon row, so no thread reaches "store" in their cfgs
  /\ tstat' = IF pend = "cur" THEN tstat + 1 ELSE tstat
  /\ pend' = "none"
  /\ pc' = [pc EXCEPT ![t] = "read"]
  /\ UNCHANGED <<buf, page, nlk, tcnt, gstat, wstat, tlw, wlw, wArr, merged, nx, hcnt, hr, before, ev, missed, own, pr, phys,
                 nev, sigErr, sigOwn, twoMech, waited, wmiss>>
  \* dead-ok: Store is reached only in the perfmon designs (see above)
  /\ UNCHANGED fvars

\* The holder's read is done: pgbuf_unlock_page wakes the waiters; the page is in the buffer.
ReadDone(t) ==
  /\ pc[t] = "read"
  /\ buf' = [buf EXCEPT ![page[t]] = "in"]
  /\ pc' = [pc EXCEPT ![t] = "end"]
  /\ UNCHANGED <<page, nlk, tcnt, gstat, tstat, wstat, tlw, wlw, wArr, merged, pend, nx, hcnt, hr, before, ev, missed, own,
                 pr, phys, nev, sigErr, sigOwn, twoMech, waited, wmiss>>
  /\ UNCHANGED fvars

\* pgbuf_lock_page returns PGBUF_LOCK_WAITER after the holder's read (or an interrupt); the caller counts the
\* wait (develop: pgbuf_io_read_cnt++ when fetch_mode != NEW_PAGE on a permanent volume) and retries with
\* *try_again = true.
Wake(t) ==
  /\ pc[t] = "wait"
  /\ buf[page[t]] # "loading"
  /\ LET cnt == (Design = "develop" /\ Mutant # "no_wait_count") \/ Design \in {"fold_wait", "fold_end", "pull", "pull_snap"} IN
     /\ tcnt' = IF cnt THEN [tcnt EXCEPT ![t] = @ + 1] ELSE tcnt
     /\ ev' = IF cnt THEN [ev EXCEPT ![t] = @ + 1] ELSE ev
  \* perfmon_wait: the wait is counted like a read, L's row add taken as one step (its cfgs grow no table)
  /\ gstat' = IF (Design = "develop" /\ Mutant = "wait_counts_stat") \/ Design = "perfmon_wait" THEN gstat + 1 ELSE gstat
  /\ tstat' = IF Design = "perfmon_wait" /\ t = "L" THEN tstat + 1 ELSE tstat
  /\ wstat' = IF Design = "perfmon_wait" /\ t = "W" /\ wArr THEN wstat + 1 ELSE wstat
  \* perfmon_lockwait: PSTAT_LK_NUM_WAITED_ON_PAGES counted in the thread's own values (one step, as above)
  /\ tlw' = IF Design = "perfmon_lockwait" /\ t = "L" THEN tlw + 1 ELSE tlw
  /\ wlw' = IF Design = "perfmon_lockwait" /\ t = "W" /\ wArr THEN wlw + 1 ELSE wlw
  /\ pc' = [pc EXCEPT ![t] = "fix"]
  /\ UNCHANGED <<buf, page, nlk, wArr, merged, pend, nx, hcnt, hr, before, missed, own, pr, phys, nev, sigErr, sigOwn,
                 twoMech, waited, wmiss>>
  /\ UNCHANGED fvars

\* The heap call returned: the counter is compared with io_before and nl_miss_notify is called on a change.
End(t) ==
  /\ pc[t] = "end"
  /\ sigErr' = (sigErr \/ ((Sig(t) # before[t]) # missed[t]))
  /\ sigOwn' = (sigOwn \/ ((Sig(t) # before[t]) # own[t]))
  /\ pc' = [pc EXCEPT ![t] = IF nlk[t] = K THEN "done" ELSE "idle"]
  /\ UNCHANGED <<buf, page, nlk, tcnt, gstat, tstat, wstat, tlw, wlw, wArr, merged, pend, nx, hcnt, hr, before, ev, missed,
                 own, pr, phys, nev, twoMech, waited, wmiss>>
  /\ UNCHANGED fvars

\* The leader adds the finished worker's array to the transaction (perfmon_add_values_to_local) after it
\* joined the worker, between its own heap lookups.
Merge ==
  /\ PerfmonCounts /\ wArr /\ ~merged
  /\ pc["W"] = "done" /\ pc["L"] \in {"idle", "done"}
  \* dead-ok: under fold_read and fold_wait perfmon arrays hold no count to merge (PerfmonCounts is FALSE)
  /\ tstat' = tstat + wstat
  /\ tlw' = tlw + wlw
  /\ merged' = TRUE
  /\ UNCHANGED <<buf, pc, page, nlk, tcnt, gstat, wstat, wlw, wArr, pend, nx, hcnt, hr, before, ev, missed, own, pr, phys, nev,
                 sigErr, sigOwn, twoMech, waited, wmiss>>
  \* dead-ok: Merge is reached only where a worker array holds counts (see above)
  /\ UNCHANGED fvars

\* perfmon_expand_tran_stats: a new transaction index past the table (logtb_allocate_tran_index) copies every
\* row into a new block and publishes it; a row add whose pointer was loaded before lands in the old block.
Expand ==
  /\ nx < NX
  \* dead-ok: enabled only where a claim reads L's tran_stats row (NX = 1 in the perfmon_always cfgs); NX = 0 elsewhere (P96)
  /\ nx' = nx + 1
  /\ pend' = IF Rows = "move" /\ pend = "cur" THEN "stale" ELSE pend
  /\ UNCHANGED <<buf, pc, page, nlk, tcnt, gstat, tstat, wstat, tlw, wlw, wArr, merged, hcnt, hr, before, ev, missed,
                 own, pr, phys, nev, sigErr, sigOwn, twoMech, waited, wmiss>>
  \* dead-ok: Expand is enabled only in the perfmon_always cfgs (see above)
  /\ UNCHANGED fvars

\* H, a thread that borrows the transaction index (qexec_gby_px_worker, px_task_manager, the sort and hash join
\* helpers), reads a page of its own from disk (a temporary or a data page) while L and W work: its thread entry
\* counter (fold designs), the global value, and with Borrow = "row" L's tran_stats row (develop: when that row
\* is written, wArr; perfmon designs: always).
ForeignRead ==
  /\ Borrow # "none" /\ hr = 0
  \* dead-ok: Borrow = "none" in develop's cfgs (IndInv keeps two threads) and in cfgs that isolate another hazard
  /\ hr' = 1
  /\ phys' = phys + 1
  /\ wphys' = IF watch THEN wphys + 1 ELSE wphys
  /\ hcnt' = IF ThreadCounts /\ (Design # "pull" \/ watch \/ Mutant = "pull_all") THEN hcnt + 1 ELSE hcnt
  /\ gstat' = IF PerfmonCounts /\ watch THEN gstat + 1 ELSE gstat
  /\ rdg' = (rdg \/ (PerfmonCounts /\ watch))
  /\ UNCHANGED <<watch, nw, tphys, fdone, hfold, gacc, snap>>
  /\ tstat' = IF Borrow = "row" /\ PerfmonCounts /\ LLocal THEN tstat + 1 ELSE tstat
  /\ twoMech' = (twoMech \/ (ThreadCounts /\ PerfmonCounts))
  /\ UNCHANGED <<buf, pc, page, nlk, tcnt, wstat, tlw, wlw, wArr, merged, pend, nx, before, ev, missed, own, pr, nev,
                 sigErr, sigOwn, waited, wmiss>>

\* fold_end: a thread's query end (L: the end of its execution request; W: its task's end) adds the disk reads
\* of its thread entry field to Num_data_page_ioreads, when someone watches at that moment.
FoldEnd(t) ==
  /\ Design = "fold_end" /\ pc[t] = "done" /\ ~fdone[t]
  \* dead-ok: only the fold_end cfgs fold at a query end
  /\ fdone' = [fdone EXCEPT ![t] = TRUE]
  /\ gstat' = IF watch THEN gstat + tphys[t] ELSE gstat
  /\ UNCHANGED <<buf, pc, page, nlk, tcnt, tstat, wstat, tlw, wlw, wArr, merged, pend, nx, hcnt, hr, before, ev,
                 missed, own, pr, phys, nev, sigErr, sigOwn, twoMech, waited, wmiss,
                 watch, nw, wphys, tphys, hfold, rdg, gacc, snap>>

\* fold_end with Fold = "own": H adds its reads at the end of its own loop or request.
FoldH ==
  /\ Design = "fold_end" /\ Fold = "own" /\ hr = 1 /\ ~hfold
  \* dead-ok: only the fold_end cfgs with Fold = "own" and a borrowed or daemon read reach it
  /\ hfold' = TRUE
  /\ gstat' = IF watch THEN gstat + hcnt ELSE gstat
  /\ UNCHANGED <<buf, pc, page, nlk, tcnt, tstat, wstat, tlw, wlw, wArr, merged, pend, nx, hcnt, hr, before, ev,
                 missed, own, pr, phys, nev, sigErr, sigOwn, twoMech, waited, wmiss,
                 watch, nw, wphys, tphys, fdone, rdg, gacc, snap>>

\* statdump (or collect_exec_stats, or the slow query log of one execution) stops or starts the last watch:
\* perfmon_stop_watch / perfmon_start_watch move n_watchers.
Watch ==
  /\ nw < NW
  \* dead-ok: NW = 0 except in the cfgs that check a watch window
  /\ nw' = nw + 1
  /\ watch' = ~watch
  /\ gacc' = IF Design = "pull_snap" /\ watch THEN gacc + SumT - snap ELSE gacc
  /\ snap' = IF Design = "pull_snap" /\ ~watch THEN SumT ELSE snap
  /\ UNCHANGED <<buf, pc, page, nlk, tcnt, gstat, tstat, wstat, tlw, wlw, wArr, merged, pend, nx, hcnt, hr, before,
                 ev, missed, own, pr, phys, nev, sigErr, sigOwn, twoMech, waited, wmiss,
                 wphys, tphys, fdone, hfold, rdg>>

\* Page replacement: an unfixed page leaves the buffer (pgbuf victim selection).
Evict(p) ==
  /\ buf[p] = "in" /\ nev < NE
  /\ buf' = [buf EXCEPT ![p] = "out"]
  /\ nev' = nev + 1
  /\ UNCHANGED <<pc, page, nlk, tcnt, gstat, tstat, wstat, tlw, wlw, wArr, merged, pend, nx, hcnt, hr, before, ev, missed, own, pr,
                 phys, sigErr, sigOwn, twoMech, waited, wmiss>>
  /\ UNCHANGED fvars

Done ==
  /\ \A t \in Thr : pc[t] = "done" /\ (Design = "fold_end" => fdone[t])
  /\ (Design = "fold_end" /\ Fold = "own" /\ hr = 1) => hfold
  /\ UNCHANGED vars

Next ==
  \/ \E t \in Thr : Start(t) \/ Fix(t) \/ Store(t) \/ ReadDone(t) \/ Wake(t) \/ End(t)
  \/ Merge
  \/ Expand
  \/ ForeignRead
  \/ \E t \in Thr : FoldEnd(t)
  \/ FoldH
  \/ Watch
  \/ \E p \in Pages : Evict(p)
  \/ Done

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ buf \in [Pages -> {"out", "loading", "in"}]
  /\ pc \in [Thr -> {"idle", "fix", "read", "store", "wait", "end", "done"}]
  /\ page \in [Thr -> 0..NP]
  /\ nlk \in [Thr -> Nat] /\ \A t \in Thr : nlk[t] <= K
  /\ tcnt \in [Thr -> Nat] /\ before \in [Thr -> Nat] /\ ev \in [Thr -> Nat] /\ pr \in [Thr -> Nat]
  /\ missed \in [Thr -> BOOLEAN] /\ own \in [Thr -> BOOLEAN]
  /\ gstat \in Nat /\ tstat \in Nat /\ wstat \in Nat /\ tlw \in Nat /\ wlw \in Nat /\ phys \in Nat /\ nev \in Nat /\ nev <= NE
  /\ wArr \in BOOLEAN /\ merged \in BOOLEAN
  /\ pend \in {"none", "cur", "stale"} /\ nx \in Nat /\ nx <= NX /\ hcnt \in Nat /\ hr \in 0..1
  /\ watch \in BOOLEAN /\ nw \in 0..NW /\ wphys \in Nat /\ tphys \in [Thr -> Nat] /\ fdone \in [Thr -> BOOLEAN]
  /\ hfold \in BOOLEAN /\ rdg \in BOOLEAN /\ gacc \in Nat /\ snap \in Nat
  /\ sigErr \in BOOLEAN /\ sigOwn \in BOOLEAN /\ twoMech \in BOOLEAN /\ waited \in BOOLEAN /\ wmiss \in BOOLEAN

\* C1: Num_data_page_ioreads rises by the number of physical reads made while someone watches, as they happen.
StatCountsReads == GView = wphys

\* C1r (C1 at rest): once every reader's reads have been added (each query ended and folded, H folded),
\* Num_data_page_ioreads equals the physical reads made while watched.
AtRest ==
  /\ \A t \in Thr : pc[t] = "done" /\ (Design = "fold_end" => fdone[t])
  /\ (Design = "fold_end" /\ Fold = "own" /\ hr = 1) => hfold
StatCountsReadsAtRest == AtRest => GView = wphys

\* C4 (cost): a read adds to no global value (one shared atomic per query at most, none per read).
NoGlobalOnRead == ~rdg

\* C2: a heap lookup signals a miss exactly when its fix did not find the page in the buffer.
SignalIffMiss == ~sigErr

\* C2b (C2 narrowed to the lookup's own reads): a heap lookup signals exactly when it read its page from
\* disk itself.
SignalIffOwnRead == ~sigOwn

\* C3 (CBRD-29037 AC1): a physical read raises one counting mechanism, not the thread entry counter and
\* perfmon both.
OneMechanism == ~twoMech

\* Witnesses.
NotWaited == ~waited
NotWorkerMiss == ~wmiss
NotDiverged == tcnt["L"] + tcnt["W"] = gstat

\* Inductive invariant of the develop design.
LookupCount ==
  \A t \in Thr : pc[t] \in Look =>
     /\ tcnt[t] = before[t] + ev[t]
     /\ (missed[t] <=> (ev[t] > 0 \/ pc[t] = "wait"))
Holder ==
  \A p \in Pages : buf[p] = "loading" <=> (\E t \in Thr : pc[t] \in {"read", "store"} /\ page[t] = p)
OneHolder ==
  \A t1, t2 \in Thr : (pc[t1] \in {"read", "store"} /\ pc[t2] \in {"read", "store"} /\ page[t1] = page[t2])
                      => t1 = t2
PageSet == \A t \in Thr : pc[t] \in Look => page[t] \in Pages
LookupIdx ==
  \A t \in Thr :
     /\ (pc[t] = "idle" => nlk[t] < K)
     /\ (pc[t] = "done" => nlk[t] = K)
     /\ (pc[t] \in Look => nlk[t] >= 1)
PhysSplit == phys = pr["L"] + pr["W"] + hr /\ hr = 0 /\ hcnt = 0
WatchAll ==
  /\ watch /\ nw = 0 /\ wphys = phys /\ tphys = [t \in Thr |-> 0] /\ fdone = [t \in Thr |-> FALSE]
  /\ ~hfold /\ (rdg <=> phys > 0) /\ gacc = 0 /\ snap = 0
WStat == wstat = IF wArr THEN pr["W"] ELSE 0
LockWaits == tlw = 0 /\ wlw = 0
TStat == tstat + (IF pend = "cur" THEN 1 ELSE 0) = IF wArr THEN pr["L"] + (IF merged THEN wstat ELSE 0) ELSE 0
Pend ==
  /\ nx = 0 /\ pend # "stale"
  /\ (pend = "cur" <=> pc["L"] = "store")
  /\ pc["W"] # "store"
MergedDone == merged => (wArr /\ pc["W"] = "done")
TwoMechReads == twoMech <=> phys > 0

IndInv ==
  /\ TypeOK
  /\ Design = "develop" /\ Mutant = "none" /\ Borrow = "none"
  /\ LookupCount
  /\ Holder
  /\ OneHolder
  /\ PageSet
  /\ LookupIdx
  /\ PhysSplit
  /\ WatchAll
  /\ WStat
  /\ TStat
  /\ LockWaits
  /\ Pend
  /\ MergedDone
  /\ TwoMechReads
  /\ StatCountsReads
  /\ SignalIffMiss

\* Apalache: the develop design over every K and NE, two pages.
CInit ==
  /\ Design = "develop" /\ Mutant = "none" /\ ArrMode = "any" /\ Rows = "move" /\ Borrow = "none" /\ Fold = "none" /\ NP = 2 /\ NX = 0 /\ NW = 0
  /\ K \in Nat /\ K >= 1 /\ NE \in Nat
=============================================================================
