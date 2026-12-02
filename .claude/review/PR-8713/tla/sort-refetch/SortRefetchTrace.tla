-------------------------- MODULE SortRefetchTrace --------------------------
(* Trace validation: is a run of the instrumented head build (b39d5def74 + TLATRACE, MAP.md "Trace validation")
   a behavior of SortRefetch? One trace = the events of one BCB while it holds one temp page (a segment). Events:
   Lf / Ulf (pgbuf_lockfree_fix_ro / pgbuf_lockfree_unfix_ro succeeded, f = the fix count its CAS wrote),
   Fix / Miss / FixWait (pgbuf_latch_bcb_upon_fix () after its CAS, BCB mutex held: granted on a found BCB, granted
   on a claimed BCB, blocked), Grant (the blocked thread woke with the latch), Unfix (pgbuf_unlatch_bcb_upon_unfix ()
   before the mutex is released), Assign (pgbuf_assign_direct_victim (), fall = 1 when the caller is
   pgbuf_lru_fall_bcb_to_zone_3 (), which takes the BCB off its LRU in the same critical section), XGetInv / XGet
   (pgbuf_get_direct_victim (): an invalidated assignment dropped / the BCB taken). The mutex-held events carry the
   state after the step: f fcnt, l latch (0 NO, 1 READ, 2 WRITE), z zone (0 LRU, 1 VOID), d VICTIM_DIRECT,
   i INVALIDATE_DIRECT_VICTIM, w waiter_exists. r is the role: R a sort re-fetch (tla_refetch set around the fix
   and the free in qfile_put_next_sort_item ()), G another READ fixer, W a WRITE fixer, A an assigner, X the
   waiter. Not logged (hidden): a failed lock-free attempt, taking the mutex, the read itself, a waiter's
   registration and wakeup. *)
EXTENDS SortRefetch, SortRefetchTraceData, Sequences

CONSTANTS TraceLog, StartVpid, HiddenWindow

VARIABLES i
TVars == <<vars, i>>
Ev == TraceLog[i + 1]

TraceProcs == {TraceLog[k].p : k \in 1..Len(TraceLog)}
              \cup {TraceLog[k].x : k \in {j \in 1..Len(TraceLog) : TraceLog[j].a = "Assign"}}
TraceRole == [q \in TraceProcs |->
               IF \E k \in 1..Len(TraceLog) : TraceLog[k].p = q
               THEN TraceLog[CHOOSE k \in 1..Len(TraceLog) : TraceLog[k].p = q].r
               ELSE "X"]

L(n) == IF n = 0 THEN "NO" ELSE IF n = 1 THEN "READ" ELSE "WRITE"
Z(n) == IF n = 1 THEN "VOID" ELSE "LRU"

\* the state a mutex-held event logged after its step
Full(e) == /\ fcnt' = e.f /\ latch' = L(e.l) /\ zone' = Z(e.z)
           /\ dv' = (e.d = 1) /\ inv' = (e.i = 1) /\ (waiters' # {}) = (e.w = 1)

TInit == /\ pc = [p \in Procs |-> StartPc(p)] /\ iter = [p \in Procs |-> 0] /\ mtx = NONE
         /\ latch = "NO" /\ fcnt = 0 /\ waiters = {} /\ granted = {}
         /\ vpid = StartVpid
         /\ zone = "LRU" /\ dv = FALSE /\ inv = FALSE /\ xwait = FALSE /\ xassigned = FALSE
         /\ assertFail = FALSE /\ invByFix = FALSE /\ xTook = FALSE /\ voidReturn = FALSE
         /\ lfTaken = FALSE /\ reload = FALSE /\ waited = FALSE
         /\ i = 0

RW(e) == e.r \in {"R", "G"}

TLogged ==
  LET e == Ev
      p == e.p
  IN IF e.a = "Lf" THEN RLf(p) /\ pc'[p] = "r_read" /\ fcnt' = e.f
     ELSE IF e.a = "Ulf" THEN RUlf(p) /\ pc'[p] # "r_ulock" /\ fcnt' = e.f
     ELSE IF e.a = "Fix" /\ RW(e) THEN RFix(p) /\ vpid = "P" /\ pc'[p] = "r_read" /\ Full(e)
     ELSE IF e.a = "Miss" /\ RW(e) THEN RFix(p) /\ vpid = "Q" /\ pc'[p] = "r_read" /\ Full(e)
     ELSE IF e.a = "FixWait" /\ RW(e) THEN RFix(p) /\ pc'[p] = "r_wait" /\ Full(e)
     ELSE IF e.a = "Grant" /\ RW(e) THEN RWait(p)
     ELSE IF e.a = "Unfix" /\ RW(e) THEN RUnfix(p) /\ Full(e)
     ELSE IF e.a = "Fix" /\ e.r = "W" THEN WFix(p) /\ vpid = "P" /\ pc'[p] = "w_write" /\ Full(e)
     ELSE IF e.a = "Miss" /\ e.r = "W" THEN WFix(p) /\ vpid = "Q" /\ pc'[p] = "w_write" /\ Full(e)
     ELSE IF e.a = "FixWait" /\ e.r = "W" THEN WFix(p) /\ pc'[p] = "w_wait" /\ Full(e)
     ELSE IF e.a = "Grant" /\ e.r = "W" THEN WWait(p)
     ELSE IF e.a = "Unfix" /\ e.r = "W" THEN WUnfix(p) /\ Full(e)
     ELSE IF e.a = "Assign" THEN ATry(p) /\ dv' /\ zone' = (IF e.fall = 1 THEN "VOID" ELSE Z(e.z))
     ELSE IF e.a = "XGetInv" THEN XGet(p) /\ inv
     ELSE IF e.a = "XGet" THEN XGet(p) /\ pc'[p] = "x_hold"
     ELSE FALSE

\* the processes of the next HiddenWindow events: an unlogged step (a failed lock-free attempt, taking the mutex,
\* the read, a waiter's registration and wakeup) belongs to a thread that logs soon after it
Window == LET hi == IF i + HiddenWindow < Len(TraceLog) THEN i + HiddenWindow ELSE Len(TraceLog)
          IN {TraceLog[k].p : k \in (i + 1)..hi}
             \cup {TraceLog[k].x : k \in {j \in (i + 1)..hi : TraceLog[j].a = "Assign"}}

THidden ==
  \E p \in Window :
    \/ RLf(p) /\ pc'[p] = "r_lock"
    \/ RLock(p) \/ RRead(p)
    \/ RUlf(p) /\ pc'[p] = "r_ulock"
    \/ RUlock(p)
    \/ WLock(p) \/ WWrite(p) \/ WUlock(p)
    \/ XReg(p) \/ XWake(p)

TNext == /\ i < Len(TraceLog)
         /\ \/ TLogged /\ i' = i + 1
            \/ THidden /\ UNCHANGED i
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
