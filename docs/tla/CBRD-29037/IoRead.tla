------------------------------- MODULE IoRead -------------------------------
(* Data page disk reads counted by the page buffer (page_buffer.c pgbuf_claim_bcb_for_fix) and the two
   readers of the count: statdump's Num_data_page_ioreads (perfmon PSTAT_PB_NUM_IOREADS) and the batched
   nested-loop join's miss signal (scan_manager.c scan_next_index_lookup_heap compares a counter before
   and after the heap lookup).  Two threads of one transaction look up heap pages: the leader "L" (its
   perfmon destination is the transaction's array) and a parallel worker "W" (its own array when the
   statement is traced or watched, else none: perfmon_parallel_stats_needed).  A statdump of another
   transaction watches the whole time, so perfmon is tracking (perfmon_is_perf_tracking).
   Design is the counting design under decision; Mutant breaks one part of the develop design. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Design, Mutant, ArrMode, K, NP, NE
\* apalache-type: Design Str
\* apalache-type: Mutant Str
\* apalache-type: ArrMode Str
\* apalache-type: K Int
\* apalache-type: NP Int
\* apalache-type: NE Int

Thr == {"L", "W"}
Pages == 1..NP
Look == {"fix", "read", "wait", "end"}      \* inside one heap lookup's before/after window

VARIABLES buf, pc, page, nlk, tcnt, gstat, tstat, wstat, wArr, merged, before, ev, missed, pr, phys,
          nev, sigErr, twoMech, waited, wmiss
\* apalache-type: buf Int -> Str
\* apalache-type: pc Str -> Str
\* apalache-type: page Str -> Int
\* apalache-type: nlk Str -> Int
\* apalache-type: tcnt Str -> Int
\* apalache-type: gstat Int
\* apalache-type: tstat Int
\* apalache-type: wstat Int
\* apalache-type: wArr Bool
\* apalache-type: merged Bool
\* apalache-type: before Str -> Int
\* apalache-type: ev Str -> Int
\* apalache-type: missed Str -> Bool
\* apalache-type: pr Str -> Int
\* apalache-type: phys Int
\* apalache-type: nev Int
\* apalache-type: sigErr Bool
\* apalache-type: twoMech Bool
\* apalache-type: waited Bool
\* apalache-type: wmiss Bool

vars == <<buf, pc, page, nlk, tcnt, gstat, tstat, wstat, wArr, merged, before, ev, missed, pr, phys,
          nev, sigErr, twoMech, waited, wmiss>>

\* buf[p]: "out" (not in the buffer), "loading" (a holder reads it: pgbuf_lock_page holder), "in".
\* tcnt[t]: the thread entry counter (develop: pgbuf_io_read_cnt; fold_*: the one counter).
\* gstat, tstat, wstat: perfmon PSTAT_PB_NUM_IOREADS in global_stats, tran_stats[tran] and W's m_px_stats.
\* wArr: W got its own array (trace or watch of the transaction at the statement start); the leader's
\*   tran_stats is written in develop under the same condition (is_watching[tran] or on_trace).
\* before[t]: the counter the lookup compares, read before the heap call.  ev[t]: reads and finished
\*   waits of t in the current lookup.  missed[t]: this lookup did not find its page in the buffer.
\* pr[t], phys: physical reads by t and in all (ghosts).  sigErr: a lookup's signal differed from
\*   missed (ghost).  twoMech: one physical read raised both the thread entry counter and perfmon.

\* The value scan_next_index_lookup_heap compares around the heap call.
Sig(t) ==
  IF Design = "perfmon_always"
  THEN IF t = "L" THEN tstat ELSE IF wArr THEN wstat ELSE 0
  ELSE tcnt[t]

\* statdump's Num_data_page_ioreads (the global value).
GView == IF Design \in {"fold_read", "fold_wait"} THEN tcnt["L"] + tcnt["W"] ELSE gstat

PerfmonCounts == Design \in {"develop", "perfmon_always"}
ThreadCounts == Design \in {"develop", "fold_read", "fold_wait"}

Init ==
  /\ buf = [p \in Pages |-> "out"]
  /\ pc = [t \in Thr |-> "idle"]
  /\ page = [t \in Thr |-> 0]
  /\ nlk = [t \in Thr |-> 0]
  /\ tcnt = [t \in Thr |-> 0]
  /\ gstat = 0 /\ tstat = 0 /\ wstat = 0
  /\ wArr \in IF ArrMode = "always" THEN {TRUE} ELSE BOOLEAN
  /\ merged = FALSE
  /\ before = [t \in Thr |-> 0]
  /\ ev = [t \in Thr |-> 0]
  /\ missed = [t \in Thr |-> FALSE]
  /\ pr = [t \in Thr |-> 0]
  /\ phys = 0
  /\ nev = 0
  /\ sigErr = FALSE /\ twoMech = FALSE /\ waited = FALSE /\ wmiss = FALSE

\* scan_next_index_lookup_heap: io_before is read, then heap_get_visible_version fixes the page.
Start(t) ==
  /\ pc[t] = "idle" /\ nlk[t] < K
  /\ \E p \in Pages : page' = [page EXCEPT ![t] = p]
  /\ before' = [before EXCEPT ![t] = Sig(t)]
  /\ ev' = [ev EXCEPT ![t] = 0]
  /\ missed' = [missed EXCEPT ![t] = FALSE]
  /\ nlk' = [nlk EXCEPT ![t] = @ + 1]
  /\ pc' = [pc EXCEPT ![t] = "fix"]
  /\ UNCHANGED <<buf, tcnt, gstat, tstat, wstat, wArr, merged, pr, phys, nev, sigErr, twoMech, waited, wmiss>>

\* pgbuf_fix: the hash chain has the page (hit), or pgbuf_claim_bcb_for_fix: pgbuf_lock_page makes t the
\* holder and t reads the page (dwb_read_page / fileio_read), or another thread holds it and t sleeps.
Fix(t) ==
  /\ pc[t] = "fix"
  /\ LET p == page[t] IN
     \/ /\ buf[p] = "in"
        /\ pc' = [pc EXCEPT ![t] = "end"]
        /\ UNCHANGED <<buf, tcnt, gstat, tstat, wstat, ev, missed, pr, phys, twoMech, waited, wmiss>>
     \/ /\ buf[p] = "out"
        /\ buf' = [buf EXCEPT ![p] = "loading"]
        /\ pc' = [pc EXCEPT ![t] = "read"]
        /\ ev' = [ev EXCEPT ![t] = @ + 1]
        /\ missed' = [missed EXCEPT ![t] = TRUE]
        /\ pr' = [pr EXCEPT ![t] = @ + 1]
        /\ phys' = phys + 1
        /\ tcnt' = IF ThreadCounts THEN [tcnt EXCEPT ![t] = @ + 1] ELSE tcnt
        /\ gstat' = IF PerfmonCounts THEN gstat + 1 ELSE gstat
        /\ tstat' = IF PerfmonCounts /\ t = "L" /\ (wArr \/ Design = "perfmon_always") THEN tstat + 1 ELSE tstat
        /\ wstat' = IF PerfmonCounts /\ t = "W" /\ wArr THEN wstat + 1 ELSE wstat
        /\ twoMech' = (twoMech \/ (ThreadCounts /\ PerfmonCounts))
        /\ wmiss' = (wmiss \/ t = "W")
        /\ UNCHANGED waited
     \/ /\ buf[p] = "loading"
        /\ pc' = [pc EXCEPT ![t] = "wait"]
        /\ missed' = [missed EXCEPT ![t] = TRUE]
        /\ waited' = TRUE
        /\ wmiss' = (wmiss \/ t = "W")
        /\ UNCHANGED <<buf, tcnt, gstat, tstat, wstat, ev, pr, phys, twoMech>>
  /\ UNCHANGED <<page, nlk, wArr, merged, before, nev, sigErr>>

\* The holder's read is done: pgbuf_unlock_page wakes the waiters; the page is in the buffer.
ReadDone(t) ==
  /\ pc[t] = "read"
  /\ buf' = [buf EXCEPT ![page[t]] = "in"]
  /\ pc' = [pc EXCEPT ![t] = "end"]
  /\ UNCHANGED <<page, nlk, tcnt, gstat, tstat, wstat, wArr, merged, before, ev, missed, pr, phys, nev,
                 sigErr, twoMech, waited, wmiss>>

\* pgbuf_lock_page returns PGBUF_LOCK_WAITER after the holder's read (or an interrupt); the caller counts the
\* wait (develop: pgbuf_io_read_cnt++ when fetch_mode != NEW_PAGE on a permanent volume) and retries with
\* *try_again = true.
Wake(t) ==
  /\ pc[t] = "wait"
  /\ buf[page[t]] # "loading"
  /\ LET cnt == (Design = "develop" /\ Mutant # "no_wait_count") \/ Design = "fold_wait" IN
     /\ tcnt' = IF cnt THEN [tcnt EXCEPT ![t] = @ + 1] ELSE tcnt
     /\ ev' = IF cnt THEN [ev EXCEPT ![t] = @ + 1] ELSE ev
  /\ gstat' = IF Design = "develop" /\ Mutant = "wait_counts_stat" THEN gstat + 1 ELSE gstat
  /\ pc' = [pc EXCEPT ![t] = "fix"]
  /\ UNCHANGED <<buf, page, nlk, tstat, wstat, wArr, merged, before, missed, pr, phys, nev, sigErr,
                 twoMech, waited, wmiss>>

\* The heap call returned: the counter is compared with io_before and nl_miss_notify is called on a change.
End(t) ==
  /\ pc[t] = "end"
  /\ sigErr' = (sigErr \/ ((Sig(t) # before[t]) # missed[t]))
  /\ pc' = [pc EXCEPT ![t] = IF nlk[t] = K THEN "done" ELSE "idle"]
  /\ UNCHANGED <<buf, page, nlk, tcnt, gstat, tstat, wstat, wArr, merged, before, ev, missed, pr, phys,
                 nev, twoMech, waited, wmiss>>

\* The leader adds the finished worker's array to the transaction (perfmon_add_values_to_local) after it
\* joined the worker, between its own heap lookups.
Merge ==
  /\ PerfmonCounts /\ wArr /\ ~merged
  /\ pc["W"] = "done" /\ pc["L"] \in {"idle", "done"}
  \* dead-ok: under fold_read and fold_wait perfmon arrays hold no count to merge (PerfmonCounts is FALSE)
  /\ tstat' = tstat + wstat
  /\ merged' = TRUE
  /\ UNCHANGED <<buf, pc, page, nlk, tcnt, gstat, wstat, wArr, before, ev, missed, pr, phys, nev, sigErr,
                 twoMech, waited, wmiss>>

\* Page replacement: an unfixed page leaves the buffer (pgbuf victim selection).
Evict(p) ==
  /\ buf[p] = "in" /\ nev < NE
  /\ buf' = [buf EXCEPT ![p] = "out"]
  /\ nev' = nev + 1
  /\ UNCHANGED <<pc, page, nlk, tcnt, gstat, tstat, wstat, wArr, merged, before, ev, missed, pr, phys,
                 sigErr, twoMech, waited, wmiss>>

Done ==
  /\ \A t \in Thr : pc[t] = "done"
  /\ UNCHANGED vars

Next ==
  \/ \E t \in Thr : Start(t) \/ Fix(t) \/ ReadDone(t) \/ Wake(t) \/ End(t)
  \/ Merge
  \/ \E p \in Pages : Evict(p)
  \/ Done

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ buf \in [Pages -> {"out", "loading", "in"}]
  /\ pc \in [Thr -> {"idle", "fix", "read", "wait", "end", "done"}]
  /\ page \in [Thr -> 0..NP]
  /\ nlk \in [Thr -> Nat] /\ \A t \in Thr : nlk[t] <= K
  /\ tcnt \in [Thr -> Nat] /\ before \in [Thr -> Nat] /\ ev \in [Thr -> Nat] /\ pr \in [Thr -> Nat]
  /\ missed \in [Thr -> BOOLEAN]
  /\ gstat \in Nat /\ tstat \in Nat /\ wstat \in Nat /\ phys \in Nat /\ nev \in Nat /\ nev <= NE
  /\ wArr \in BOOLEAN /\ merged \in BOOLEAN
  /\ sigErr \in BOOLEAN /\ twoMech \in BOOLEAN /\ waited \in BOOLEAN /\ wmiss \in BOOLEAN

\* C1: while statdump watches, Num_data_page_ioreads rises by the number of physical reads.
StatCountsReads == GView = phys

\* C2: a heap lookup signals a miss exactly when its fix did not find the page in the buffer.
SignalIffMiss == ~sigErr

\* Open claim (CBRD-29037 AC1): a physical read raises one counting mechanism, not the thread entry
\* counter and perfmon both.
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
  \A p \in Pages : buf[p] = "loading" <=> (\E t \in Thr : pc[t] = "read" /\ page[t] = p)
OneHolder ==
  \A t1, t2 \in Thr : (pc[t1] = "read" /\ pc[t2] = "read" /\ page[t1] = page[t2]) => t1 = t2
PageSet == \A t \in Thr : pc[t] \in Look => page[t] \in Pages
LookupIdx ==
  \A t \in Thr :
     /\ (pc[t] = "idle" => nlk[t] < K)
     /\ (pc[t] = "done" => nlk[t] = K)
     /\ (pc[t] \in Look => nlk[t] >= 1)
PhysSplit == phys = pr["L"] + pr["W"]
WStat == wstat = IF wArr THEN pr["W"] ELSE 0
TStat == tstat = IF wArr THEN pr["L"] + (IF merged THEN wstat ELSE 0) ELSE 0
MergedDone == merged => (wArr /\ pc["W"] = "done")
TwoMechReads == twoMech <=> phys > 0

IndInv ==
  /\ TypeOK
  /\ Design = "develop" /\ Mutant = "none"
  /\ LookupCount
  /\ Holder
  /\ OneHolder
  /\ PageSet
  /\ LookupIdx
  /\ PhysSplit
  /\ WStat
  /\ TStat
  /\ MergedDone
  /\ TwoMechReads
  /\ StatCountsReads
  /\ SignalIffMiss

\* Apalache: the develop design over every K and NE, two pages.
CInit ==
  /\ Design = "develop" /\ Mutant = "none" /\ ArrMode = "any" /\ NP = 2
  /\ K \in Nat /\ K >= 1 /\ NE \in Nat
=============================================================================
