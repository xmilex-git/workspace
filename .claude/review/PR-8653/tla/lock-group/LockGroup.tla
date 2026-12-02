------------------------------ MODULE LockGroup ------------------------------
(* The lock_group entrance of PR 8653 (CBRD-26793) at 802149e07, while a
   parallel section of the transaction is open (lock_group::is_gated ()).
   Threads of one transaction pass lock_group::enter () one at a time (the
   owner); while the owner sleeps for another transaction's lock
   (lock_suspend ()), one guest may come in; a conditional request fails, a
   page-fixed release is handed to the owner, which runs it before it leaves
   (lock_group::leave ()). The transaction may become a deadlock victim or be
   interrupted at any time (abort_reason () != NO_ERROR); the deadlock
   detector then wakes the sleeping owner, and maybe not the guest.

   A thread's lock call is a request record:
     r    "ACQ" (may sleep), "COND" (conditional), "NR" (release, never refused)
     key  the resource the call is about (the owner sleeps on it)
     gk   the guest key the guard passes (lock_group_acquire_guest_key (),
          lock_group_row_release_key ()), or NoKey
     page a permanent page is fixed (pgbuf_has_perm_pages_fixed ())
     rel  "none" or the release type handed over ("row", "class", "transient")
   Key types: "row" and "dir" are LOCK_RESOURCE_INSTANCE, "class", "root"
   (LOCK_RESOURCE_ROOT_CLASS), "mvcc" (LOCK_RESOURCE_TRANSACTION). *)
EXTENDS Naturals, FiniteSets, TLC

CONSTANTS Threads, NoThread, Requests, OwnerSleepTypes, OOMRels, MaxCalls, MaxSleeps, MaxHand, Mutant

\* apalache-type: Threads Set(Str)
\* apalache-type: NoThread Str
\* apalache-type: Requests Set({r: Str, key: {t: Str, id: Str}, gk: {t: Str, id: Str}, page: Bool, rel: Str})
\* apalache-type: OwnerSleepTypes Set(Str)
\* apalache-type: OOMRels Set(Str)
\* apalache-type: MaxCalls Int
\* apalache-type: MaxSleeps Int
\* apalache-type: MaxHand Int
\* apalache-type: Mutant Str

NoKey == [t |-> "none", id |-> ""]
NoReq == [r |-> "none", key |-> NoKey, gk |-> NoKey, page |-> FALSE, rel |-> "none"]

(* the model's resources and lock calls (the trace spec builds its own from each event) *)
KA == [t |-> "row", id |-> "A"]
KB == [t |-> "row", id |-> "B"]
KM == [t |-> "mvcc", id |-> "m"]
KD == [t |-> "dir", id |-> "d"]
KC == [t |-> "class", id |-> "c"]
KR == [t |-> "root", id |-> "root"]
\* @type: (Str, $key, $key, Bool, Str) => $req;
Rq(r, k, gk, page, rel) == [r |-> r, key |-> k, gk |-> gk, page |-> page, rel |-> rel]
ReqMain ==
  { Rq("ACQ", KA, NoKey, FALSE, "none"),  \* a FOR UPDATE row lock of a job worker
    Rq("ACQ", KM, KM, TRUE, "none"),      \* lock_transaction_mvccid () with a page fixed
    Rq("ACQ", KD, KD, TRUE, "none"),      \* a catalog directory OID lock with a page fixed
    Rq("COND", KB, NoKey, TRUE, "none"),  \* heap_get_insert_location_with_lock (): a new slot, page fixed
    Rq("ACQ", KC, KC, TRUE, "none"),      \* lock_scan () IS or INDEX_CARDINALITY () SCH_S with a page fixed
    Rq("NR", KA, KA, TRUE, "row"),        \* a row release with a page fixed
    Rq("NR", KB, KB, FALSE, "row"),       \* a row release
    Rq("NR", KC, NoKey, TRUE, "class") }  \* a class release with a page fixed
(* the owner also waits on the root: a class guest must not take its intention lock there *)
ReqRoot == ReqMain \cup { Rq("ACQ", KR, NoKey, FALSE, "none") }
(* a second handed release, for the order of two *)
ReqOrder == { Rq("ACQ", KA, NoKey, FALSE, "none"), Rq("NR", KC, NoKey, TRUE, "class"), Rq("NR", KB, NoKey, TRUE, "row") }

Mutants == {"none", "pre_change", "guest_awake", "no_wait_guest", "guest_same_key", "guest_held_row",
            "guest_root", "cond_waits", "no_hand", "lifo", "fast_giveback", "no_abort_checks",
            "no_guest_interrupt", "no_recheck_no_presleep"}
ASSUME Assm == /\ NoThread \notin Threads /\ Mutant \in Mutants
               /\ MaxCalls \in Nat /\ MaxSleeps \in Nat /\ MaxHand \in Nat

VARIABLES owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, pc, req, handed, calls, sleeps,
          local, handSeq, runCount, lastRun, hiddenWait, badOrder, guestRanOnOwnerRes, ghostGuest, ghostHandRun,
          ghostCondTimeout, ghostAbortErr

\* apalache-type: owner Str
\* apalache-type: guest Str
\* apalache-type: sleeping Bool
\* apalache-type: blocked Bool
\* apalache-type: waitKey {t: Str, id: Str}
\* apalache-type: heldRow {t: Str, id: Str}
\* apalache-type: pending Set(Int)
\* apalache-type: abort Bool
\* apalache-type: pc Str -> Str
\* apalache-type: req Str -> {r: Str, key: {t: Str, id: Str}, gk: {t: Str, id: Str}, page: Bool, rel: Str}
\* apalache-type: handed Str -> Bool
\* apalache-type: calls Str -> Int
\* apalache-type: sleeps Str -> Int
\* apalache-type: local Str -> Set(Int)
\* apalache-type: handSeq Int
\* apalache-type: runCount Int
\* apalache-type: lastRun Int
\* apalache-type: hiddenWait Bool
\* apalache-type: badOrder Bool
\* apalache-type: guestRanOnOwnerRes Bool
\* apalache-type: ghostGuest Bool
\* apalache-type: ghostHandRun Bool
\* apalache-type: ghostCondTimeout Bool
\* apalache-type: ghostAbortErr Bool

vars == <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, pc, req, handed, calls, sleeps,
          local, handSeq, runCount, lastRun, hiddenWait, badOrder, guestRanOnOwnerRes, ghostGuest, ghostHandRun,
          ghostCondTimeout, ghostAbortErr>>
\* @type: <<Bool, Bool, Bool, Bool, Bool, Bool, Bool>>;
ghosts == <<hiddenWait, badOrder, guestRanOnOwnerRes, ghostGuest, ghostHandRun, ghostCondTimeout, ghostAbortErr>>

\* @typeAlias: key = {t: Str, id: Str};
\* @typeAlias: req = {r: Str, key: $key, gk: $key, page: Bool, rel: Str};
\* @type: $key => Bool;
IsInstance(k) == k.t \in {"row", "dir"}

(* the guest admission of lock_group::enter (): the owner asleep, a guest key, no guest, not the owner's wait
   resource, not the row it holds while waiting on a self-lock, and no class guest while it waits on the root *)
\* @type: $req => Bool;
GuestOK(rq) ==
  /\ sleeping \/ Mutant = "guest_awake"
  /\ rq.gk # NoKey
  /\ guest = NoThread
  /\ rq.gk # waitKey \/ Mutant = "guest_same_key"
  /\ ~IsInstance(rq.gk) \/ rq.gk # heldRow \/ Mutant = "guest_held_row"
  /\ rq.gk.t # "class" \/ waitKey.t # "root" \/ Mutant = "guest_root"

(* lock_pending_release_may_drop (): a transient or class release *)
\* @type: $req => Bool;
MayDrop(rq) == rq.rel \in {"class", "transient"}

(* the debug assert before wait_for_owner () in lock_group::enter (), stated as the safety it stands for: a
   page-fixed thread waits behind a blocked owner only for a catalog updater (a dir OID or MVCCID request,
   lock_is_safe_lock_with_page ()), behind a guest, or behind an owner already awake (blocked only until its
   wait_for_guest () pass sees the guest gone): no wait of it closes a cycle the deadlock detector cannot see *)
\* @type: $req => Bool;
PageWaitOK(rq) ==
  \/ ~rq.page
  \/ rq.gk.t \in {"dir", "mvcc"}
  \/ (rq.gk # NoKey /\ (guest # NoThread \/ ~sleeping))

(* the resources a guest's call may wait on: a class lock also takes its intention lock on the root *)
\* @type: $req => Set($key);
GuestRes(rq) == IF rq.gk.t = "class" THEN {rq.gk, [t |-> "root", id |-> "root"]} ELSE {rq.gk}

OwnerAsleep == owner # NoThread /\ pc[owner] \in {"osleep", "oresumed"}

Init ==
  /\ owner = NoThread /\ guest = NoThread /\ sleeping = FALSE /\ blocked = FALSE
  /\ waitKey = NoKey /\ heldRow = NoKey /\ pending = {} /\ abort = FALSE
  /\ pc = [t \in Threads |-> "idle"] /\ req = [t \in Threads |-> NoReq] /\ handed = [t \in Threads |-> FALSE]
  /\ calls = [t \in Threads |-> 0] /\ sleeps = [t \in Threads |-> 0] /\ local = [t \in Threads |-> {}]
  /\ handSeq = 0 /\ runCount = 0 /\ lastRun = 0
  /\ hiddenWait = FALSE /\ badOrder = FALSE /\ guestRanOnOwnerRes = FALSE
  /\ ghostGuest = FALSE /\ ghostHandRun = FALSE /\ ghostCondTimeout = FALSE /\ ghostAbortErr = FALSE

Goto(t, l) == pc' = [pc EXCEPT ![t] = l]

(* --- a lock call starts: the guard's constructor, lock_group_guard () --- *)
\* @type: (Str, $req) => Bool;
Begin(t, rq) ==
  /\ pc[t] = "idle" /\ calls[t] < MaxCalls
  /\ req' = [req EXCEPT ![t] = rq] /\ calls' = [calls EXCEPT ![t] = @ + 1] /\ sleeps' = [sleeps EXCEPT ![t] = 0]
  /\ Goto(t, IF Mutant = "pre_change" THEN "inside" ELSE "fast")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, handed, local, handSeq,
                 runCount, lastRun, ghosts>>

(* enter (): the fast path's abort test, read with no mutex *)
Fast(t) ==
  /\ pc[t] = "fast"
  /\ Goto(t, IF req[t].r = "NR" \/ ~abort THEN "cas" ELSE "alloc")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps,
                 local, handSeq, runCount, lastRun, ghosts>>

(* try_own (): one CAS from NULL; spin_to_own () only repeats it, so its extra chances are later interleavings *)
CasOk(t) ==
  /\ pc[t] = "cas" /\ owner = NoThread
  /\ owner' = t /\ Goto(t, IF req[t].r = "NR" THEN "inside" ELSE "recheck")
  /\ UNCHANGED <<guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps, local,
                 handSeq, runCount, lastRun, ghosts>>

(* the spin gives up: the owner blocked, taken by another, or 64 reads; a failed CAS changes nothing *)
CasFail(t) ==
  /\ pc[t] = "cas"
  /\ UNCHANGED owner /\ Goto(t, "alloc")
  /\ UNCHANGED <<guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps, local,
                 handSeq, runCount, lastRun, ghosts>>

(* the acquisition checks for an abort again once it owns; give_back () on one *)
Recheck(t) ==
  /\ pc[t] = "recheck"
  /\ IF abort /\ Mutant \notin {"no_abort_checks", "no_recheck_no_presleep"}
       THEN /\ owner' = NoThread /\ Goto(t, "idle") /\ ghostAbortErr' = TRUE
       ELSE /\ UNCHANGED <<owner, ghostAbortErr>> /\ Goto(t, "inside")
  /\ UNCHANGED <<guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps, local,
                 handSeq, runCount, lastRun, hiddenWait, badOrder, guestRanOnOwnerRes, ghostGuest, ghostHandRun,
                 ghostCondTimeout>>

(* the copy of a page-fixed release, malloc'd before the mutex; it may fail where OOMRels allows *)
Alloc(t) ==
  /\ pc[t] = "alloc"
  /\ IF req[t].rel # "none" /\ req[t].page
       THEN \E ok \in IF req[t].rel \in OOMRels THEN BOOLEAN ELSE {TRUE} : handed' = [handed EXCEPT ![t] = ok]
       ELSE handed' = [handed EXCEPT ![t] = FALSE]
  /\ Goto(t, "loop")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, calls, sleeps, local,
                 handSeq, runCount, lastRun, ghosts>>

(* the branch one pass of enter ()'s loop takes, in the code's order *)
LoopOutcome(t) ==
  LET rq == req[t] IN
  IF rq.r # "NR" /\ abort /\ Mutant # "no_abort_checks" THEN "abort"
  ELSE IF owner = NoThread THEN "own"
  ELSE IF GuestOK(rq) THEN "guest"
  ELSE IF blocked /\ rq.r = "COND" /\ Mutant # "cond_waits" THEN "timeout"
  ELSE IF blocked /\ handed[t] /\ Mutant # "no_hand" THEN "hand"
  ELSE IF blocked /\ rq.rel # "none" /\ MayDrop(rq) /\ rq.page /\ Mutant # "no_hand" THEN "drop"
  ELSE "wait"

(* one pass of enter ()'s loop, under m_mutex; wait_for_owner ()'s re-read of m_owner is folded in: a NULL
   owner it finds leads to the next pass, the same as this pass's try_own () *)
Loop(t) ==
  /\ pc[t] = "loop"
  /\ LET out == LoopOutcome(t) IN
     /\ owner' = IF out = "own" THEN t ELSE owner
     /\ guest' = IF out = "guest" THEN t ELSE guest
     /\ ghostGuest' = (ghostGuest \/ out = "guest")
     /\ ghostCondTimeout' = (ghostCondTimeout \/ out = "timeout")
     /\ ghostAbortErr' = (ghostAbortErr \/ out = "abort")
     /\ handSeq' = IF out = "hand" THEN handSeq + 1 ELSE handSeq
     /\ pending' = IF out = "hand" THEN pending \cup {handSeq + 1} ELSE pending
     /\ hiddenWait' = (hiddenWait \/ (out = "wait" /\ blocked /\ ~PageWaitOK(req[t])))
     /\ Goto(t, CASE out = "own" -> "inside" [] out = "guest" -> "ginside" [] out = "wait" -> "twait"
                  [] OTHER -> "idle")
  /\ UNCHANGED <<sleeping, blocked, waitKey, heldRow, abort, req, handed, calls, sleeps, local, runCount, lastRun,
                 badOrder, guestRanOnOwnerRes, ghostHandRun>>

(* timed_wait (): at most 10 ms, so it ends whether or not a broadcast comes *)
TWake(t) ==
  /\ pc[t] = "twait"
  /\ Goto(t, "loop")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps,
                 local, handSeq, runCount, lastRun, ghosts>>

(* --- the owner inside: its lock call either ends or sleeps for another transaction (lock_suspend ()) --- *)
OwnerDone(t) ==
  /\ pc[t] = "inside"
  /\ Goto(t, IF Mutant = "pre_change" THEN "idle" ELSE "oexit")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps,
                 local, handSeq, runCount, lastRun, ghosts>>

(* lock_suspend_internal (): with the thread entry locked, the section's abort test, then owner_sleeps () and
   the sleep; the detector's resume takes the thread entry lock, so it comes after the sleep. On the abort it
   returns, and lock_suspend () still waits for a guest (none: one comes in only while the owner sleeps).
   k: the resource, h: the row held while waiting on a self-lock (deferred_wake.held_row) *)
\* @type: (Str, $key, $key) => Bool;
OwnerSleepK(t, k, h) ==
  /\ pc[t] = "inside" /\ Mutant # "pre_change" /\ owner = t
  /\ req[t].r = "ACQ" /\ k.t \in OwnerSleepTypes /\ sleeps[t] < MaxSleeps
  /\ sleeps' = [sleeps EXCEPT ![t] = @ + 1]
  /\ IF abort /\ Mutant \notin {"no_abort_checks", "no_recheck_no_presleep"}
       THEN /\ Goto(t, "owaitg") /\ ghostAbortErr' = TRUE
            /\ UNCHANGED <<sleeping, blocked, waitKey, heldRow>>
       ELSE /\ sleeping' = TRUE /\ blocked' = TRUE /\ waitKey' = k /\ heldRow' = h
            /\ Goto(t, "osleep") /\ UNCHANGED ghostAbortErr
  /\ UNCHANGED <<owner, guest, pending, abort, req, handed, calls, local, handSeq, runCount, lastRun, hiddenWait,
                 badOrder, guestRanOnOwnerRes, ghostGuest, ghostHandRun, ghostCondTimeout>>

\* @type: $key => Set($key);
HeldChoices(k) == IF k.t = "mvcc" THEN {NoKey} \cup {rq.key : rq \in {x \in Requests : x.key.t = "row"}} ELSE {NoKey}
OwnerSleep(t) == \E h \in HeldChoices(req[t].key) : OwnerSleepK(t, req[t].key, h)

(* environment: the other transaction grants or the wait times out (lock_resume ()); unfair *)
OwnerResume(t) ==
  /\ pc[t] = "osleep"
  /\ Goto(t, "oresumed")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps,
                 local, handSeq, runCount, lastRun, ghosts>>

(* lock_group::wakes (): no guest is let in from now; still blocked while a guest is inside *)
OwnerWakes(t) ==
  /\ pc[t] = "oresumed"
  /\ sleeping' = FALSE /\ blocked' = (guest # NoThread)
  /\ Goto(t, IF Mutant = "no_wait_guest" THEN "inside" ELSE "owaitg")
  /\ UNCHANGED <<owner, guest, waitKey, heldRow, pending, abort, req, handed, calls, sleeps, local, handSeq,
                 runCount, lastRun, ghosts>>

(* lock_group::wait_for_guest (): one pass of wait_guest_locked () under m_mutex; on an abort it ends the guest's
   lock wait (lock_interrupt_lockwait ()), then waits at most 10 ms *)
OwnerWaitGuest(t) ==
  /\ pc[t] = "owaitg"
  /\ IF guest = NoThread
       THEN /\ blocked' = FALSE /\ Goto(t, IF abort THEN "oexit" ELSE "inside")
       ELSE /\ UNCHANGED blocked
            /\ IF abort /\ pc[guest] = "gsleep" /\ Mutant # "no_guest_interrupt"
                 THEN pc' = [pc EXCEPT ![guest] = "gresumed"]
                 ELSE UNCHANGED pc
  /\ UNCHANGED <<owner, guest, sleeping, waitKey, heldRow, pending, abort, req, handed, calls, sleeps, local,
                 handSeq, runCount, lastRun, ghosts>>

(* lock_group::exit () of the owner: give_back () with no mutex when nothing was handed, else leave () *)
OwnerExit(t) ==
  /\ pc[t] = "oexit"
  /\ IF pending = {} \/ Mutant = "fast_giveback"
       THEN /\ owner' = NoThread /\ Goto(t, "idle")
       ELSE /\ UNCHANGED owner /\ Goto(t, "leave")
  /\ UNCHANGED <<guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps, local,
                 handSeq, runCount, lastRun, ghosts>>

(* leave (): under m_mutex, takes the handed releases, or clears the owner when none is left *)
Leave(t) ==
  /\ pc[t] = "leave"
  /\ IF pending = {}
       THEN /\ owner' = NoThread /\ Goto(t, "idle") /\ UNCHANGED <<pending, local>>
       ELSE /\ local' = [local EXCEPT ![t] = pending] /\ pending' = {} /\ Goto(t, "run") /\ UNCHANGED owner
  /\ UNCHANGED <<guest, sleeping, blocked, waitKey, heldRow, abort, req, handed, calls, sleeps, handSeq, runCount,
                 lastRun, ghosts>>

(* leave () runs each taken release as the owner, in the order handed (the list reversed) *)
RunRelease(t) ==
  /\ pc[t] = "run" /\ local[t] # {}
  /\ LET pick == IF Mutant = "lifo" THEN CHOOSE s \in local[t] : \A o \in local[t] : s >= o
                 ELSE CHOOSE s \in local[t] : \A o \in local[t] : s <= o
         rest == local[t] \ {pick}
     IN /\ local' = [local EXCEPT ![t] = rest]
        /\ badOrder' = (badOrder \/ pick < lastRun)
        /\ lastRun' = pick
        /\ Goto(t, IF rest = {} THEN "leave" ELSE "run")
  /\ runCount' = runCount + 1 /\ ghostHandRun' = TRUE
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps,
                 handSeq, hiddenWait, guestRanOnOwnerRes, ghostGuest, ghostCondTimeout, ghostAbortErr>>

(* --- the guest: its call, which may sleep for another transaction; the guest's lock_suspend_internal () tests
   the abort first, with its thread entry locked --- *)
GuestTouch == \E g \in Threads : guest = g /\ OwnerAsleep
                                  /\ (waitKey \in GuestRes(req[g]) \/ (IsInstance(req[g].gk) /\ req[g].gk = heldRow))
GuestSleep(t) ==
  /\ pc[t] = "ginside" /\ req[t].r = "ACQ" /\ sleeps[t] < MaxSleeps
  /\ sleeps' = [sleeps EXCEPT ![t] = @ + 1]
  /\ guestRanOnOwnerRes' = (guestRanOnOwnerRes \/ GuestTouch)
  /\ Goto(t, IF abort THEN "gexit" ELSE "gsleep")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, local,
                 handSeq, runCount, lastRun, hiddenWait, badOrder, ghostGuest, ghostHandRun, ghostCondTimeout,
                 ghostAbortErr>>

GuestNoSleep(t) ==
  /\ pc[t] = "ginside"
  /\ guestRanOnOwnerRes' = (guestRanOnOwnerRes \/ GuestTouch)
  /\ Goto(t, "gexit") /\ UNCHANGED sleeps
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, local,
                 handSeq, runCount, lastRun, hiddenWait, badOrder, ghostGuest, ghostHandRun, ghostCondTimeout,
                 ghostAbortErr>>

(* environment: the catalog updater the guest waits for ends, or its wait times out; unfair *)
GuestResume(t) ==
  /\ pc[t] = "gsleep"
  /\ Goto(t, "gresumed")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps,
                 local, handSeq, runCount, lastRun, ghosts>>

(* lock_group::wakes () of the guest: back in its lock call, which may sleep again *)
GuestWake(t) ==
  /\ pc[t] = "gresumed"
  /\ Goto(t, "ginside")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps,
                 local, handSeq, runCount, lastRun, ghosts>>

(* guest_leave () *)
GuestExit(t) ==
  /\ pc[t] = "gexit"
  /\ guest' = NoThread /\ Goto(t, "idle")
  /\ UNCHANGED <<owner, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps, local,
                 handSeq, runCount, lastRun, ghosts>>

(* environment: the deadlock detector picks the transaction as a victim (or an interrupt, a deferred abort); it
   resumes the waiters it read before marking the victim: the sleeping owner, and the guest only if read *)
Abort ==
  /\ ~abort
  /\ abort' = TRUE
  /\ \E wakeGuest \in BOOLEAN :
       pc' = [t \in Threads |-> IF pc[t] = "osleep" THEN "oresumed"
                                ELSE IF pc[t] = "gsleep" /\ wakeGuest THEN "gresumed" ELSE pc[t]]
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, req, handed, calls, sleeps, local,
                 handSeq, runCount, lastRun, ghosts>>

Done(t) ==
  /\ pc[t] = "idle" /\ calls[t] = MaxCalls
  /\ Goto(t, "done")
  /\ UNCHANGED <<owner, guest, sleeping, blocked, waitKey, heldRow, pending, abort, req, handed, calls, sleeps,
                 local, handSeq, runCount, lastRun, ghosts>>

AllDone == \A t \in Threads : pc[t] = "done"
Terminated == AllDone /\ UNCHANGED vars

ThreadStep(t) ==
  \/ \E rq \in Requests : Begin(t, rq)
  \/ Fast(t) \/ CasOk(t) \/ CasFail(t) \/ Recheck(t) \/ Alloc(t) \/ Loop(t) \/ TWake(t)
  \/ OwnerDone(t) \/ OwnerSleep(t) \/ OwnerWakes(t) \/ OwnerWaitGuest(t) \/ OwnerExit(t) \/ Leave(t)
  \/ RunRelease(t) \/ GuestSleep(t) \/ GuestNoSleep(t) \/ GuestWake(t) \/ GuestExit(t) \/ Done(t)

EnvStep == Abort \/ \E t \in Threads : OwnerResume(t) \/ GuestResume(t)

Next == (\E t \in Threads : ThreadStep(t)) \/ EnvStep \/ Terminated

(* thread steps are weakly fair; the environment is not: another transaction may hold a lock for good *)
Spec == Init /\ [][Next]_vars /\ \A t \in Threads : WF_vars(ThreadStep(t))

(* ---------------- properties ---------------- *)
OwnerPcs == {"recheck", "inside", "osleep", "oresumed", "owaitg", "oexit", "leave", "run"}
Writing(t) == (pc[t] \in {"inside", "run"}) \/ (pc[t] = "ginside")

PCs == {"idle", "fast", "cas", "recheck", "alloc", "loop", "twait", "inside", "osleep", "oresumed", "owaitg", "oexit",
        "leave", "run", "ginside", "gsleep", "gresumed", "gexit", "done"}
AllKeys == {NoKey} \cup {rq.key : rq \in Requests} \cup {rq.gk : rq \in Requests}
(* in the form Apalache reads as a choice of every variable (the inductive check starts from it) *)
TypeOK ==
  /\ owner \in Threads \cup {NoThread} /\ guest \in Threads \cup {NoThread}
  /\ sleeping \in BOOLEAN /\ blocked \in BOOLEAN /\ abort \in BOOLEAN
  /\ waitKey \in AllKeys /\ heldRow \in AllKeys
  /\ pending \in SUBSET (1..MaxHand)
  /\ pc \in [Threads -> PCs]
  /\ req \in [Threads -> Requests \cup {NoReq}]
  /\ handed \in [Threads -> BOOLEAN]
  /\ calls \in [Threads -> 0..MaxCalls]
  /\ sleeps \in [Threads -> 0..MaxSleeps]
  /\ local \in [Threads -> SUBSET (1..MaxHand)]
  /\ handSeq \in 0..MaxHand /\ runCount \in 0..MaxHand /\ lastRun \in 0..MaxHand
  /\ hiddenWait \in BOOLEAN /\ badOrder \in BOOLEAN /\ guestRanOnOwnerRes \in BOOLEAN
  /\ ghostGuest \in BOOLEAN /\ ghostHandRun \in BOOLEAN /\ ghostCondTimeout \in BOOLEAN /\ ghostAbortErr \in BOOLEAN

(* C1: while a section is open, one thread of the transaction writes its lock state at a time *)
SingleWriter == \A t1, t2 \in Threads : (Writing(t1) /\ Writing(t2)) => t1 = t2
(* C2: a guest never takes, or waits on, the resource the sleeping owner waits for or the row it holds *)
GuestOffOwnerResource == ~guestRanOnOwnerRes
(* C3: a page-fixed thread waits behind an owner blocked in another transaction's lock wait only where the
   deadlock detector's assumption holds (a catalog updater's lock, or behind a guest) *)
NoHiddenPageWait == ~hiddenWait
(* C4: a handed release is run before the entrance is free, and in the order handed *)
PendingDrained == owner = NoThread => pending = {}
HandedRunInOrder == ~badOrder
NoLostRelease == AllDone => runCount = handSeq
(* C5: once the transaction is to abort, every thread of it leaves the entrance and its calls end *)
AbortEndsCalls == [](abort => <>AllDone)

(* the roles stay consistent *)
RolesOK ==
  /\ owner # NoThread => pc[owner] \in OwnerPcs \cup (IF Mutant = "pre_change" THEN {} ELSE {})
  /\ guest # NoThread => pc[guest] \in {"ginside", "gsleep", "gresumed", "gexit"}
  /\ \A t \in Threads : pc[t] \in OwnerPcs => owner = t \/ Mutant = "pre_change"
  /\ \A t \in Threads : pc[t] \in {"ginside", "gsleep", "gresumed", "gexit"} => guest = t
  /\ guest # NoThread => owner # NoThread
  /\ sleeping => (owner # NoThread /\ pc[owner] \in {"osleep", "oresumed"})
  /\ (owner # NoThread /\ pc[owner] \in {"osleep", "oresumed"}) => sleeping /\ blocked
  /\ (guest # NoThread /\ owner # NoThread /\ pc[owner] \in {"inside", "oexit", "leave", "run"}) => FALSE
  /\ pending # {} => blocked \/ (owner # NoThread /\ pc[owner] \in {"owaitg", "inside", "oexit", "leave"})
  /\ handSeq <= MaxHand

RowKeys == {rq.key : rq \in {x \in Requests : x.key.t = "row"}}
OwnerOf(t) == owner = t
Asleep == owner # NoThread /\ pc[owner] \in {"osleep", "oresumed"}

WfReq ==
  \A t \in Threads :
    /\ (pc[t] \notin {"idle", "done"}) => (req[t] \in Requests /\ calls[t] >= 1)
    /\ pc[t] = "done" => calls[t] = MaxCalls
    /\ pc[t] \in {"recheck", "osleep", "oresumed"} => req[t].r # "NR"
    /\ pc[t] \in {"osleep", "oresumed", "owaitg"} => (req[t].r = "ACQ" /\ sleeps[t] >= 1)
    /\ pc[t] \in {"gsleep", "gresumed"} => (req[t].r = "ACQ" /\ sleeps[t] >= 1)
    /\ pc[t] \in {"ginside", "gsleep", "gresumed", "gexit"} => req[t].gk # NoKey
WfRoles ==
  /\ \A t \in Threads : (pc[t] \in OwnerPcs) <=> (owner = t)
  /\ \A t \in Threads : (pc[t] \in {"ginside", "gsleep", "gresumed", "gexit"}) <=> (guest = t)
  /\ owner # NoThread => guest # owner
WfSleep ==
  /\ sleeping <=> Asleep
  /\ Asleep => (blocked /\ waitKey # NoKey /\ waitKey = req[owner].key /\ waitKey.t \in OwnerSleepTypes)
  /\ blocked => (Asleep \/ (owner # NoThread /\ pc[owner] = "owaitg"))
  /\ guest # NoThread => (blocked /\ owner # NoThread /\ pc[owner] \in {"osleep", "oresumed", "owaitg"})
  /\ heldRow \in {NoKey} \cup RowKeys
  /\ (Asleep /\ heldRow # NoKey) => waitKey.t = "mvcc"
  /\ (guest # NoThread /\ Asleep) =>
        (/\ req[guest].gk # waitKey
         /\ (IsInstance(req[guest].gk) => req[guest].gk # heldRow)
         /\ (req[guest].gk.t = "class" => waitKey.t # "root"))
WfHand ==
  /\ \A x \in pending : x > lastRun /\ x <= handSeq
  /\ \A t \in Threads : \A x \in local[t] : x > lastRun /\ x <= handSeq
  /\ \A t \in Threads : (local[t] # {}) <=> (pc[t] = "run")
  /\ \A t \in Threads : local[t] \cap pending = {}
  /\ pending # {} => (owner # NoThread /\ pc[owner] \in {"osleep", "oresumed", "owaitg", "inside", "oexit", "leave"})
  /\ (pending # {} /\ pc[owner] \in {"inside", "oexit", "leave"}) => ~blocked
  /\ lastRun <= handSeq /\ runCount <= handSeq
  /\ runCount + Cardinality(pending) + Cardinality(IF owner # NoThread THEN local[owner] ELSE {}) = handSeq
  /\ (runCount = 0) <=> (lastRun = 0)
  /\ runCount = lastRun
  /\ handSeq + Cardinality({t \in Threads : pc[t] \in {"fast", "cas", "alloc", "loop", "twait", "recheck", "inside",
                                                          "osleep", "oresumed", "owaitg", "oexit", "leave", "run",
                                                          "ginside", "gsleep", "gresumed", "gexit"}})
       <= (LET c1 == calls IN Cardinality({<<t, n>> \in Threads \X (1..MaxCalls) : n <= c1[t]}))
  /\ \A t \in Threads : (pc[t] = "loop" /\ handed[t]) => req[t].rel # "none"
  /\ \A t \in Threads : (pc[t] \in {"loop", "twait"} /\ req[t].rel # "none" /\ req[t].page /\ req[t].rel \notin OOMRels)
                         => handed[t]
  /\ \A t \in Threads : (pc[t] \in {"loop", "twait"} /\ ~(req[t].rel # "none" /\ req[t].page)) => ~handed[t]
  /\ \A t \in Threads : pc[t] \in {"fast", "cas", "alloc", "loop", "twait", "recheck"} => sleeps[t] = 0
  /\ \A t \in Threads : pc[t] \in {"fast", "cas", "alloc", "loop", "twait"} => (owner # t /\ guest # t)

IndInv ==
  /\ TypeOK
  /\ WfReq
  /\ WfRoles
  /\ WfSleep
  /\ WfHand
  /\ RolesOK
  /\ SingleWriter
  /\ GuestOffOwnerResource
  /\ NoHiddenPageWait
  /\ PendingDrained
  /\ HandedRunInOrder

CInit ==
  /\ Threads = {"t1", "t2", "t3"} /\ NoThread = "none" /\ Requests = ReqMain
  /\ OwnerSleepTypes = {"row", "mvcc", "dir"} /\ OOMRels = {"class", "transient"} /\ Mutant = "none"
  /\ MaxCalls = 2 /\ MaxSleeps = 1 /\ MaxHand = 6

(* the threads are interchangeable: every thread may make every request *)
ThreadPerms == Permutations(Threads)

(* witnesses *)
NotGuestAdmitted == ~ghostGuest
NotHandedRun == ~ghostHandRun
NotCondTimeout == ~ghostCondTimeout
NotAbortError == ~ghostAbortErr
=============================================================================
