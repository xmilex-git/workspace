--------------------------- MODULE PageLatchWaiter ---------------------------
(* PR 8587 (CBRD-28163), head 76a68499e: one BCB's atomic latch word (latch mode, fix count, waiter_exists), its
   wait queue, and the threads that fix it, wait on it, give up (latch timeout, interrupt) and release it.
   Code: src/storage/page_buffer.c pgbuf_latch_bcb_upon_fix, pgbuf_block_bcb, pgbuf_timed_sleep,
   pgbuf_timed_sleep_error_handling, pgbuf_unlatch_bcb_upon_unfix, pgbuf_wakeup_reader_writer,
   pgbuf_lockfree_fix_ro, pgbuf_lockfree_unfix_ro; src/thread/thread_entry.cpp
   thread_suspend_timeout_wakeup_and_unlock_entry.  Every step under the BCB mutex is one action (the mutex is
   free before and after it); a step under a thread entry lock names that lock in its guard. *)
EXTENDS Naturals, FiniteSets

\* apalache-type: Threads Set(Str)
\* apalache-type: Modes Str -> Set(Str)
\* apalache-type: Holders0 Set(Str)
\* apalache-type: CanGiveUp Set(Str)
\* apalache-type: CanRetry Set(Str)
\* apalache-type: MaxReq Int
\* apalache-type: MaxTk Int
\* apalache-type: Mutant Str
\* apalache-type: pc Str -> Str
\* apalache-type: mode Str
\* apalache-type: fcnt Int
\* apalache-type: wex Bool
\* apalache-type: qpos Str -> Int
\* apalache-type: tk Int
\* apalache-type: req Str -> Str
\* apalache-type: res Str -> Str
\* apalache-type: elock Str -> Str
\* apalache-type: holders Set(Str)
\* apalache-type: nreq Str -> Int
\* apalache-type: falseBlock Bool
\* apalache-type: lostGrant Bool
\* apalache-type: badUnlock Bool
\* apalache-type: gaveUp Str -> Bool
\* apalache-type: h0 Bool
\* apalache-type: hm Str -> Str

CONSTANTS Threads, \* thread entries
  Modes,           \* Threads -> the latch modes it requests: {"flush"} waits for a flush; a CS worker serves many sessions
  Holders0,        \* threads holding a READ latch at the start (a long scan)
  CanGiveUp,       \* threads whose wait may time out or be interrupted
  CanRetry,        \* threads whose timed-out wait may go back to sleep (logtb_is_current_active false)
  MaxReq,          \* requests per thread
  MaxTk,           \* queue tickets (bounds TLC)
  Mutant           \* "none" | "merge-base-eh" | "merge-base-timeout" | "clear-always" | "head-only"
                   \* | "early-return"

VARIABLES pc,      \* thread -> "idle" | "sleep" | "wait" | "to" | "int" | "mbto" | "eh" | "hold" | "end"
  mode,            \* latch mode: "no" | "read" | "write"
  fcnt,            \* fix count of the latch word
  wex,             \* waiter_exists of the latch word
  qpos,            \* thread -> its ticket in the BCB wait queue (0: not queued); FIFO by ticket
  tk,              \* last ticket handed out
  req,             \* thread -> request_latch_mode: "none" | "read" | "write" | "nolatch"
  res,             \* thread -> resume_status: "susp" | "resumed" | "int"
  elock,           \* thread -> owner of that thread entry's th_entry_lock ("none")
  holders,         \* threads the fix count counts
  nreq,            \* requests made per thread
  falseBlock,      \* ghost: a READ request blocked on a READ-latched page with no blocked reader or writer queued
  lostGrant,       \* ghost: a thread was granted the latch and returned an error (C3)
  badUnlock,       \* ghost: an entry lock released by a thread that does not hold it, or a wait on it unheld (C4)
  gaveUp,          \* thread -> it has set PGBUF_NO_LATCH and not yet run the error handling
  h0,              \* ghost: the error handling left a READ waiter behind a flush waiter and no blocked writer (H0)
  hm               \* thread -> the mode it holds the latch in while in holders

vars == <<pc, mode, fcnt, wex, qpos, tk, req, res, elock, holders, nreq, falseBlock, lostGrant, badUnlock, gaveUp, h0, hm>>

Queued == {t \in Threads : qpos[t] > 0}
\* pgbuf_is_exist_blocked_reader_writer
\* @type: (Str -> Int) => Set(Str);
Blocked(q) == {t \in Threads : q[t] > 0 /\ req[t] \in {"read", "write"}}
\* @type: (Str -> Int, Str) => Bool;
IsHead(q, t) == q[t] > 0 /\ \A u \in Threads : q[u] > 0 => q[t] <= q[u]
\* threads between the end of their wait and the end of their error handling
Transit == {t \in Threads : pc[t] \in {"to", "int", "mbto", "mbset", "eh"}}

Init ==
  /\ pc = [t \in Threads |-> IF t \in Holders0 THEN "hold" ELSE "idle"]
  /\ mode = IF Holders0 = {} THEN "no" ELSE "read"
  /\ fcnt = Cardinality(Holders0)
  /\ wex = FALSE
  /\ qpos = [t \in Threads |-> 0] /\ tk = 0
  /\ req = [t \in Threads |-> "none"] /\ res = [t \in Threads |-> "susp"]
  /\ elock = [t \in Threads |-> "none"]
  /\ holders = Holders0
  /\ nreq = [t \in Threads |-> IF t \in Holders0 THEN 1 ELSE 0]
  /\ falseBlock = FALSE /\ lostGrant = FALSE /\ badUnlock = FALSE
  /\ gaveUp = [t \in Threads |-> FALSE]
  /\ h0 = FALSE
  /\ hm = [t \in Threads |-> IF t \in Holders0 THEN "read" ELSE "none"]

(* pgbuf_latch_bcb_upon_fix under the BCB mutex: an idle page or a READ request on a READ page without
   waiter_exists is granted; otherwise waiter_exists is set, pgbuf_block_bcb appends the thread with its request,
   and pgbuf_timed_sleep takes the thread's own entry lock before it releases the BCB mutex *)
Fix(t, m) ==
  /\ pc[t] = "idle" /\ m \in Modes[t] /\ m # "flush" /\ nreq[t] < MaxReq /\ tk < MaxTk
  /\ nreq' = [nreq EXCEPT ![t] = @ + 1]
  /\ IF mode = "no" \/ (m = "read" /\ mode = "read" /\ ~wex)
       THEN /\ mode' = m /\ fcnt' = fcnt + 1 /\ holders' = holders \cup {t} /\ hm' = [hm EXCEPT ![t] = m]
            /\ wex' = (IF mode = "no" THEN FALSE ELSE wex)
            /\ pc' = [pc EXCEPT ![t] = "hold"]
            /\ UNCHANGED <<qpos, tk, req, res, elock, falseBlock>>
       ELSE /\ falseBlock' = (falseBlock \/ (m = "read" /\ mode = "read" /\ Blocked(qpos) = {} /\ Transit = {}))
            /\ wex' = TRUE
            /\ tk' = tk + 1 /\ qpos' = [qpos EXCEPT ![t] = tk + 1]
            /\ req' = [req EXCEPT ![t] = m] /\ res' = [res EXCEPT ![t] = "susp"]
            /\ elock' = [elock EXCEPT ![t] = t]
            /\ pc' = [pc EXCEPT ![t] = "sleep"]
            /\ UNCHANGED <<mode, fcnt, holders, hm>>
  /\ UNCHANGED <<lostGrant, badUnlock, gaveUp, h0>>

(* pgbuf_block_bcb with PGBUF_LATCH_FLUSH (pgbuf_fix's wait for a page being flushed): appended without setting
   waiter_exists (CBRD-27970), infinite wait; pgbuf_wake_flush_waiters unlinks it under the BCB mutex *)
FlushWait(t) ==
  /\ pc[t] = "idle" /\ Modes[t] = {"flush"} /\ nreq[t] < MaxReq /\ tk < MaxTk
  /\ nreq' = [nreq EXCEPT ![t] = @ + 1]
  /\ tk' = tk + 1 /\ qpos' = [qpos EXCEPT ![t] = tk + 1] /\ req' = [req EXCEPT ![t] = "flush"]
  /\ pc' = [pc EXCEPT ![t] = "fwait"]
  /\ UNCHANGED <<mode, fcnt, wex, res, elock, holders, falseBlock, lostGrant, badUnlock, gaveUp, h0, hm>>
FlushDone(t) ==
  /\ pc[t] = "fwait"
  /\ qpos' = [qpos EXCEPT ![t] = 0] /\ req' = [req EXCEPT ![t] = "none"]
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ UNCHANGED <<mode, fcnt, wex, tk, res, elock, holders, nreq, falseBlock, lostGrant, badUnlock, gaveUp, h0, hm>>

\* pgbuf_lockfree_fix_ro: one CAS, no BCB mutex
LfFix(t) ==
  /\ pc[t] = "idle" /\ nreq[t] < MaxReq /\ "read" \in Modes[t]
  /\ mode = "read" /\ ~wex /\ fcnt > 0
  /\ fcnt' = fcnt + 1 /\ holders' = holders \cup {t} /\ nreq' = [nreq EXCEPT ![t] = @ + 1]
  /\ hm' = [hm EXCEPT ![t] = "read"]
  /\ pc' = [pc EXCEPT ![t] = "hold"]
  /\ UNCHANGED <<mode, wex, qpos, tk, req, res, elock, falseBlock, lostGrant, badUnlock, gaveUp, h0>>

\* thread_suspend_timeout_wakeup_and_unlock_entry: pthread_cond_timedwait releases the entry lock and sleeps
Sleep(t) ==
  /\ pc[t] = "sleep"
  /\ badUnlock' = (badUnlock \/ elock[t] # t)
  /\ elock' = [elock EXCEPT ![t] = "none"]
  /\ pc' = [pc EXCEPT ![t] = "wait"]
  /\ UNCHANGED <<mode, fcnt, wex, qpos, tk, req, res, holders, nreq, falseBlock, lostGrant, gaveUp, h0, hm>>

(* woken with THREAD_PGBUF_RESUMED: the wait retakes and releases the entry lock, pgbuf_timed_sleep takes it,
   sees RESUMED and releases it (r == NO_ERROR); the waker has already counted the latch for the thread *)
Wake(t) ==
  /\ pc[t] = "wait" /\ res[t] = "resumed" /\ elock[t] = "none"
  /\ pc' = [pc EXCEPT ![t] = "hold"]
  /\ UNCHANGED <<mode, fcnt, wex, qpos, tk, req, res, elock, holders, nreq, falseBlock, lostGrant, badUnlock, gaveUp, h0, hm>>

\* the timed wait returns ER_CSS_PTHREAD_COND_TIMEDOUT (also when a grant raced the timeout), entry lock released
TimeoutRet(t) ==
  /\ pc[t] = "wait" /\ t \in CanGiveUp /\ elock[t] = "none"
  /\ pc' = [pc EXCEPT ![t] = IF Mutant = "merge-base-timeout" THEN "mbto" ELSE "to"]
  /\ UNCHANGED <<mode, fcnt, wex, qpos, tk, req, res, elock, holders, nreq, falseBlock, lostGrant, badUnlock, gaveUp, h0, hm>>

\* an interrupt wakes the wait (r == NO_ERROR, resume_status not RESUMED)
Interrupt(t) ==
  /\ pc[t] = "wait" /\ t \in CanGiveUp /\ res[t] = "susp" /\ elock[t] = "none"
  /\ res' = [res EXCEPT ![t] = "int"]
  /\ pc' = [pc EXCEPT ![t] = "int"]
  /\ UNCHANGED <<mode, fcnt, wex, qpos, tk, req, elock, holders, nreq, falseBlock, lostGrant, badUnlock, gaveUp, h0, hm>>

(* pgbuf_timed_sleep after the wait, under the thread's own entry lock (head: the interrupt branch and, since the
   PR, the timeout branch): RESUMED -> release, return NO_ERROR; a timed-out wait of a transaction that is not
   active goes back to sleep holding the lock (try_again); otherwise PGBUF_NO_LATCH, release, error handling *)
Check(t) ==
  /\ pc[t] \in {"to", "int"} /\ elock[t] = "none"
  /\ \/ /\ res[t] = "resumed"
        /\ pc' = [pc EXCEPT ![t] = "hold"]
        /\ UNCHANGED <<req, res, elock, gaveUp>>
     \/ /\ res[t] # "resumed" /\ pc[t] = "to" /\ t \in CanRetry
        /\ elock' = [elock EXCEPT ![t] = t] /\ res' = [res EXCEPT ![t] = "susp"]
        /\ pc' = [pc EXCEPT ![t] = "sleep"]
        /\ UNCHANGED <<req, gaveUp>>
     \/ /\ res[t] # "resumed"
        /\ req' = [req EXCEPT ![t] = "nolatch"] /\ gaveUp' = [gaveUp EXCEPT ![t] = TRUE]
        /\ pc' = [pc EXCEPT ![t] = "eh"]
        /\ UNCHANGED <<res, elock>>
  /\ UNCHANGED <<mode, fcnt, wex, qpos, tk, holders, nreq, falseBlock, lostGrant, badUnlock, h0, hm>>

(* merge-base timeout branch: resume_status read, PGBUF_NO_LATCH written and the lock "released" with the entry
   lock not held; a grant may fall between the read and the write *)
MbCheck(t) ==
  /\ pc[t] = "mbto"
  /\ badUnlock' = TRUE
  /\ \/ /\ res[t] = "resumed" /\ pc' = [pc EXCEPT ![t] = "hold"] /\ UNCHANGED <<req, gaveUp, res>>
     \/ /\ res[t] # "resumed" /\ t \in CanRetry
        /\ res' = [res EXCEPT ![t] = "susp"] /\ pc' = [pc EXCEPT ![t] = "sleep"] /\ UNCHANGED <<req, gaveUp>>
     \/ /\ res[t] # "resumed" /\ pc' = [pc EXCEPT ![t] = "mbset"] /\ UNCHANGED <<req, gaveUp, res>>
  /\ UNCHANGED <<mode, fcnt, wex, qpos, tk, elock, holders, nreq, falseBlock, lostGrant, h0, hm>>
MbSet(t) ==
  /\ pc[t] = "mbset"
  /\ req' = [req EXCEPT ![t] = "nolatch"] /\ gaveUp' = [gaveUp EXCEPT ![t] = TRUE]
  /\ pc' = [pc EXCEPT ![t] = "eh"]
  /\ UNCHANGED <<mode, fcnt, wex, qpos, tk, res, elock, holders, nreq, falseBlock, lostGrant, badUnlock, h0, hm>>

(* pgbuf_timed_sleep_error_handling under the BCB mutex: case 1 not queued, case 2 unlinked from the middle,
   case 3 unlinked from the head and the READ waiters right behind it granted while the page is READ-latched (each
   grant under that waiter's entry lock); at the end (head) waiter_exists is cleared when no blocked reader or
   writer is left; the caller releases the BCB mutex and returns ER_FAILED *)
\* @type: (Str -> Int, Str) => Set(Str);
GrantRun(q, t) ==
  \* the READ waiters at the head of the queue once t is unlinked, while the page is READ-latched
  IF mode # "read" THEN {}
  ELSE {u \in Threads : q[u] > 0 /\ u # t /\ req[u] = "read"
                        /\ \A v \in Threads : (q[v] > 0 /\ v # t /\ q[v] < q[u]) => req[v] = "read"}

EH(t) ==
  /\ pc[t] = "eh"
  /\ LET case3 == IsHead(qpos, t)
         g == IF case3 THEN GrantRun(qpos, t) ELSE {}
         q2 == [u \in Threads |-> IF u = t \/ u \in g THEN 0 ELSE qpos[u]]
         blocked2 == {u \in Threads : q2[u] > 0 /\ req[u] \in {"read", "write"}}
         headBlocked == \E u \in Threads : IsHead(q2, u) /\ req[u] \in {"read", "write"}
     IN /\ \A u \in g : elock[u] = "none"
        /\ qpos' = q2
        /\ fcnt' = fcnt + Cardinality(g) /\ holders' = holders \cup g
        /\ hm' = [u \in Threads |-> IF u \in g THEN "read" ELSE hm[u]]
        /\ res' = [u \in Threads |-> IF u \in g THEN "resumed" ELSE res[u]]
        /\ wex' = IF Mutant = "merge-base-eh" THEN wex
                  ELSE IF Mutant = "clear-always" THEN FALSE
                  ELSE IF Mutant = "head-only" THEN (IF headBlocked THEN wex ELSE FALSE)
                  ELSE IF Mutant = "early-return" /\ ~case3 THEN wex
                  ELSE (IF blocked2 = {} THEN FALSE ELSE wex)
        /\ lostGrant' = (lostGrant \/ t \in holders)
        \* H0: a READ waiter of a READ-latched page is left behind a flush waiter, with no blocked writer ahead of it
        /\ h0' = (h0 \/ (mode = "read"
                          /\ \E fw, r \in Threads : q2[fw] > 0 /\ req[fw] = "flush" /\ q2[r] > 0 /\ req[r] = "read"
                                                  /\ q2[fw] < q2[r]
                                                  /\ ~\E w \in Threads : q2[w] > 0 /\ req[w] = "write" /\ q2[w] < q2[r]))
  /\ gaveUp' = [gaveUp EXCEPT ![t] = FALSE]
  /\ req' = [req EXCEPT ![t] = "none"]
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ UNCHANGED <<mode, tk, elock, nreq, falseBlock, badUnlock>>

(* pgbuf_unfix: pgbuf_lockfree_unfix_ro when the page is READ-latched, waiter_exists is clear and the count stays
   above zero; otherwise pgbuf_unlatch_bcb_upon_unfix under the BCB mutex, which at a zero count runs
   pgbuf_wakeup_reader_writer: PGBUF_NO_LATCH entries are unlinked; the first live waiter is granted; behind a
   granted READ every READ waiter is granted (a WRITE waiter is passed over); behind a granted WRITE the walk stops at
   the next live waiter.  Each grant is made under the waiter's entry lock.  Then waiter_exists is cleared when no
   blocked reader or writer is left. *)
LfUnfix(t) ==
  /\ pc[t] = "hold" /\ mode = "read" /\ ~wex /\ fcnt # 1
  /\ fcnt' = fcnt - 1 /\ holders' = holders \ {t}
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ UNCHANGED <<mode, wex, qpos, tk, req, res, elock, nreq, falseBlock, lostGrant, badUnlock, gaveUp, h0, hm>>

\* @type: (Str -> Int) => Set(Str);
Live(q) == {u \in Threads : q[u] > 0 /\ req[u] \in {"read", "write"}}
\* @type: (Str -> Int) => Set(Str);
First(q) == {u \in Live(q) : \A v \in Live(q) : q[u] <= q[v]}

Unfix(t) ==
  /\ pc[t] = "hold" /\ ~(mode = "read" /\ ~wex /\ fcnt # 1)
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ IF fcnt > 1
       THEN /\ fcnt' = fcnt - 1 /\ holders' = holders \ {t}
            /\ UNCHANGED <<mode, wex, qpos, res, hm>>
       ELSE LET L == Live(qpos)
                f == First(qpos)
                fm == IF f = {} THEN "no" ELSE req[CHOOSE u \in f : TRUE]
                g == IF f = {} THEN {}
                     ELSE IF fm = "write" THEN f
                     ELSE {u \in L : req[u] = "read"}
                \* the walk stops at the live waiter after a granted WRITE: dead entries behind it stay
                stopAt == IF fm = "write" /\ L \ f # {}
                          THEN CHOOSE u \in L \ f : \A v \in L \ f : qpos[u] <= qpos[v] ELSE "none"
                q2 == [u \in Threads |-> IF u \in g THEN 0
                                         ELSE IF qpos[u] > 0 /\ req[u] = "nolatch"
                                                 /\ (stopAt = "none" \/ qpos[u] < qpos[stopAt]) THEN 0
                                         ELSE qpos[u]]
            IN /\ \A u \in g : elock[u] = "none"
               /\ fcnt' = Cardinality(g) /\ holders' = (holders \ {t}) \cup g
               /\ hm' = [u \in Threads |-> IF u \in g THEN req[u] ELSE hm[u]]
               /\ mode' = fm
               /\ qpos' = q2
               /\ res' = [u \in Threads |-> IF u \in g THEN "resumed" ELSE res[u]]
               /\ wex' = IF {u \in Threads : q2[u] > 0 /\ req[u] \in {"read", "write"}} = {} THEN FALSE ELSE wex
  /\ UNCHANGED <<tk, req, elock, nreq, falseBlock, lostGrant, badUnlock, gaveUp, h0>>

Done == \A t \in Threads : pc[t] = "idle" /\ (nreq[t] = MaxReq \/ tk = MaxTk)

Next ==
  \/ \E t \in Threads : \E m \in {"read", "write"} : Fix(t, m)
  \/ \E t \in Threads : \/ LfFix(t) \/ Sleep(t) \/ Wake(t) \/ TimeoutRet(t) \/ Interrupt(t)
                        \/ Check(t) \/ MbCheck(t) \/ MbSet(t) \/ EH(t) \/ LfUnfix(t) \/ Unfix(t)
                        \/ FlushWait(t) \/ FlushDone(t)
  \/ (Done /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ pc \in [Threads -> {"idle", "sleep", "wait", "to", "int", "mbto", "mbset", "eh", "hold", "fwait"}]
  /\ mode \in {"no", "read", "write"} /\ fcnt \in 0..10 /\ wex \in BOOLEAN
  /\ qpos \in [Threads -> 0..MaxTk] /\ tk \in 0..MaxTk
  /\ req \in [Threads -> {"none", "read", "write", "nolatch", "flush"}] /\ res \in [Threads -> {"susp", "resumed", "int"}]
  /\ elock \in [Threads -> Threads \cup {"none"}]
  /\ holders \in SUBSET Threads /\ nreq \in [Threads -> 0..MaxReq]
  /\ falseBlock \in BOOLEAN /\ lostGrant \in BOOLEAN /\ badUnlock \in BOOLEAN /\ gaveUp \in [Threads -> BOOLEAN]
  /\ h0 \in BOOLEAN /\ hm \in [Threads -> {"none", "read", "write"}]

\* C1 (JIRA Acceptance Criteria 2; PR body "돌아올 때 표시가 선다 <=> 막힌 reader/writer 가 남아 있다"): with no thread
\* between giving up and its error handling, waiter_exists is set exactly when a blocked reader or writer is queued
WexExact == Transit = {} => (wex <=> Blocked(qpos) # {})

\* C2 (JIRA Acceptance Criteria 1, Description): a READ request on a READ-latched page blocks only behind a blocked
\* reader or writer
NoFalseBlock == ~falseBlock

\* C3 (PR body Implementation, timeout branch; CBRD-27739 second path): a thread granted the latch never returns the
\* timeout error, so no granted latch is left with no holder
NoLostGrant == ~lostGrant

\* C4 (PR body: th_entry_lock released twice, pthread_mutex_destroy EBUSY, clear_resources assert): every release
\* and every wait of a thread entry lock is made by its holder
EntryLockOK == ~badUnlock

\* well-formedness
CountMatch == fcnt = Cardinality(holders)
ModeMatch == (mode = "no") <=> (holders = {})
HoldPc == \A t \in Threads : (t \in holders) <=> (pc[t] = "hold" \/ (pc[t] \in {"wait", "to", "int", "mbto"} /\ res[t] = "resumed"))
QueuedPc == \A t \in Threads : (qpos[t] > 0) => (pc[t] \in {"sleep", "wait", "to", "int", "mbto", "mbset", "eh", "fwait"} /\ t \notin holders)
ReqQueued == \A t \in Threads : qpos[t] > 0 => req[t] \in {"read", "write", "nolatch", "flush"}
FlushOnly == \A t \in Threads : (Modes[t] = {"flush"}) => (t \notin holders /\ (pc[t] = "fwait") = (qpos[t] > 0) /\ pc[t] \in {"idle", "fwait"})
NoLatchGaveUp == \A t \in Threads : (qpos[t] > 0 /\ req[t] = "nolatch") => gaveUp[t]
LockOwn == \A t \in Threads : elock[t] \in {"none", t} /\ (elock[t] = t => pc[t] = "sleep")
TicketBound == \A t \in Threads : qpos[t] <= tk
ResumedOut == \A t \in Threads : res[t] = "resumed" => qpos[t] = 0
\* a blocked READ waiter on a READ-latched page waits behind a blocked writer; the strict form also forbids a flush
\* waiter ahead of it: the case-3 grant loop of the error handling stops at a flush waiter (pre-existing, PR body
\* "flush 대기자 ... develop 과 같고 이 PR 밖", MAP.md H0)
StrandedBy(exempt) ==
  Transit = {} =>
    \A r \in Blocked(qpos) :
      /\ mode # "no"
      /\ (req[r] = "read" /\ mode = "read")
           => \E w \in Threads : qpos[w] > 0 /\ qpos[w] < qpos[r] /\ (req[w] = "write" \/ (exempt /\ req[w] = "flush"))
NoStranded == h0 \/ StrandedBy(FALSE)
NoStrandedStrict == StrandedBy(FALSE)

WaitShape == \A t \in Threads :
  pc[t] \in {"sleep", "wait", "to", "int", "mbto"}
    => \/ (qpos[t] > 0 /\ req[t] \in Modes[t] /\ req[t] \in {"read", "write"} /\ res[t] # "resumed" /\ t \notin holders)
       \/ (qpos[t] = 0 /\ res[t] = "resumed" /\ t \in holders)
SleepLocked == \A t \in Threads : pc[t] = "sleep" => elock[t] = t
IntRes == \A t \in Threads : pc[t] = "int" => res[t] \in {"int", "resumed"}
EhShape == \A t \in Threads : pc[t] = "eh" => (req[t] = "nolatch" /\ t \notin holders)
GaveUpEh == \A t \in Threads : gaveUp[t] <=> pc[t] = "eh"
IdleShape == \A t \in Threads : pc[t] \in {"idle", "hold"} => qpos[t] = 0
\* the merge-base timeout states exist only in its mutant
MbsetShape == \A t \in Threads : pc[t] \notin {"mbto", "mbset"}
ReqShape == \A t \in Threads : req[t] \in {"none", "nolatch"} \cup Modes[t]
FlushShape == \A t \in Threads : Modes[t] = {"flush"} => (req[t] \in {"none", "flush"} /\ (qpos[t] > 0 => req[t] = "flush")
                                                        /\ res[t] = "susp" /\ elock[t] = "none")
NonFlushReq == \A t \in Threads : Modes[t] # {"flush"} => (req[t] # "flush" /\ "flush" \notin Modes[t])
HolderModes == /\ mode = "write" => (Cardinality(holders) = 1 /\ \A u \in holders : hm[u] = "write")
               /\ mode = "read" => \A u \in holders : hm[u] = "read"
DistinctTk == \A a, b \in Threads : (a # b /\ qpos[a] > 0 /\ qpos[b] > 0) => qpos[a] # qpos[b]
NreqShape == \A t \in Threads : pc[t] # "idle" => nreq[t] >= 1
BlockedWex == Blocked(qpos) # {} => wex
WexWeak == wex => (Blocked(qpos) # {} \/ \E t \in Threads : gaveUp[t])
IdleNoBlocked == mode = "no" => Blocked(qpos) = {}
FwaitShape == \A t \in Threads : pc[t] = "fwait" => (Modes[t] = {"flush"} /\ qpos[t] > 0 /\ req[t] = "flush")
QueuedState == \A t \in Threads :
  qpos[t] > 0 => \/ (req[t] \in {"read", "write"} /\ pc[t] \in {"sleep", "wait", "to", "int", "mbto"})
                 \/ (req[t] = "nolatch" /\ pc[t] = "eh")
                 \/ (req[t] = "flush" /\ pc[t] = "fwait")
NoGrantInSleep == \A t \in Threads : t \in holders => pc[t] \in {"hold", "wait", "to", "int", "mbto"}

IndInv ==
  /\ TypeOK
  /\ WexExact
  /\ NoFalseBlock
  /\ NoLostGrant
  /\ EntryLockOK
  /\ CountMatch
  /\ ModeMatch
  /\ HoldPc
  /\ QueuedPc
  /\ ReqQueued
  /\ FlushOnly
  /\ NoLatchGaveUp
  /\ LockOwn
  /\ TicketBound
  /\ ResumedOut
  /\ WaitShape
  /\ SleepLocked
  /\ IntRes
  /\ EhShape
  /\ GaveUpEh
  /\ IdleShape
  /\ MbsetShape
  /\ ReqShape
  /\ FlushShape
  /\ NonFlushReq
  /\ HolderModes
  /\ DistinctTk
  /\ NreqShape
  /\ BlockedWex
  /\ WexWeak
  /\ NoGrantInSleep
  /\ IdleNoBlocked
  /\ FwaitShape
  /\ QueuedState

MainThreads == {"h", "b", "c", "f"}
MainModes == [t \in MainThreads |-> IF t = "b" THEN {"write"} ELSE IF t = "f" THEN {"flush"} ELSE {"read"}]
ScaleThreads == {"h", "b", "c", "d", "f"}
ScaleModes == [t \in ScaleThreads |-> IF t = "b" THEN {"read", "write"} ELSE IF t = "f" THEN {"flush"} ELSE {"read"}]

\* Apalache: the constants of the main cfg
CInit ==
  /\ Threads = {"h", "b", "c", "f"}
  /\ Modes = [t \in {"h", "b", "c", "f"} |-> IF t = "b" THEN {"write"} ELSE IF t = "f" THEN {"flush"} ELSE {"read"}]
  /\ Holders0 = {"h"}
  /\ CanGiveUp = {"b", "c"}
  /\ CanRetry = {"b"}
  /\ MaxReq = 2
  /\ MaxTk = 4
  /\ Mutant = "none"
=============================================================================
