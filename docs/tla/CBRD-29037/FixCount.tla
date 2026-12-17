------------------------------- MODULE FixCount -------------------------------
(* Page fix counts kept twice: the page buffer's own per-thread fix-request count (THREAD_ENTRY::pgbuf_fix_req_cnt,
   page_buffer.c pgbuf_fix_release), read and zeroed by the page flush daemon (pgbuf_monitor_sum_fix_req (true),
   from pgbuf_flush_victim_candidates) as the denominator of its LRU miss rate, and perfmon's Num_data_page_fetches
   (PSTAT_PB_NUM_FETCHES, counted on a successful fix while someone watches) that statdump reads.  Two threads fix
   pages while the daemon reads one period; statdump watches throughout (the watch window is IoRead's).  Design is
   the counting design under decision: keep both counts, or keep one. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Design, K
\* apalache-type: Design Str
\* apalache-type: K Int

Thr == {"A", "B"}

VARIABLES pc, nf, ic, ld, sh, dpc, dq, dcur, dval, wsucc, lost
\* apalache-type: pc Str -> Str
\* apalache-type: nf Str -> Int
\* apalache-type: ic Str -> Int
\* apalache-type: ld Str -> Int
\* apalache-type: sh Str -> Int
\* apalache-type: dpc Str
\* apalache-type: dq Set(Str)
\* apalache-type: dcur Str
\* apalache-type: dval Int
\* apalache-type: wsucc Int
\* apalache-type: lost Bool

vars == <<pc, nf, ic, ld, sh, dpc, dq, dcur, dval, wsucc, lost>>

\* ic[t]: the page buffer's per-thread count.  ld[t]: the value t loaded for its plain ++ (a load and a store: the
\*   daemon's zeroing store can land between them).  sh[t]: the thread's Num_data_page_fetches (develop's global add
\*   or the Q2 shard), raised on a successful fix.  dpc, dq, dcur, dval: the daemon's walk over the entries, the entry
\*   it is on and the value it read there.  wsucc: successful fixes (ghost; statdump watches throughout).  lost: a
\*   count changed between a load and the store meant to follow it (ghost).

\* "two": develop, with or without Q2 (the page buffer counts fix requests and the daemon zeroes them; perfmon
\*   counts successful fixes on its own).
\* "one_reset": statdump's Num_data_page_fetches taken from the page buffer count as it is.
\* "one_mono": one per-thread count of successful fixes, never zeroed; the daemon keeps its last sum and takes the
\*   difference; statdump reads the sum.
CountsRequest == Design \in {"two", "one_reset"}
Resets == Design \in {"two", "one_reset"}

\* statdump's Num_data_page_fetches.
GView == IF Design = "two" THEN sh["A"] + sh["B"] ELSE ic["A"] + ic["B"]

Init ==
  /\ pc = [t \in Thr |-> "idle"]
  /\ nf = [t \in Thr |-> 0]
  /\ ic = [t \in Thr |-> 0]
  /\ ld = [t \in Thr |-> 0]
  /\ sh = [t \in Thr |-> 0]
  /\ dpc = "idle" /\ dq = {} /\ dcur = "A" /\ dval = 0
  /\ wsucc = 0 /\ lost = FALSE

\* pgbuf_fix_release entry, before try_again: the request count's load (thread_p->pgbuf_fix_req_cnt++).
Req(t) ==
  /\ pc[t] = "idle" /\ nf[t] < K
  /\ nf' = [nf EXCEPT ![t] = @ + 1]
  \* dead-ok: the ELSE arms are one_mono's (no request count); the "two" cfgs never take them
  /\ ld' = IF CountsRequest THEN [ld EXCEPT ![t] = ic[t]] ELSE ld
  /\ pc' = [pc EXCEPT ![t] = IF CountsRequest THEN "reqst" ELSE "fix"]
  /\ UNCHANGED <<ic, sh, dpc, dq, dcur, dval, wsucc, lost>>

\* ... and its store.
ReqStore(t) ==
  /\ pc[t] = "reqst"
  \* dead-ok: one_mono counts no request (Req never puts its threads in "reqst")
  /\ lost' = (lost \/ ic[t] # ld[t])
  /\ ic' = [ic EXCEPT ![t] = ld[t] + 1]
  /\ pc' = [pc EXCEPT ![t] = "fix"]
  /\ UNCHANGED <<nf, ld, sh, dpc, dq, dcur, dval, wsucc>>

\* The fix fails (a conditional latch refused, OLD_PAGE_IF_IN_BUFFER not in the buffer, an error) ...
Fail(t) ==
  /\ pc[t] = "fix"
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ UNCHANGED <<nf, ic, ld, sh, dpc, dq, dcur, dval, wsucc, lost>>

\* ... or succeeds: Num_data_page_fetches (page_buffer.c:2652) and, in one_mono, the count's load.
Succeed(t) ==
  /\ pc[t] = "fix"
  /\ wsucc' = wsucc + 1
  \* dead-ok: each design takes one arm of these IFs (one_mono the success count, the others perfmon's)
  /\ sh' = IF Design = "two" THEN [sh EXCEPT ![t] = @ + 1] ELSE sh
  /\ ld' = IF Design = "one_mono" THEN [ld EXCEPT ![t] = ic[t]] ELSE ld
  /\ pc' = [pc EXCEPT ![t] = IF Design = "one_mono" THEN "okst" ELSE "idle"]
  /\ UNCHANGED <<nf, ic, dpc, dq, dcur, dval, lost>>

\* one_mono: the success count's store.
OkStore(t) ==
  /\ pc[t] = "okst"
  \* dead-ok: only one_mono counts at the success (Succeed puts no other design in "okst")
  /\ lost' = (lost \/ ic[t] # ld[t])
  /\ ic' = [ic EXCEPT ![t] = ld[t] + 1]
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ UNCHANGED <<nf, ld, sh, dpc, dq, dcur, dval, wsucc>>

\* The page flush daemon's period (pgbuf_monitor_sum_fix_req): it walks every entry, reads its count and, in the
\* reset designs, zeroes it (all_entries[i].pgbuf_fix_req_cnt = 0, a plain store into another thread's field).
DStart ==
  /\ dpc = "idle"
  /\ dpc' = "rd" /\ dq' = Thr
  /\ UNCHANGED <<pc, nf, ic, ld, sh, dcur, dval, wsucc, lost>>

DRead ==
  /\ dpc = "rd" /\ dq # {}
  /\ \E t \in dq :
     /\ dcur' = t
     /\ dval' = ic[t]
     \* dead-ok: Resets is fixed per cfg, so each cfg takes one arm
     /\ dpc' = IF Resets THEN "zero" ELSE "rd"
     /\ dq' = IF Resets THEN dq ELSE dq \ {t}
  /\ UNCHANGED <<pc, nf, ic, ld, sh, wsucc, lost>>

DZero ==
  /\ dpc = "zero"
  \* dead-ok: only the reset designs zero an entry (DRead puts one_mono's daemon back in "rd")
  /\ lost' = (lost \/ ic[dcur] # dval)
  /\ ic' = [ic EXCEPT ![dcur] = 0]
  /\ dq' = dq \ {dcur}
  /\ dpc' = "rd"
  /\ UNCHANGED <<pc, nf, ld, sh, dcur, dval, wsucc>>

Done ==
  /\ \A t \in Thr : pc[t] = "idle" /\ nf[t] = K
  /\ UNCHANGED vars

Next ==
  \/ \E t \in Thr : Req(t) \/ ReqStore(t) \/ Fail(t) \/ Succeed(t) \/ OkStore(t)
  \/ DStart \/ DRead \/ DZero \/ Done

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ pc \in [Thr -> {"idle", "reqst", "fix", "okst"}]
  /\ nf \in [Thr -> Nat] /\ (\A t \in Thr : nf[t] <= K) /\ ic \in [Thr -> Nat] /\ ld \in [Thr -> Nat] /\ sh \in [Thr -> Nat]
  /\ dpc \in {"idle", "rd", "zero"} /\ dq \in SUBSET Thr /\ dcur \in Thr /\ dval \in Nat
  /\ wsucc \in Nat /\ lost \in BOOLEAN

\* C1f: Num_data_page_fetches equals the successful fixes (made while watched; statdump watches throughout).
StatCountsFetches == (\A t \in Thr : pc[t] # "okst") => GView = wsucc

\* P1: no page buffer count is dropped or undone by the daemon's zeroing (the flush policy's input).
NoLostCount == ~lost

\* Witness: the daemon zeroes an entry between an owner's load and store, or between its own read and zeroing.
NotLost == ~lost

\* Inductive invariant of the kept design ("two": develop with Q2).
IndInv ==
  /\ TypeOK
  /\ Design = "two"
  /\ \A t \in Thr : pc[t] # "okst"
  /\ sh["A"] + sh["B"] = wsucc
  /\ StatCountsFetches

CInit == Design = "two" /\ K \in Nat /\ K >= 1
=============================================================================
