----------------------------- MODULE SlotLend -----------------------------
(* A session thread of the CAS fold takes a concurrency slot of the request worker pool for its outermost
   in-process request (enter_server .. exit_server), as the task of a request off the wire does. One core's
   slot pool, the sessions that share it, the slot daemon (it takes the slot of a thread that waits long for a
   lock, adds a stall slot when a request waits, removes it when the pool is idle) and one lock that a session
   holds between two requests, so that the holder needs a slot to release it.

   A granted lock waiter whose slot was taken does not wait for one: it takes a free slot, or the pool makes a
   temporary one, destroyed at its release (CBRD-28867: waiting, it would hold up every other waiter of the lock).
   A wait on another module's condition variable (thread_slot_wait_begin/end) leaves its slot to the daemon in
   the same way, and a wait for the PL server (thread_slot_remote_wait_begin/end, CBRD-28618) leaves it only
   while a thread waits for a slot; both take one back by waiting in the queue of threads that take a slot back
   (ExtWait, ExtEnd).

   The two wait queues are bags: which waiter a release picks is left open, which covers the FIFO order of the
   code for every safety property. A slot handed to a waiter travels in "fly" between the release that popped
   the waiter (core mutex) and the give (the waiter's entry lock). *)
EXTENDS Naturals, FiniteSets

CONSTANTS Sessions, Slots, MaxStall, MaxTx, MaxFault, Sleepers, PlainOn, ExtOn, Mutant
ASSUME Assm == /\ Slots \in 1..2 /\ MaxStall \in 0..2 /\ MaxTx \in 0..2 /\ MaxFault \in 0..2
               /\ Sleepers \subseteq Sessions /\ PlainOn \in BOOLEAN /\ ExtOn \in BOOLEAN
               /\ Mutant \in {"none", "no_steal", "no_register", "enter_no_wait", "steal_running",
                              "leave_no_release", "no_expand_request", "give_unchecked",
                              "resume_no_reacquire", "never_aged",
                              "intr_resumed", "owner_waits"}
\* apalache-type: Sessions Set(Str)
\* apalache-type: Slots Int
\* apalache-type: MaxStall Int
\* apalache-type: MaxTx Int
\* apalache-type: MaxFault Int
\* apalache-type: Sleepers Set(Str)
\* apalache-type: PlainOn Bool
\* apalache-type: ExtOn Bool
\* apalache-type: Mutant Str
\* apalache-type: pc Str -> Str
\* apalache-type: has Str -> Bool
\* apalache-type: mine Str -> Bool
\* apalache-type: rs Str -> Str
\* apalache-type: wflag Str -> Bool
\* apalache-type: held0 Str -> Bool
\* apalache-type: lres Str -> Str
\* apalache-type: lost Str -> Bool
\* apalache-type: fin Str -> Bool
\* apalache-type: left Str -> Int
\* apalache-type: wq Str -> Int
\* apalache-type: rq Str -> Int
\* apalache-type: fly Set(<<Str, Int>>)
\* apalache-type: avail Int
\* apalache-type: hand Int
\* apalache-type: total Int
\* apalache-type: stall Int
\* apalache-type: reg Set(Str)
\* apalache-type: snap Set(Str)
\* apalache-type: owner Str
\* apalache-type: faults Int
\* apalache-type: grown Bool
\* apalache-type: passed Bool
\* apalache-type: aged Str -> Bool
\* apalache-type: poke Set(<<Str, Int>>)
\* apalache-type: requeued Bool
\* apalache-type: temp Bool
\* apalache-type: ownerWaited Bool

VARIABLES pc,      \* where the session's thread is
  has,             \* thread entry m_slot is set
  mine,            \* the slot is in leave_request's local between the entry lock and the core mutex
  rs,              \* resume_status of a slot wait: none, susp, resumed, intr
  wflag,           \* the held slot is marked as waiting (start_waiting): the daemon may take it
  held0,           \* the lock wait began with a slot (thread_prepare_suspension's holder)
  lres,            \* the lock wait: none, wait, granted, denied (the lock manager gave up), timeout (the wait itself was cut)
  lost,            \* ghost: this request lost its slot to an interrupt or a timeout
  fin,             \* the request's work is done
  left,            \* transactions the session still runs
  wq,              \* m_wait_queue: entries that take a slot back after a wait
  rq,              \* m_request_wait_queue: entries that wait to start a request
  fly,             \* slots between the pop of a waiter and the give
  avail,           \* m_available_slots
  hand,            \* slots a releaser or the daemon carries between two lock sections
  total,           \* m_slot_count
  stall,           \* m_stall_slot_count
  reg,             \* m_request_entries
  snap,            \* the daemon's copy of m_request_entries
  owner,           \* the lock's holder
  faults,          \* interrupts and lock timeouts left
  grown,           \* ghost: a stall slot was added
  passed,          \* ghost: a give found its waiter gone and passed the slot on
  aged,            \* the request has waited for a slot longer than the handoff age
  poke,            \* wakes without a slot between the pop of a young waiter and the wake
  requeued,        \* ghost: a woken waiter found the slot taken and queued again
  temp,            \* ghost: a granted lock waiter took a temporary slot
  ownerWaited      \* ghost: a granted lock waiter waited for a slot

vars == <<pc, has, mine, rs, wflag, held0, lres, lost, fin, left, wq, rq, fly, avail, hand, total, stall, reg,
          snap, owner, faults, grown, passed, aged, poke, requeued, temp, ownerWaited>>

NoOwner == "none"
QMax == 1 + MaxFault
Small == 0..8                               \* every counter of the model stays in it (Assm)
Tokens == {k \in 1..3 : k <= QMax}
SlotWaits == {"reqwait", "resumewait"}
ExtWaits == {"extwait", "remotewait"}
\* slot_demand > 0: a thread waits for a slot (the model has no queued task)
Demand == \E r \in Sessions : rq[r] > 0 \/ wq[r] > 0
Holders == {s \in Sessions : has[s] \/ mine[s]}
Target == Slots + stall

Init ==
  /\ pc = [s \in Sessions |-> "idle"]
  /\ has = [s \in Sessions |-> FALSE]
  /\ mine = [s \in Sessions |-> FALSE]
  /\ rs = [s \in Sessions |-> "none"]
  /\ wflag = [s \in Sessions |-> FALSE]
  /\ held0 = [s \in Sessions |-> FALSE]
  /\ lres = [s \in Sessions |-> "none"]
  /\ lost = [s \in Sessions |-> FALSE]
  /\ fin = [s \in Sessions |-> FALSE]
  /\ left = [s \in Sessions |-> MaxTx]
  /\ wq = [s \in Sessions |-> 0]
  /\ rq = [s \in Sessions |-> 0]
  /\ fly = {}
  /\ avail = Slots
  /\ hand = 0
  /\ total = Slots
  /\ stall = 0
  /\ reg = {}
  /\ snap = {}
  /\ owner = NoOwner
  /\ faults = MaxFault
  /\ grown = FALSE
  /\ passed = FALSE
  /\ aged = [s \in Sessions |-> FALSE]
  /\ poke = {}
  /\ requeued = FALSE
  /\ temp = FALSE
  /\ ownerWaited = FALSE

(* release_slot under the core mutex: a slot over the target is destroyed, else the slot goes to a waiter that
   takes a slot back, else to a waiter that starts a request, else into the pool. A request waiter
   younger than the handoff age is only woken: the slot goes into the pool, where a thread that enters meanwhile
   may take it first (a slot the pool adds for a waiter is handed to it: Expand). The queue's head is its oldest entry, so an aged waiter is served before a young one.
   q1/q2 are the queues after the caller's own changes. *)
Direct(r) == aged[r] /\ Mutant # "never_aged"
Rel(q1, q2, av, tot) ==
  IF tot > Target
    \* dead-ok: `Rel`'s destroy of a slot over the target: the target drops with no free slot only by a runtime change of `max_reques...
    THEN /\ total' = tot - 1 /\ avail' = av /\ wq' = q1 /\ rq' = q2 /\ fly' = fly /\ poke' = poke
    ELSE /\ total' = tot
         /\ IF \E w \in Sessions : q1[w] > 0
              THEN \E w \in Sessions, k \in Tokens :
                     /\ q1[w] > 0 /\ <<w, k>> \notin fly
                     \* dead-ok: `Rel` as `WakeIntr` calls it for a slot left in the pool: it never meets a thread that takes its slot back (`Rel` ser...
                     /\ wq' = [q1 EXCEPT ![w] = @ - 1] /\ rq' = q2
                     /\ fly' = fly \cup {<<w, k>>} /\ avail' = av /\ poke' = poke
              ELSE IF \E r \in Sessions : q2[r] > 0
                THEN \E r \in Sessions, k \in Tokens :
                       /\ q2[r] > 0
                       /\ (\E a \in Sessions : q2[a] > 0 /\ aged[a]) => aged[r]
                       \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
                       /\ rq' = [q2 EXCEPT ![r] = @ - 1] /\ wq' = q1
                       /\ IF Direct(r)
                            THEN /\ <<r, k>> \notin fly
                                 \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
                                 /\ fly' = fly \cup {<<r, k>>} /\ avail' = av /\ poke' = poke
                            ELSE /\ <<r, k>> \notin poke
                                 \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
                                 /\ poke' = poke \cup {<<r, k>>} /\ avail' = av + 1 /\ fly' = fly
                ELSE /\ avail' = av + 1 /\ wq' = q1 /\ rq' = q2 /\ fly' = fly /\ poke' = poke

\* dead-ok: `WakeLock` running on without a slot, and `NoRel` as that branch calls it: `mutant-resume-no-reacquire` only
NoRel == UNCHANGED <<wq, rq, fly, avail, total, poke>>

(* enter_request: the entry lock, then one core mutex section that registers the thread and takes a free slot
   or queues the thread. *)
Enter(s) ==
  /\ UNCHANGED <<temp, ownerWaited>>
  /\ aged' = [aged EXCEPT ![s] = FALSE] /\ UNCHANGED <<poke, requeued>>
  /\ pc[s] = "idle" /\ left[s] > 0
  /\ reg' = IF Mutant = "no_register" THEN reg ELSE reg \cup {s}
  /\ fin' = [fin EXCEPT ![s] = FALSE]
  /\ lost' = [lost EXCEPT ![s] = FALSE]
  /\ IF avail > 0
       THEN /\ avail' = avail - 1 /\ has' = [has EXCEPT ![s] = TRUE]
            /\ pc' = [pc EXCEPT ![s] = "run"]
            /\ UNCHANGED <<rq, rs>>
       ELSE IF Mutant = "enter_no_wait"
         \* dead-ok: `Enter` running without a slot: `mutant-enter-no-wait` only
         THEN /\ pc' = [pc EXCEPT ![s] = "run"] /\ UNCHANGED <<avail, has, rq, rs>>
         ELSE /\ rq[s] < QMax
              /\ rq' = [rq EXCEPT ![s] = @ + 1] /\ rs' = [rs EXCEPT ![s] = "susp"]
              /\ pc' = [pc EXCEPT ![s] = "reqwait"] /\ UNCHANGED <<avail, has>>
  /\ UNCHANGED <<mine, wflag, held0, lres, left, wq, fly, hand, total, stall, snap, owner, faults, grown, passed>>

(* the waiter returns from pthread_cond_wait holding its entry lock *)
WakeGiven(s) ==
  /\ UNCHANGED <<temp, ownerWaited>>
  /\ aged' = [aged EXCEPT ![s] = FALSE] /\ UNCHANGED <<poke, requeued>>
  /\ pc[s] \in SlotWaits /\ rs[s] = "resumed"
  /\ pc' = [pc EXCEPT ![s] = "run"] /\ rs' = [rs EXCEPT ![s] = "none"]
  /\ UNCHANGED <<has, mine, wflag, held0, lres, lost, fin, left, wq, rq, fly, avail, hand, total, stall, reg,
                 snap, owner, faults, grown, passed>>

(* woken without a slot: one core mutex section takes a free slot, or queues the thread again in its place *)
WakeRetry(s) ==
  /\ UNCHANGED <<temp, ownerWaited>>
  /\ pc[s] \in SlotWaits /\ rs[s] = "retry"
  /\ IF avail > 0
       THEN /\ avail' = avail - 1 /\ has' = [has EXCEPT ![s] = TRUE]
            /\ pc' = [pc EXCEPT ![s] = "run"] /\ rs' = [rs EXCEPT ![s] = "none"]
            /\ aged' = [aged EXCEPT ![s] = FALSE]
            /\ UNCHANGED <<wq, rq, requeued>>
       ELSE /\ rs' = [rs EXCEPT ![s] = "susp"] /\ requeued' = TRUE /\ aged' = aged
            /\ IF pc[s] = "reqwait"
                 THEN /\ rq[s] < QMax /\ rq' = [rq EXCEPT ![s] = @ + 1] /\ wq' = wq
                 \* dead-ok: `WakeRetry` putting back a thread that takes its slot back after a lock: a wake without a slot reaches that wait only...
                 ELSE /\ wq[s] < QMax /\ wq' = [wq EXCEPT ![s] = @ + 1] /\ rq' = rq
            /\ UNCHANGED <<pc, has, avail>>
  /\ UNCHANGED <<mine, wflag, held0, lres, lost, fin, left, fly, hand, total, stall, reg, snap, owner, faults,
                 grown, passed, poke>>

(* the wake of release_slot for a young waiter, under the waiter's entry lock; a waiter that is gone leaves the
   slot to the next one (the loop takes it back from the pool if it is still there) *)
Poke(w, k) ==
  /\ UNCHANGED <<temp, ownerWaited>>
  /\ <<w, k>> \in poke
  /\ poke' = poke \ {<<w, k>>}
  /\ IF rs[w] = "susp"
       THEN /\ rs' = [rs EXCEPT ![w] = "retry"] /\ UNCHANGED <<avail, hand>>
       \* dead-ok: `Poke`'s branch for a waiter that is gone: needs a fault (`MaxFault = 0` in the liveness cfgs of C5, C6, C7); fires i...
       ELSE /\ rs' = rs
            /\ IF avail > 0 THEN /\ avail' = avail - 1 /\ hand' = hand + 1 ELSE UNCHANGED <<avail, hand>>
  /\ UNCHANGED <<pc, has, mine, wflag, held0, lres, lost, fin, left, wq, rq, fly, total, stall, reg, snap, owner,
                 faults, grown, passed, aged, requeued>>

(* time passes: the request has waited longer than the handoff age *)
Age(s) ==
  /\ UNCHANGED <<temp, ownerWaited>>
  /\ pc[s] = "reqwait" /\ ~aged[s]
  /\ aged' = [aged EXCEPT ![s] = TRUE]
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lres, lost, fin, left, wq, rq, fly, avail, hand, total, stall,
                 reg, snap, owner, faults, grown, passed, poke, requeued>>

(* interrupted: under the core mutex the thread gives back a slot it was handed, or leaves the queue *)
WakeIntr(s) ==
  \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
  /\ aged' = [aged EXCEPT ![s] = FALSE] /\ UNCHANGED <<requeued, temp, ownerWaited>>
  /\ pc[s] \in SlotWaits /\ rs[s] = "intr"
  \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
  /\ pc' = [pc EXCEPT ![s] = "run"] /\ rs' = [rs EXCEPT ![s] = "none"]
  /\ lost' = [lost EXCEPT ![s] = TRUE]
  /\ IF has[s]
       \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
       THEN /\ has' = [has EXCEPT ![s] = FALSE] /\ Rel(wq, rq, avail, total)
       ELSE /\ has' = has
            /\ LET q1 == IF pc[s] = "reqwait" THEN wq ELSE [wq EXCEPT ![s] = IF @ > 0 THEN @ - 1 ELSE 0]
                   q2 == IF pc[s] = "reqwait" THEN [rq EXCEPT ![s] = IF @ > 0 THEN @ - 1 ELSE 0] ELSE rq
               IN \* a slot left in the pool for this thread wakes the next waiter instead
                  IF avail > 0 /\ (\E w \in Sessions : q1[w] > 0 \/ q2[w] > 0)
                    THEN Rel(q1, q2, avail - 1, total)
                    \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
                    ELSE /\ wq' = q1 /\ rq' = q2 /\ UNCHANGED <<fly, avail, total, poke>>
  /\ UNCHANGED <<mine, wflag, held0, lres, fin, left, hand, stall, reg, snap, owner, faults, grown, passed>>

(* the give of release_slot, under the waiter's entry lock *)
Give(w, k) ==
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ <<w, k>> \in fly
  /\ fly' = fly \ {<<w, k>>}
  /\ IF rs[w] = "susp" \/ (Mutant = "give_unchecked" /\ ~has[w])
       THEN /\ has' = [has EXCEPT ![w] = TRUE]
            /\ rs' = [rs EXCEPT ![w] = IF @ = "susp" THEN "resumed" ELSE @]
            /\ UNCHANGED <<hand, passed>>
       \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
       ELSE /\ hand' = hand + 1 /\ passed' = TRUE /\ UNCHANGED <<has, rs>>
  /\ UNCHANGED <<pc, mine, wflag, held0, lres, lost, fin, left, wq, rq, avail, total, stall, reg, snap, owner,
                 faults, grown>>

(* a carried slot enters release_slot's loop again, or the daemon's distribute_slots releases a taken one *)
PopHand ==
  /\ UNCHANGED <<aged, requeued, temp, ownerWaited>>
  /\ hand > 0 /\ hand' = hand - 1
  /\ Rel(wq, rq, avail, total)
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lres, lost, fin, left, stall, reg, snap, owner, faults, grown,
                 passed>>

(* a request that touches no lock another session holds (a connect step, a read) *)
Plain(s) ==
  \* dead-ok: `Plain`: off in the liveness cfgs but `liveness-nostarve` (`PlainOn = FALSE`, Bounds); fires in `SlotLend.cfg`
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ PlainOn /\ pc[s] = "run" /\ ~fin[s]
  \* dead-ok: `Plain`: off in the liveness cfgs but `liveness-nostarve` (`PlainOn = FALSE`, Bounds); fires in `SlotLend.cfg`
  /\ fin' = [fin EXCEPT ![s] = TRUE]
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lres, lost, left, wq, rq, fly, avail, hand, total, stall, reg,
                 snap, owner, faults, grown, passed>>

(* a request's work: the transaction's first request takes the lock, its second one releases it *)
LockFree(s) ==
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ pc[s] = "run" /\ ~fin[s] /\ owner = NoOwner
  /\ owner' = s /\ fin' = [fin EXCEPT ![s] = TRUE]
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lres, lost, left, wq, rq, fly, avail, hand, total, stall, reg,
                 snap, faults, grown, passed>>

(* thread_prepare_suspension under the entry lock *)
LockWait(s) ==
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ pc[s] = "run" /\ ~fin[s] /\ owner # NoOwner /\ owner # s
  /\ pc' = [pc EXCEPT ![s] = "lockwait"] /\ lres' = [lres EXCEPT ![s] = "wait"]
  /\ held0' = [held0 EXCEPT ![s] = has[s]] /\ wflag' = [wflag EXCEPT ![s] = has[s]]
  /\ UNCHANGED <<has, mine, rs, lost, fin, left, wq, rq, fly, avail, hand, total, stall, reg, snap, owner,
                 faults, grown, passed>>

Unlock(s) ==
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ pc[s] = "run" /\ ~fin[s] /\ owner = s
  /\ fin' = [fin EXCEPT ![s] = TRUE]
  /\ left' = [left EXCEPT ![s] = @ - 1]
  /\ \/ /\ \E w \in Sessions : lres[w] = "wait"
        /\ \E w \in Sessions : /\ lres[w] = "wait"
                               /\ owner' = w /\ lres' = [lres EXCEPT ![w] = "granted"]
     \/ /\ \A w \in Sessions : lres[w] # "wait"
        /\ owner' = NoOwner /\ lres' = lres
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lost, wq, rq, fly, avail, hand, total, stall, reg, snap,
                 faults, grown, passed>>

(* thread_prepare_resumption under the entry lock. A granted (or refused) waiter whose slot was taken calls
   acquire_slot_without_wait: one core mutex section takes a free slot, or makes a temporary one (CBRD-28867) *)
WakeLock(s) ==
  /\ UNCHANGED <<aged, requeued>>
  /\ pc[s] = "lockwait" /\ lres[s] \in {"granted", "denied", "timeout"}
  /\ lres' = [lres EXCEPT ![s] = "none"]
  /\ held0' = [held0 EXCEPT ![s] = FALSE] /\ wflag' = [wflag EXCEPT ![s] = FALSE]
  /\ fin' = [fin EXCEPT ![s] = TRUE]
  /\ left' = [left EXCEPT ![s] = IF lres[s] \in {"timeout", "denied"} THEN @ - 1 ELSE @]
  /\ IF ~held0[s]
       \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
       THEN /\ pc' = [pc EXCEPT ![s] = "run"] /\ UNCHANGED <<has, rs, lost, temp, ownerWaited>> /\ NoRel
       ELSE IF lres[s] = "timeout"
         \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
         THEN /\ pc' = [pc EXCEPT ![s] = "run"] /\ lost' = [lost EXCEPT ![s] = TRUE] /\ rs' = rs
              /\ UNCHANGED <<temp, ownerWaited>>
              /\ IF has[s] THEN /\ has' = [has EXCEPT ![s] = FALSE] /\ Rel(wq, rq, avail, total)
                           ELSE /\ has' = has /\ NoRel
         ELSE IF has[s]
           \* dead-ok: `WakeLock` case 1 (the slot was kept) in `liveness-starts` and `liveness-nostarve`: with one slot and no stall slot t...
           THEN /\ pc' = [pc EXCEPT ![s] = "run"] /\ UNCHANGED <<has, rs, lost, temp, ownerWaited>> /\ NoRel
           ELSE IF Mutant = "resume_no_reacquire"
             \* dead-ok: `WakeLock` running on without a slot, and `NoRel` as that branch calls it: `mutant-resume-no-reacquire` only
             THEN /\ pc' = [pc EXCEPT ![s] = "run"] /\ UNCHANGED <<has, rs, lost, temp, ownerWaited>> /\ NoRel
             ELSE IF Mutant = "owner_waits"
               \* dead-ok: the wait of a granted waiter for a slot (acquire_slot before CBRD-28867): `mutant-owner-waits` only
               THEN /\ wq[s] < QMax /\ ownerWaited' = TRUE /\ temp' = temp
                    /\ IF avail > 0
                         \* dead-ok: the wait of a granted waiter for a slot (acquire_slot before CBRD-28867): `mutant-owner-waits` only
                         THEN /\ avail' = avail - 1 /\ has' = [has EXCEPT ![s] = TRUE]
                              /\ pc' = [pc EXCEPT ![s] = "run"] /\ UNCHANGED <<rs, lost, wq, rq, fly, total, poke>>
                         ELSE /\ wq' = [wq EXCEPT ![s] = @ + 1] /\ rs' = [rs EXCEPT ![s] = "susp"]
                              /\ pc' = [pc EXCEPT ![s] = "resumewait"]
                              /\ UNCHANGED <<has, lost, rq, fly, avail, total, poke>>
             ELSE IF avail > 0
               THEN /\ avail' = avail - 1 /\ has' = [has EXCEPT ![s] = TRUE] /\ UNCHANGED <<temp, ownerWaited>>
                    /\ pc' = [pc EXCEPT ![s] = "run"] /\ UNCHANGED <<rs, lost, wq, rq, fly, total, poke>>
               ELSE /\ total' = total + 1 /\ has' = [has EXCEPT ![s] = TRUE] /\ temp' = TRUE
                    /\ pc' = [pc EXCEPT ![s] = "run"] /\ UNCHANGED <<rs, lost, wq, rq, fly, avail, poke, ownerWaited>>
  /\ UNCHANGED <<mine, hand, stall, reg, snap, owner, faults, grown, passed>>

(* thread_slot_wait_begin (the execution token: "extwait"), or thread_slot_remote_wait_begin before
   read_data_from_java's receive ("remotewait"): the slot is marked waiting and left to the daemon *)
ExtWait(s) ==
  \* dead-ok: `ExtWait` and `ExtEnd` only with `ExtOn` (`extwait`, `liveness-ext`, `witness-stolen-resumed`, `witness-finished-ext`)
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ ExtOn /\ pc[s] = "run" /\ ~fin[s] /\ has[s]
  \* dead-ok: `ExtWait` and `ExtEnd` only with `ExtOn` (`extwait`, `liveness-ext`, `witness-stolen-resumed`, `witness-finished-ext`)
  /\ \E w \in {"extwait", "remotewait"} : pc' = [pc EXCEPT ![s] = w]
  /\ wflag' = [wflag EXCEPT ![s] = TRUE]
  /\ UNCHANGED <<has, mine, rs, held0, lres, lost, fin, left, wq, rq, fly, avail, hand, total, stall, reg, snap,
                 owner, faults, grown, passed>>

(* thread_slot_wait_end or thread_slot_remote_wait_end under the entry lock: the slot kept, or
   acquire_slot (thread_p): a free slot, or the queue of threads that take a slot back *)
ExtEnd(s) ==
  \* dead-ok: `ExtWait` and `ExtEnd` only with `ExtOn` (`extwait`, `liveness-ext`, `witness-stolen-resumed`, `witness-finished-ext`)
  /\ UNCHANGED <<aged, requeued, temp, ownerWaited>>
  /\ pc[s] \in ExtWaits
  \* dead-ok: `ExtWait` and `ExtEnd` only with `ExtOn` (`extwait`, `liveness-ext`, `witness-stolen-resumed`, `witness-finished-ext`)
  /\ wflag' = [wflag EXCEPT ![s] = FALSE] /\ fin' = [fin EXCEPT ![s] = TRUE]
  /\ IF has[s]
       \* dead-ok: `ExtWait` and `ExtEnd` only with `ExtOn` (`extwait`, `liveness-ext`, `witness-stolen-resumed`, `witness-finished-ext`)
       THEN /\ pc' = [pc EXCEPT ![s] = "run"] /\ UNCHANGED <<has, rs>> /\ NoRel
       ELSE IF avail > 0
         \* dead-ok: `ExtWait` and `ExtEnd` only with `ExtOn` (`extwait`, `liveness-ext`, `witness-stolen-resumed`, `witness-finished-ext`)
         THEN /\ avail' = avail - 1 /\ has' = [has EXCEPT ![s] = TRUE]
              /\ pc' = [pc EXCEPT ![s] = "run"] /\ UNCHANGED <<rs, wq, rq, fly, total, poke>>
         ELSE /\ wq[s] < QMax
              \* dead-ok: `ExtWait` and `ExtEnd` only with `ExtOn` (`extwait`, `liveness-ext`, `witness-stolen-resumed`, `witness-finished-ext`)
              /\ wq' = [wq EXCEPT ![s] = @ + 1] /\ rs' = [rs EXCEPT ![s] = "susp"]
              /\ pc' = [pc EXCEPT ![s] = "resumewait"]
              /\ UNCHANGED <<has, rq, fly, avail, total, poke>>
  /\ UNCHANGED <<mine, held0, lres, lost, left, hand, stall, reg, snap, owner, faults, grown, passed>>

(* a statement that holds its slot and does not end (SLEEP); it holds no lock another session waits for *)
Sleep(s) ==
  \* dead-ok: `Sleep`: only with `Sleepers` (`liveness-sleep`, `mutant-no-expand-request`)
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ s \in Sleepers /\ pc[s] = "run" /\ ~fin[s] /\ owner # s
  \* dead-ok: `Sleep`: only with `Sleepers` (`liveness-sleep`, `mutant-no-expand-request`)
  /\ pc' = [pc EXCEPT ![s] = "sleep"]
  /\ UNCHANGED <<has, mine, rs, wflag, held0, lres, lost, fin, left, wq, rq, fly, avail, hand, total, stall, reg,
                 snap, owner, faults, grown, passed>>

(* leave_request: the slot leaves the entry under the entry lock ... *)
LeaveTake(s) ==
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ pc[s] = "run" /\ fin[s]
  /\ pc' = [pc EXCEPT ![s] = "leaving"]
  /\ mine' = [mine EXCEPT ![s] = has[s]] /\ has' = [has EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<rs, wflag, held0, lres, lost, fin, left, wq, rq, fly, avail, hand, total, stall, reg, snap,
                 owner, faults, grown, passed>>

(* ... and one core mutex section takes the thread off the list and releases the slot *)
LeaveRel(s) ==
  /\ UNCHANGED <<aged, requeued, temp, ownerWaited>>
  /\ pc[s] = "leaving"
  /\ pc' = [pc EXCEPT ![s] = "idle"]
  /\ reg' = reg \ {s}
  /\ mine' = [mine EXCEPT ![s] = FALSE]
  /\ IF mine[s] /\ Mutant # "leave_no_release" THEN Rel(wq, rq, avail, total) ELSE NoRel
  /\ UNCHANGED <<has, rs, wflag, held0, lres, lost, fin, left, hand, stall, snap, owner, faults, grown, passed>>

(* the slot daemon *)
Snap ==
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ snap # reg /\ snap' = reg
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lres, lost, fin, left, wq, rq, fly, avail, hand, total, stall,
                 reg, owner, faults, grown, passed>>

Steal(s) ==
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ Mutant # "no_steal"
  /\ s \in snap /\ has[s]
  \* steal_slot_if_wait_expired: a wait for another process (steal on demand) only while slots are short
  /\ \/ pc[s] \in {"lockwait", "extwait"} /\ wflag[s]
     \/ pc[s] = "remotewait" /\ wflag[s] /\ Demand
     \/ Mutant = "steal_running" /\ pc[s] = "run"
  /\ has' = [has EXCEPT ![s] = FALSE] /\ wflag' = [wflag EXCEPT ![s] = FALSE]
  /\ hand' = hand + 1
  /\ UNCHANGED <<pc, mine, rs, held0, lres, lost, fin, left, wq, rq, fly, avail, total, stall, reg, snap, owner,
                 faults, grown, passed>>

(* a request that waited long, or no progress while a thread waits for a slot, and no slot is free
   (try_expand_for_queued_task): one more slot, handed to a waiter; over the target already (temporary slots), none
   is made *)
Expand ==
  \* dead-ok: `Expand` and `Shrink` in the cfgs with `MaxStall = 0` (`liveness-starts`, `liveness-nostarve`, `liveness-wake-passed`...
  /\ UNCHANGED <<aged, requeued, temp, ownerWaited>>
  /\ Mutant # "no_expand_request"
  /\ stall < MaxStall /\ avail = 0 /\ \E r \in Sessions : rq[r] > 0 \/ wq[r] > 0
  \* dead-ok: `Expand` and `Shrink` in the cfgs with `MaxStall = 0` (`liveness-starts`, `liveness-nostarve`, `liveness-wake-passed`...
  /\ stall' = stall + 1 /\ grown' = TRUE
  /\ IF total < Slots + stall + 1
       THEN LET q1 == wq q2 == rq IN
            \* the new slot: adjust_concurrency () raises the count and hands it to a waiter,
            \* whatever its age
            IF \E w \in Sessions : q1[w] > 0
              THEN \E w \in Sessions, k \in Tokens :
                     /\ q1[w] > 0 /\ <<w, k>> \notin fly
                     \* dead-ok: `Expand` and `Shrink` in the cfgs with `MaxStall = 0` (`liveness-starts`, `liveness-nostarve`, `liveness-wake-passed`...
                     /\ wq' = [q1 EXCEPT ![w] = @ - 1] /\ rq' = q2
                     /\ fly' = fly \cup {<<w, k>>} /\ avail' = avail /\ total' = total + 1 /\ poke' = poke
              ELSE \E r \in Sessions, k \in Tokens :
                     /\ q2[r] > 0 /\ <<r, k>> \notin fly
                     \* dead-ok: `Expand` and `Shrink` in the cfgs with `MaxStall = 0` (`liveness-starts`, `liveness-nostarve`, `liveness-wake-passed`...
                     /\ rq' = [q2 EXCEPT ![r] = @ - 1] /\ wq' = q1
                     /\ fly' = fly \cup {<<r, k>>} /\ avail' = avail /\ total' = total + 1 /\ poke' = poke
       ELSE NoRel
  \* dead-ok: `Expand` and `Shrink` in the cfgs with `MaxStall = 0` (`liveness-starts`, `liveness-nostarve`, `liveness-wake-passed`...
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lres, lost, fin, left, hand, reg, snap, owner, faults, passed>>

(* the pool is idle: a stall slot goes, with as many free slots over the target as there are *)
Shrink ==
  \* dead-ok: `Expand` and `Shrink` in the cfgs with `MaxStall = 0` (`liveness-starts`, `liveness-nostarve`, `liveness-wake-passed`...
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ stall > 0 /\ avail > 0
  \* dead-ok: `Expand` and `Shrink` in the cfgs with `MaxStall = 0` (`liveness-starts`, `liveness-nostarve`, `liveness-wake-passed`...
  /\ stall' = stall - 1
  /\ LET over == IF total > Slots + stall - 1 THEN total - (Slots + stall - 1) ELSE 0
         k == IF over < avail THEN over ELSE avail
     \* dead-ok: `Expand` and `Shrink` in the cfgs with `MaxStall = 0` (`liveness-starts`, `liveness-nostarve`, `liveness-wake-passed`...
     IN /\ total' = total - k /\ avail' = avail - k
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lres, lost, fin, left, wq, rq, fly, hand, reg, snap, owner,
                 faults, grown, passed>>

(* faults *)
Interrupt(s) ==
  \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ faults > 0 /\ pc[s] \in SlotWaits
  \* thread_wakeup keeps a RESUMED status the thread has not read (CBRD-28191): only a suspended waiter is interrupted
  /\ \/ rs[s] = "susp"
     \/ Mutant = "intr_resumed" /\ rs[s] \in {"resumed", "retry"}
  \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
  /\ rs' = [rs EXCEPT ![s] = "intr"] /\ faults' = faults - 1
  /\ UNCHANGED <<pc, has, mine, wflag, held0, lres, lost, fin, left, wq, rq, fly, avail, hand, total, stall, reg,
                 snap, owner, grown, passed>>

LockTimeout(s) ==
  \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
  /\ UNCHANGED <<aged, poke, requeued, temp, ownerWaited>>
  /\ faults > 0 /\ lres[s] = "wait"
  \* dead-ok: the liveness cfgs of C5, C6 and C7 have no fault (`MaxFault = 0`): `Interrupt`, `LockTimeout`, `WakeIntr` and `Rel` a...
  /\ \E r \in {"timeout", "denied"} : lres' = [lres EXCEPT ![s] = r]
  /\ faults' = faults - 1
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lost, fin, left, wq, rq, fly, avail, hand, total, stall, reg,
                 snap, owner, grown, passed>>

SessionStep(s) ==
  \/ Enter(s) \/ WakeGiven(s) \/ WakeRetry(s) \/ WakeIntr(s) \/ Plain(s) \/ LockFree(s) \/ LockWait(s) \/ Unlock(s) \/ WakeLock(s)
  \/ ExtWait(s) \/ ExtEnd(s) \/ Sleep(s) \/ LeaveTake(s) \/ LeaveRel(s)

GiveAny == \E w \in Sessions, k \in Tokens : Give(w, k)
PokeAny == \E w \in Sessions, k \in Tokens : Poke(w, k)
StealAny == \E s \in Sessions : Steal(s)

Finished == \A s \in Sessions : \/ pc[s] = "sleep"
                                \/ pc[s] = "idle" /\ left[s] = 0
Terminating == Finished /\ UNCHANGED vars

Next ==
  \/ \E s \in Sessions : SessionStep(s) \/ Interrupt(s) \/ LockTimeout(s)
  \/ \E s \in Sessions : Age(s)
  \/ GiveAny \/ PokeAny \/ PopHand \/ Snap \/ StealAny \/ Expand \/ Shrink
  \/ Terminating

Spec == /\ Init /\ [][Next]_vars
        /\ \A s \in Sessions : WF_vars(SessionStep(s)) /\ WF_vars(Age(s))
        /\ WF_vars(PokeAny)
        /\ WF_vars(GiveAny) /\ WF_vars(PopHand) /\ WF_vars(Snap) /\ WF_vars(StealAny) /\ WF_vars(Expand)

(* ---- properties ---- *)
TypeOK ==
  /\ pc \in [Sessions -> {"idle", "reqwait", "run", "lockwait", "extwait", "remotewait", "resumewait", "sleep",
                         "leaving"}]
  /\ has \in [Sessions -> BOOLEAN]
  /\ mine \in [Sessions -> BOOLEAN]
  /\ rs \in [Sessions -> {"none", "susp", "resumed", "retry", "intr"}]
  /\ wflag \in [Sessions -> BOOLEAN]
  /\ held0 \in [Sessions -> BOOLEAN]
  /\ lres \in [Sessions -> {"none", "wait", "granted", "denied", "timeout"}]
  /\ lost \in [Sessions -> BOOLEAN]
  /\ fin \in [Sessions -> BOOLEAN]
  /\ left \in [Sessions -> Small]
  /\ wq \in [Sessions -> Small]
  /\ rq \in [Sessions -> Small]
  /\ fly \in SUBSET (Sessions \X (1..3))
  /\ avail \in Small
  \* no cap of their own: a carried slot is one of `total` (`Conserved`), and `CapCount` bounds it at the TLC bounds
  /\ hand \in Nat
  /\ total \in Nat
  /\ stall \in Small
  /\ reg \in SUBSET Sessions
  /\ snap \in SUBSET Sessions
  /\ owner \in Sessions \cup {NoOwner}
  /\ faults \in Small
  /\ grown \in BOOLEAN
  /\ passed \in BOOLEAN
  /\ aged \in [Sessions -> BOOLEAN]
  /\ poke \in SUBSET (Sessions \X (1..3))
  /\ requeued \in BOOLEAN
  /\ temp \in BOOLEAN
  /\ ownerWaited \in BOOLEAN
  /\ \A s \in Sessions : left[s] <= MaxTx /\ wq[s] <= QMax /\ rq[s] <= QMax
  /\ \A f \in fly \cup poke : f[2] <= QMax
  /\ avail <= Slots + MaxStall
  /\ Slots <= total /\ stall <= MaxStall
  /\ faults <= MaxFault

\* C1: every slot is in exactly one place, and no more threads hold one than the pool has; over the target no slot is
\* free (release_slot destroys a slot released over it), so the slots over it are held or on their way to a release
Conserved == avail + hand + Cardinality(fly) + Cardinality(Holders) = total
CapOK == Cardinality(Holders) <= total /\ (total > Target => avail = 0)
\* the count at these bounds: no inductive conjunct, since the model's daemon may carry any number of taken slots
\* (`hand`) before it releases them, where distribute_slots releases each in the pass that took it
CapCount == total <= Slots + MaxStall + Cardinality(Sessions)
\* C10: a granted lock waiter never waits for a slot (CBRD-28867)
GrantedRuns == ~ownerWaited
\* C2: the server half runs with a slot unless an interrupt or a timeout took it
SlotOrLost == \A s \in Sessions : pc[s] \in {"run", "sleep"} => has[s] \/ lost[s]
\* C3: the daemon's list is the threads inside a request
RegOK == reg = {s \in Sessions : pc[s] # "idle"}
\* C4: a thread outside a request holds nothing of the pool
IdleClean == \A s \in Sessions : pc[s] = "idle" => ~has[s] /\ ~mine[s] /\ rs[s] = "none" /\ ~wflag[s]
\* C5, C6
Starts == \A s \in Sessions : (pc[s] = "reqwait") ~> (pc[s] # "reqwait")
Resumes == \A s \in Sessions : (pc[s] = "resumewait") ~> (pc[s] # "resumewait")
AllDone == <>Finished

\* witnesses
NotStolenResumed == ~(\E s \in Sessions : pc[s] = "resumewait")
NotStolenTemporary == ~temp
NotGrown == ~grown
NotShrunkBack == ~(grown /\ stall = 0 /\ total = Slots /\ Finished)
NotPassedOn == ~passed
HandedKept == ~(\E s \in Sessions : pc[s] \in SlotWaits /\ rs[s] = "intr" /\ has[s])
NotRequeued == ~requeued
NotRequestWaited == ~(\E s \in Sessions : pc[s] = "reqwait")
NotRanWithoutSlot == ~(\E s \in Sessions : pc[s] = "run" /\ ~has[s])
\* the run of a liveness cfg to its end, the path its unit test follows (cubrid-unit-test, TLA+ spec to unit test)
NotFinished == ~Finished
\* Path generation only (cubrid-unit-test): the model lets an idle session start a request while a slot it released is
\* still on its way to a waiter (fly, poke); in the code that releaser is the same thread, which finishes the give or
\* the wake before its call returns. A cfg whose path the code must follow adds ACTION_CONSTRAINT Followable.
Followable == \A s \in Sessions : (pc[s] = "idle" /\ pc'[s] # "idle") => (fly = {} /\ poke = {})

(* ---- inductive invariant ---- *)
WaitShape == \A s \in Sessions :
  /\ (pc[s] \in SlotWaits) = (rs[s] # "none")
  /\ rs[s] \in {"susp", "retry"} => ~has[s]
  /\ aged[s] => pc[s] = "reqwait"
  /\ rs[s] = "resumed" => has[s]
LockShape == \A s \in Sessions :
  /\ (pc[s] = "lockwait") = (lres[s] # "none")
  /\ wflag[s] => ((pc[s] = "lockwait" /\ held0[s]) \/ pc[s] \in ExtWaits) /\ has[s]
  /\ pc[s] \in {"lockwait", "extwait", "remotewait"} /\ has[s] => wflag[s]
  /\ pc[s] \in ExtWaits => ~fin[s] /\ left[s] > 0
  /\ held0[s] => pc[s] = "lockwait"
  /\ pc[s] = "lockwait" /\ ~held0[s] => lost[s] /\ ~has[s]
  /\ lres[s] = "granted" => owner = s
  /\ pc[s] = "lockwait" => ~fin[s]
  /\ pc[s] = "lockwait" /\ owner = s => lres[s] = "granted"
LeaveShape == \A s \in Sessions :
  /\ mine[s] => pc[s] = "leaving"
  /\ pc[s] = "leaving" => ~has[s]
  /\ pc[s] \in {"lockwait", "reqwait"} => left[s] > 0
  /\ pc[s] = "reqwait" => ~fin[s]
  /\ pc[s] = "resumewait" => fin[s]
  /\ pc[s] \in {"run", "sleep"} /\ ~fin[s] => left[s] > 0
OwnerShape == owner # NoOwner => owner \in Sessions /\ left[owner] > 0

IndInv ==
  /\ TypeOK
  /\ Conserved
  /\ CapOK
  /\ GrantedRuns
  /\ SlotOrLost
  /\ RegOK
  /\ IdleClean
  /\ WaitShape
  /\ LockShape
  /\ LeaveShape
  /\ OwnerShape

CInit == /\ Sessions = {"s1", "s2", "s3"} /\ Sleepers = {} /\ Mutant = "none" /\ PlainOn \in BOOLEAN /\ ExtOn \in BOOLEAN
         /\ Slots \in 1..2 /\ MaxStall \in 0..2 /\ MaxTx \in 1..2 /\ MaxFault \in 0..2
=============================================================================
