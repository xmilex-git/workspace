---------------------------- MODULE SortRefetch ----------------------------
(* PR 8713 (CBRD-28244) at b39d5def74: the sort output phase re-fetches each original tuple's page
   (qfile_put_next_sort_item ()) with qmgr_get_old_page_read_only () -> pgbuf_fix (READ) and frees it with
   qmgr_free_old_page () -> pgbuf_unfix (); the merge-base (e3bbe664b5) used pgbuf_simple_fix (need_fix = true) /
   pgbuf_simple_unfix (), kept here as Mutant = "simple".

   One BCB of src/storage/page_buffer.c. Page "P" is the temp list page the re-fetchers want; "Q" stands for any
   other page the frame holds after a victimization. Roles:
     R  sort re-fetch worker (the PR's code path; Mutant = "simple" makes it the merge-base path)
     G  ordinary READ fixer (pgbuf_fix READ), never simple: the other side of a mix
     W  ordinary WRITE fixer (pgbuf_fix WRITE, e.g. qmgr_get_old_page ())
     A  direct victim assigner (pgbuf_lru_fall_bcb_to_zone_3 () and the flush/candidate/panic assigners)
     X  thread waiting in pgbuf_allocate_bcb () for a victim: pgbuf_get_direct_victim (), else its own LRU search
   pgbuf_latch_bcb_upon_fix ()'s idle path CAS-expects fcnt = 0 while holding the BCB mutex; with fcnt > 0 it
   spins forever: modelled as a disabled step taken with the mutex held (TLC reports it as a deadlock). *)
EXTENDS Naturals, FiniteSets

CONSTANTS Role, Mutant, MaxR, MaxW, MaxA, MaxX
\* apalache-type: Role Str -> Str
\* apalache-type: Mutant Str
\* apalache-type: MaxR Int
\* apalache-type: MaxW Int
\* apalache-type: MaxA Int
\* apalache-type: MaxX Int
\* apalache-type: pc Str -> Str
\* apalache-type: iter Str -> Int
\* apalache-type: mtx Str
\* apalache-type: latch Str
\* apalache-type: fcnt Int
\* apalache-type: waiters Set(Str)
\* apalache-type: granted Set(Str)
\* apalache-type: vpid Str
\* apalache-type: zone Str
\* apalache-type: dv Bool
\* apalache-type: inv Bool
\* apalache-type: xwait Bool
\* apalache-type: xassigned Bool
\* apalache-type: assertFail Bool
\* apalache-type: invByFix Bool
\* apalache-type: xTook Bool
\* apalache-type: voidReturn Bool
\* apalache-type: lfTaken Bool
\* apalache-type: reload Bool
\* apalache-type: waited Bool

ASSUME Mutant \in {"none", "simple", "novoid", "noinv", "lfunfix1"}

VARIABLES pc, iter, mtx, latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned,
          assertFail, invByFix, xTook, voidReturn, lfTaken, reload, waited

vars == <<pc, iter, mtx, latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned,
          assertFail, invByFix, xTook, voidReturn, lfTaken, reload, waited>>
\* @type: <<Bool, Bool, Bool, Bool, Bool, Bool, Bool>>;
ghosts == <<assertFail, invByFix, xTook, voidReturn, lfTaken, reload, waited>>

Procs == DOMAIN Role
NONE == "none"

\* role maps the cfgs substitute (a cfg takes only simple values, P19)
RoleMain == [p \in {"r1", "r2", "w", "a", "x"} |->
               IF p = "w" THEN "W" ELSE IF p = "a" THEN "A" ELSE IF p = "x" THEN "X" ELSE "R"]
RoleLeak == [p \in {"r1", "r2", "a", "x"} |-> IF p = "a" THEN "A" ELSE IF p = "x" THEN "X" ELSE "R"]
RoleMixRead == [p \in {"r1", "g"} |-> IF p = "g" THEN "G" ELSE "R"]
RoleMixWrite == [p \in {"r1", "w"} |-> IF p = "w" THEN "W" ELSE "R"]
RoleScale == [p \in {"r1", "r2", "r3", "w", "a", "x"} |->
               IF p = "w" THEN "W" ELSE IF p = "a" THEN "A" ELSE IF p = "x" THEN "X" ELSE "R"]

IsSimple(p) == Role[p] = "R" /\ Mutant = "simple"
Max(p) == IF Role[p] \in {"R", "G"} THEN MaxR ELSE IF Role[p] = "W" THEN MaxW ELSE IF Role[p] = "A" THEN MaxA ELSE MaxX
StartPc(p) == IF Role[p] \in {"R", "G"} THEN "r_lf" ELSE IF Role[p] = "W" THEN "w_lock"
              ELSE IF Role[p] = "A" THEN "a_try" ELSE "x_reg"

\* pgbuf_is_bcb_victimizable (bcb, true): not fixed, no waiter, no direct-victim flag (temp pages are clean here)
Victimizable == fcnt = 0 /\ latch = "NO" /\ waiters = {} /\ ~dv /\ ~inv

Holding == {"r_read", "r_ulf", "r_ulock", "r_unfix", "w_write", "w_ulock", "w_unfix", "x_hold", "x_ulock", "x_unfix"}
Holders == {p \in Procs : pc[p] \in Holding \/ (pc[p] \in {"r_wait", "w_wait"} /\ p \in granted)}
MutexPcs == {"r_fix", "r_unfix", "w_fix", "w_unfix", "x_unfix"}

Init == /\ pc = [p \in Procs |-> StartPc(p)]
        /\ iter = [p \in Procs |-> 0]
        /\ mtx = NONE
        /\ latch = "NO"
        /\ fcnt = 0
        /\ waiters = {}
        /\ granted = {}
        /\ vpid = "P"
        /\ zone = "LRU"
        /\ dv = FALSE
        /\ inv = FALSE
        /\ xwait = FALSE
        /\ xassigned = FALSE
        /\ assertFail = FALSE
        /\ invByFix = FALSE
        /\ xTook = FALSE
        /\ voidReturn = FALSE
        /\ lfTaken = FALSE
        /\ reload = FALSE
        /\ waited = FALSE

Finish(p) == /\ iter' = [iter EXCEPT ![p] = @ + 1]
             /\ pc' = [pc EXCEPT ![p] = IF iter[p] + 1 < Max(p) THEN StartPc(p) ELSE "done"]
Goto(p, l) == pc' = [pc EXCEPT ![p] = l] /\ UNCHANGED iter

\* pgbuf_unlatch_bcb_upon_unfix () for an ordinary unfix, under the BCB mutex: fcnt--; at 0 the latch goes to
\* NO_LATCH and either the waiters are woken (pgbuf_wakeup_reader_writer ()) or, with no waiter, the zone is
\* handled: a VOID zone BCB goes back to an LRU list (pgbuf_unlatch_void_zone_bcb ()).
Unlatch ==
  IF fcnt - 1 = 0
  THEN IF waiters # {}
       THEN \E h \in waiters :
              IF Role[h] = "W"
              THEN /\ latch' = "WRITE" /\ fcnt' = 1
                   /\ granted' = granted \cup {h} /\ waiters' = waiters \ {h}
                   /\ UNCHANGED <<zone, voidReturn, dv, xwait, xassigned>>
              ELSE \E S \in SUBSET {q \in waiters : Role[q] # "W"} :
                     /\ h \in S
                     /\ latch' = "READ" /\ fcnt' = Cardinality(S)
                     /\ granted' = granted \cup S /\ waiters' = waiters \ S
                     /\ UNCHANGED <<zone, voidReturn, dv, xwait, xassigned>>
       ELSE /\ latch' = "NO" /\ fcnt' = 0 /\ (UNCHANGED waiters /\ UNCHANGED granted)
            /\ IF zone = "VOID" /\ Mutant # "novoid"
               THEN zone' = "LRU" /\ voidReturn' = TRUE /\ (UNCHANGED dv /\ UNCHANGED xwait /\ UNCHANGED xassigned)
               ELSE IF zone = "LRU" /\ xwait /\ ~dv /\ ~inv
               \* a temp page unfixed in LRU zone 3 (PGBUF_SHOULD_IGNORE_UNFIX) may be assigned by the unfixer
               \* itself (pgbuf_assign_direct_victim () in pgbuf_unlatch_bcb_upon_unfix ()); it stays on its LRU
               THEN /\ UNCHANGED <<zone, voidReturn>>
                    /\ \/ (UNCHANGED dv /\ UNCHANGED xwait /\ UNCHANGED xassigned)
                       \/ dv' = TRUE /\ xwait' = FALSE /\ xassigned' = TRUE
               ELSE UNCHANGED <<zone, voidReturn, dv, xwait, xassigned>>
  ELSE /\ fcnt' = fcnt - 1
       /\ UNCHANGED <<latch, waiters, granted, zone, voidReturn, dv, xwait, xassigned>>

\* a fix that finds the BCB assigned as a direct victim turns the flag into INVALIDATE_DIRECT_VICTIM
\* (pgbuf_fix_release () after pgbuf_search_hash_chain (); pgbuf_simple_fix () with need_fix = true)
Invalidate(simple) ==
  IF dv /\ (simple \/ Mutant # "noinv")
  THEN dv' = FALSE /\ inv' = TRUE /\ invByFix' = TRUE
  ELSE (UNCHANGED dv /\ UNCHANGED inv /\ UNCHANGED invByFix)

(* ---------------- R / G: re-fetch (pgbuf_fix READ + pgbuf_unfix), or the simple fix under the mutant ---------- *)
\* pgbuf_lockfree_fix_ro (): CAS fcnt++ while latch READ, no waiter, fcnt > 0, vpid matches (rechecked after the CAS)
RLf(p) ==
  /\ pc[p] = "r_lf"
  /\ IF ~IsSimple(p) /\ latch = "READ" /\ waiters = {} /\ fcnt > 0 /\ vpid = "P"
     THEN fcnt' = fcnt + 1 /\ Goto(p, "r_read") /\ lfTaken' = TRUE
     ELSE Goto(p, "r_lock") /\ UNCHANGED <<fcnt, lfTaken>>
  /\ UNCHANGED <<mtx, latch, waiters, granted, vpid, zone, dv, inv, xwait, xassigned,
                 assertFail, invByFix, xTook, voidReturn, reload, waited>>

\* pgbuf_search_hash_chain () returns with the BCB mutex (or the hash mutex on a miss)
RLock(p) ==
  /\ pc[p] = "r_lock" /\ mtx = NONE /\ mtx' = p /\ Goto(p, "r_fix")
  /\ UNCHANGED <<latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

RFix(p) ==
  /\ pc[p] = "r_fix"
  /\ IF vpid = "Q"
     THEN \* miss: pgbuf_claim_bcb_for_fix () victimizes an LRU BCB and loads P into it
          IF Victimizable /\ zone = "LRU"
          THEN /\ vpid' = "P" /\ fcnt' = 1 /\ reload' = TRUE /\ mtx' = NONE /\ Goto(p, "r_read")
               /\ IF IsSimple(p)
                  THEN latch' = "NO" /\ zone' = "LRU"   \* pgbuf_simple_fix: fcnt only, pgbuf_lru_add_new_bcb_to_*
                  ELSE latch' = "READ" /\ zone' = "VOID" \* pgbuf_fix: latched, VOID until the unfix
               /\ UNCHANGED <<waiters, granted, dv, inv, xwait, xassigned, assertFail, invByFix, xTook, voidReturn,
                              lfTaken, waited>>
          ELSE \* no victim now: pgbuf_allocate_bcb () waits elsewhere; retry the fix
               /\ mtx' = NONE /\ Goto(p, "r_lf")
               /\ UNCHANGED <<latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>
     ELSE /\ Invalidate(IsSimple(p))
          /\ IF IsSimple(p)
             THEN \* pgbuf_simple_fix: fcnt++ whatever the latch
                  /\ fcnt' = fcnt + 1 /\ mtx' = NONE /\ Goto(p, "r_read")
                  /\ UNCHANGED <<latch, waiters, granted, waited>>
             ELSE IF latch = "NO"
             THEN /\ fcnt = 0      \* idle CAS expects fcnt = 0; otherwise it spins holding the mutex
                  /\ latch' = "READ" /\ fcnt' = 1 /\ mtx' = NONE /\ Goto(p, "r_read")
                  /\ UNCHANGED <<waiters, granted, waited>>
             ELSE IF latch = "READ" /\ waiters = {}
             THEN /\ fcnt' = fcnt + 1 /\ mtx' = NONE /\ Goto(p, "r_read")
                  /\ UNCHANGED <<latch, waiters, granted, waited>>
             ELSE /\ waiters' = waiters \cup {p} /\ waited' = TRUE /\ mtx' = NONE /\ Goto(p, "r_wait")
                  /\ UNCHANGED <<latch, fcnt, granted>>
          /\ UNCHANGED <<vpid, zone, xwait, xassigned, assertFail, xTook, voidReturn, lfTaken, reload>>

RWait(p) ==
  /\ pc[p] = "r_wait" /\ p \in granted /\ granted' = granted \ {p} /\ Goto(p, "r_read")
  /\ UNCHANGED <<mtx, latch, fcnt, waiters, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

\* the tuple copy: qfile_add_tuple_to_list_from () reads page_p + offset
RRead(p) ==
  /\ pc[p] = "r_read" /\ Goto(p, "r_ulf")
  /\ UNCHANGED <<mtx, latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

\* pgbuf_lockfree_unfix_ro (): CAS fcnt-- while latch READ, no waiter, fcnt # 1
RUlf(p) ==
  /\ pc[p] = "r_ulf"
  /\ IF ~IsSimple(p) /\ latch = "READ" /\ waiters = {} /\ (fcnt # 1 \/ Mutant = "lfunfix1")
     THEN fcnt' = fcnt - 1 /\ Finish(p)
     ELSE Goto(p, "r_ulock") /\ UNCHANGED fcnt
  /\ UNCHANGED <<mtx, latch, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

RUlock(p) ==
  /\ pc[p] = "r_ulock" /\ mtx = NONE /\ mtx' = p /\ Goto(p, "r_unfix")
  /\ UNCHANGED <<latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

RUnfix(p) ==
  /\ pc[p] = "r_unfix"
  /\ IF IsSimple(p)
     THEN fcnt' = fcnt - 1 /\ UNCHANGED <<latch, waiters, granted, zone, voidReturn, dv, xwait, xassigned>>   \* pgbuf_simple_unfix
     ELSE Unlatch
  /\ mtx' = NONE /\ Finish(p)
  /\ UNCHANGED <<vpid, inv, assertFail, invByFix, xTook, lfTaken, reload, waited>>

(* ---------------- W: ordinary WRITE fix ---------------- *)
WLock(p) ==
  /\ pc[p] = "w_lock" /\ mtx = NONE /\ mtx' = p /\ Goto(p, "w_fix")
  /\ UNCHANGED <<latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

WFix(p) ==
  /\ pc[p] = "w_fix"
  /\ IF vpid = "Q"
     THEN IF Victimizable /\ zone = "LRU"
          THEN /\ vpid' = "P" /\ fcnt' = 1 /\ latch' = "WRITE" /\ zone' = "VOID" /\ mtx' = NONE
               /\ Goto(p, "w_write")
               /\ UNCHANGED <<waiters, granted, dv, inv, xwait, xassigned, ghosts>>
          ELSE /\ mtx' = NONE /\ Goto(p, "w_lock")
               /\ UNCHANGED <<latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>
     ELSE /\ Invalidate(FALSE)
          /\ IF latch = "NO"
             THEN /\ fcnt = 0      \* idle CAS; spins with fcnt > 0
                  /\ latch' = "WRITE" /\ fcnt' = 1 /\ mtx' = NONE /\ Goto(p, "w_write")
                  /\ (UNCHANGED waiters /\ UNCHANGED granted)
             ELSE /\ waiters' = waiters \cup {p} /\ mtx' = NONE /\ Goto(p, "w_wait")
                  /\ UNCHANGED <<latch, fcnt, granted>>
          /\ UNCHANGED <<vpid, zone, xwait, xassigned, assertFail, xTook, voidReturn, lfTaken, reload, waited>>

WWait(p) ==
  /\ pc[p] = "w_wait" /\ p \in granted /\ granted' = granted \ {p} /\ Goto(p, "w_write")
  /\ UNCHANGED <<mtx, latch, fcnt, waiters, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

WWrite(p) ==
  /\ pc[p] = "w_write" /\ Goto(p, "w_ulock")
  /\ UNCHANGED <<mtx, latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

WUlock(p) ==
  /\ pc[p] = "w_ulock" /\ mtx = NONE /\ mtx' = p /\ Goto(p, "w_unfix")
  /\ UNCHANGED <<latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

WUnfix(p) ==
  /\ pc[p] = "w_unfix" /\ Unlatch /\ mtx' = NONE /\ Finish(p)
  /\ UNCHANGED <<vpid, inv, assertFail, invByFix, xTook, lfTaken, reload, waited>>

(* ---------------- A: direct victim assignment ---------------- *)
\* PGBUF_BCB_TRYLOCK + pgbuf_is_bcb_victimizable + pgbuf_assign_direct_victim (), one BCB-mutex critical section;
\* zone' = VOID when the assigner also takes it off its LRU (pgbuf_lru_fall_bcb_to_zone_3 ()), LRU otherwise
ATry(p) ==
  /\ pc[p] = "a_try"
  /\ IF mtx = NONE /\ xwait /\ Victimizable /\ zone = "LRU"
     THEN /\ dv' = TRUE /\ xwait' = FALSE /\ xassigned' = TRUE
          /\ \E z \in {"VOID", "LRU"} : zone' = z
     ELSE UNCHANGED <<dv, xwait, xassigned, zone>>
  /\ Finish(p)
  /\ UNCHANGED <<mtx, latch, fcnt, waiters, granted, vpid, inv, ghosts>>

(* ---------------- X: a thread allocating a BCB ---------------- *)
\* pgbuf_allocate_bcb (): register in the direct-victim waiter queue and sleep
XReg(p) ==
  /\ pc[p] = "x_reg" /\ xwait' = TRUE /\ Goto(p, "x_sleep")
  /\ UNCHANGED <<mtx, latch, fcnt, waiters, granted, vpid, zone, dv, inv, xassigned, ghosts>>

XWake(p) ==
  /\ pc[p] = "x_sleep" /\ xassigned /\ Goto(p, "x_get")
  /\ UNCHANGED <<mtx, latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

\* timed wakeup with nothing assigned: search the LRU itself
XTimeout(p) ==
  /\ pc[p] = "x_sleep" /\ ~xassigned /\ xwait' = FALSE /\ Goto(p, "x_search")
  /\ UNCHANGED <<mtx, latch, fcnt, waiters, granted, vpid, zone, dv, inv, xassigned, ghosts>>

\* pgbuf_get_direct_victim (): TAS the slot, lock the BCB; INVALIDATE -> clear, NULL; else clear VICTIM_DIRECT,
\* assert victimizable, remove from its LRU (zone VOID), victimize and load the thread's own page Q (WRITE)
XGet(p) ==
  /\ pc[p] = "x_get" /\ mtx = NONE /\ xassigned' = FALSE
  /\ IF inv
     THEN /\ inv' = FALSE /\ Goto(p, "x_search")
          /\ UNCHANGED <<latch, fcnt, vpid, zone, dv, assertFail, xTook>>
     ELSE /\ dv' = FALSE
          /\ IF fcnt > 0 \/ latch # "NO" \/ waiters # {}
             THEN assertFail' = TRUE /\ Goto(p, "x_search") /\ UNCHANGED <<latch, fcnt, vpid, zone, xTook>>
             ELSE /\ vpid' = "Q" /\ zone' = "VOID" /\ fcnt' = 1 /\ latch' = "WRITE" /\ xTook' = TRUE
                  /\ Goto(p, "x_hold") /\ UNCHANGED assertFail
          /\ UNCHANGED inv
  /\ UNCHANGED <<mtx, waiters, granted, xwait, invByFix, voidReturn, lfTaken, reload, waited>>

\* pgbuf_get_victim () from an LRU list: the BCB is taken only when victimizable and on an LRU
XSearch(p) ==
  /\ pc[p] = "x_search" /\ mtx = NONE
  /\ IF Victimizable /\ zone = "LRU"
     THEN /\ vpid' = "Q" /\ zone' = "VOID" /\ fcnt' = 1 /\ latch' = "WRITE" /\ Goto(p, "x_hold")
     ELSE Finish(p) /\ UNCHANGED <<vpid, zone, fcnt, latch>>
  /\ UNCHANGED <<mtx, waiters, granted, dv, inv, xwait, xassigned, ghosts>>

XHold(p) ==
  /\ pc[p] = "x_hold" /\ Goto(p, "x_ulock")
  /\ UNCHANGED <<mtx, latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

XUlock(p) ==
  /\ pc[p] = "x_ulock" /\ mtx = NONE /\ mtx' = p /\ Goto(p, "x_unfix")
  /\ UNCHANGED <<latch, fcnt, waiters, granted, vpid, zone, dv, inv, xwait, xassigned, ghosts>>

XUnfix(p) ==
  /\ pc[p] = "x_unfix" /\ Unlatch /\ mtx' = NONE /\ Finish(p)
  /\ UNCHANGED <<vpid, inv, assertFail, invByFix, xTook, lfTaken, reload, waited>>

Terminated == \A p \in Procs : pc[p] = "done"

Next ==
  \/ \E p \in Procs :
       \/ RLf(p) \/ RLock(p) \/ RFix(p) \/ RWait(p) \/ RRead(p) \/ RUlf(p) \/ RUlock(p) \/ RUnfix(p)
       \/ WLock(p) \/ WFix(p) \/ WWait(p) \/ WWrite(p) \/ WUlock(p) \/ WUnfix(p)
       \/ ATry(p)
       \/ XReg(p) \/ XWake(p) \/ XTimeout(p) \/ XGet(p) \/ XSearch(p) \/ XHold(p) \/ XUlock(p) \/ XUnfix(p)
  \/ (Terminated /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars

(* ---------------- properties ---------------- *)
Readers == {p \in Procs : pc[p] = "r_read"}
Writers == {p \in Procs : pc[p] = "w_write"}

\* C1: no BCB is left in the VOID zone unfixed, unassigned and unlatched (no LRU list will ever offer it again)
NoVoidLeak == (mtx = NONE /\ zone = "VOID" /\ fcnt = 0) => (dv \/ inv)
\* C2: a BCB nobody fixes carries no latch (else a later WRITE fix waits forever)
NoLatchLeak == fcnt = 0 => latch = "NO"
\* C2: no read while a writer modifies the page, at most one writer
NoRWConflict == Writers # {} => (Readers = {} /\ Cardinality(Writers) = 1)
\* C3: a re-fetch reads page P, never a frame reused for another page
SafeRead == \A p \in Readers : vpid = "P"
\* C3: pgbuf_get_direct_victim ()'s "should not happen" assert (a fixed BCB handed to the waiter)
NoAssert == ~assertFail
\* well-formedness: the fix count is the number of holders
FixCount == fcnt = Cardinality(Holders)

\* witnesses (expected violated)
NotInvByFix == ~invByFix
NotXTook == ~xTook
NotVoidReturn == ~voidReturn
NotLfTaken == ~lfTaken
NotReload == ~reload
NotWaited == ~waited

(* ---------------- inductive invariant ---------------- *)
RPcs == {"r_lf", "r_lock", "r_fix", "r_wait", "r_read", "r_ulf", "r_ulock", "r_unfix", "done"}
WPcs == {"w_lock", "w_fix", "w_wait", "w_write", "w_ulock", "w_unfix", "done"}
XPcs == {"x_reg", "x_sleep", "x_get", "x_search", "x_hold", "x_ulock", "x_unfix", "done"}

TypeOK ==
  /\ DOMAIN pc = Procs /\ DOMAIN iter = Procs
  /\ \A p \in Procs : iter[p] >= 0 /\ iter[p] <= Max(p)
  /\ \A p \in Procs : (pc[p] = "done") = (iter[p] = Max(p))
  /\ mtx \in Procs \cup {NONE}
  /\ latch \in {"NO", "READ", "WRITE"}
  /\ fcnt >= 0
  /\ waiters \subseteq Procs /\ granted \subseteq Procs
  /\ vpid \in {"P", "Q"} /\ zone \in {"LRU", "VOID"}

PcRole ==
  \A p \in Procs :
    /\ Role[p] \in {"R", "G"} => pc[p] \in RPcs
    /\ Role[p] = "W" => pc[p] \in WPcs
    /\ Role[p] = "A" => pc[p] \in {"a_try", "done"}
    /\ Role[p] = "X" => pc[p] \in XPcs

MutexOwner ==
  /\ \A p \in Procs : (pc[p] \in MutexPcs) => mtx = p
  /\ mtx # NONE => (mtx \in Procs /\ pc[mtx] \in MutexPcs)

WaitSets ==
  /\ waiters \cap granted = {}
  /\ \A p \in waiters : pc[p] \in {"r_wait", "w_wait"}
  /\ \A p \in granted : pc[p] \in {"r_wait", "w_wait"}
  /\ \A p \in Procs : pc[p] \in {"r_wait", "w_wait"} => (p \in waiters \/ p \in granted)

LatchShape ==
  /\ latch = "WRITE" => (fcnt = 1 /\ \E p \in Holders : Role[p] \in {"W", "X"})
  /\ latch = "READ" => \A p \in Holders : Role[p] \in {"R", "G"}
  /\ (fcnt > 0 /\ Mutant # "simple") => latch # "NO"
  /\ waiters # {} => latch # "NO"

PageShape ==
  /\ \A p \in Holders : Role[p] = "X" => vpid = "Q"
  /\ \A p \in Holders : Role[p] # "X" => vpid = "P"
  /\ (waiters # {} \/ granted # {}) => vpid = "P"

\* the direct-victim slot of X holds this BCB from the assignment until pgbuf_get_direct_victim ()
VictimFlags ==
  /\ ~(dv /\ inv)
  /\ dv => (fcnt = 0 /\ latch = "NO" /\ waiters = {} /\ xassigned)
  /\ inv => xassigned
  /\ xassigned => (dv \/ inv)
  /\ xassigned => \A p \in Procs : Role[p] = "X" => pc[p] \in {"x_sleep", "x_get"}
  /\ xwait => \A p \in Procs : Role[p] = "X" => (pc[p] = "x_sleep" /\ ~xassigned)
  /\ ~xwait => \A p \in Procs : Role[p] = "X" => (pc[p] = "x_sleep" => xassigned)
  /\ (xassigned \/ xwait) => \E p \in Procs : Role[p] = "X"
  /\ \A p \in Procs : (Role[p] = "X" /\ pc[p] = "x_get") => xassigned

\* every step is atomic, so outside a step a VOID BCB nobody fixes is always owned by a direct-victim assignment
VoidOwned == (zone = "VOID" /\ fcnt = 0) => dv

GhostsOK ==
  /\ xTook => \E p \in Procs : Role[p] = "X"

IndInv ==
  /\ TypeOK
  /\ PcRole
  /\ MutexOwner
  /\ WaitSets
  /\ FixCount
  /\ LatchShape
  /\ PageShape
  /\ VictimFlags
  /\ GhostsOK
  /\ VoidOwned
  /\ NoVoidLeak
  /\ NoLatchLeak
  /\ NoRWConflict
  /\ SafeRead
  /\ NoAssert

\* Apalache: the role set fixed, the integer bounds open
CInit == /\ Role = RoleMain /\ Mutant = "none"
         /\ MaxR \in Nat /\ MaxR >= 1 /\ MaxW \in Nat /\ MaxW >= 1
         /\ MaxA \in Nat /\ MaxA >= 1 /\ MaxX \in Nat /\ MaxX >= 1
=============================================================================
