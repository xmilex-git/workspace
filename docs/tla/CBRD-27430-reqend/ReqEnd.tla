------------------------------ MODULE ReqEnd ------------------------------
(* The request boundary of a fold session and the deferred wake of self-lock waiters (CBRD-27654). An undo of a
   transaction marks a wake as due (an epoch); the first row write of a request that finds one due keeps the epoch
   in its thread (epoch_seen), and the end of that request takes the epoch and wakes the waiters. A request off the
   wire runs on a worker thread of its own, so a callback's request has an epoch_seen of its own. In the fold the
   session thread runs the outermost in-process request and, nested inside it, the requests of a callback: the
   thread's one epoch_seen and its recheck record are saved when a nested request starts and put back when it ends.
   A parallel task of a request hands the epoch it saw to the thread that reserved the pool, which here is the
   session thread at whatever depth it is when the task ends.

   One owner transaction (session thread S and one pool thread P), the waiters on its self-lock as one flag, and
   the deadlock detector, which takes a due wake on its own. *)
EXTENDS Naturals, FiniteSets

CONSTANTS MaxEpoch, MaxReq, MaxNest, MaxDepth, MaxTask, StrictC5, Mutant
ASSUME Assm == /\ MaxEpoch \in Nat /\ MaxReq \in Nat /\ MaxNest \in Nat /\ MaxDepth \in 1..3 /\ MaxTask \in Nat
               /\ StrictC5 \in BOOLEAN
               /\ Mutant \in {"none", "no_boundary", "no_end_wake", "no_reset", "outer_only", "nested_all",
                              "no_restore", "restore_cas", "end_before_tasks"}
\* apalache-type: MaxEpoch Int
\* apalache-type: MaxReq Int
\* apalache-type: MaxNest Int
\* apalache-type: MaxDepth Int
\* apalache-type: MaxTask Int
\* apalache-type: StrictC5 Bool
\* apalache-type: Mutant Str
\* apalache-type: pc Str
\* apalache-type: depth Int
\* apalache-type: due Int
\* apalache-type: last Int
\* apalache-type: seen Int
\* apalache-type: slvl Int
\* apalache-type: skind Int
\* apalache-type: rec Int
\* apalache-type: loc Int
\* apalache-type: llvl Int
\* apalache-type: lkind Int
\* apalache-type: svSeen Int -> Int
\* apalache-type: svLvl Int -> Int
\* apalache-type: svKind Int -> Int
\* apalache-type: svRec Int -> Int
\* apalache-type: cur Int -> Int
\* apalache-type: rid Int
\* apalache-type: reqs Int
\* apalache-type: nests Int
\* apalache-type: ppc Str
\* apalache-type: pseen Int
\* apalache-type: ploc Int
\* apalache-type: plvl Int
\* apalache-type: tasks Int
\* apalache-type: waiting Bool
\* apalache-type: own Int -> Int
\* apalache-type: hnd Int -> Int
\* apalache-type: bad Set(Str)
\* apalache-type: ev Set(Str)

VARIABLES pc,  \* where the session thread is: idle, run, w_cas, e_send, e_restore, e_reset
  depth,  \* how deep its in-process requests nest (fold_request_depth); 0 between requests
  due,  \* the transaction's due epoch (lk_tran_deferred_wake m_epoch), 0 when none
  last,  \* m_last_epoch
  seen,  \* the session thread's deferred_wake.request.epoch_seen
  slvl,  \* ghost: the request level the epoch in seen belongs to
  skind,  \* ghost: 1 when a row write of that request kept it, 2 when one of its parallel tasks handed it over
  rec,  \* its deferred_wake.request.recheck: the request (rid) whose waits it holds, 0 when empty
  loc,  \* the epoch in a local between two steps
  llvl,  \* ghost: slvl of the epoch in loc
  lkind,  \* ghost: skind of the epoch in loc
  svSeen,  \* by level: the epoch_seen the nested request at that level saved of the level below
  svLvl,  \* ghost: its slvl
  svKind,  \* ghost: its skind
  svRec,  \* by level: the recheck record saved with it
  cur,  \* ghost, by level: the rid of the request running at that level
  rid,  \* ghost: requests so far
  reqs,  \* ghost: outermost requests so far
  nests,  \* ghost: nested requests so far
  ppc,  \* the pool thread: off, run, w_cas, end
  pseen,  \* its epoch_seen
  ploc,  \* its local
  plvl,  \* ghost: the level of the request that reserved the pool
  tasks,  \* tasks started
  waiting,  \* a waiter sleeps on the transaction's self-lock
  own,  \* ghost, by level: the epoch a row write of the request kept
  hnd,  \* ghost, by level: the epoch a task of the request handed over
  bad,  \* ghost: the claims a step broke
  ev  \* ghost: outcomes reached, for the witnesses

vars == <<pc, depth, due, last, seen, slvl, skind, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur, rid,
          reqs, nests, ppc, pseen, ploc, plvl, tasks, waiting, own, hnd, bad, ev>>

\* the levels a request can run at; MaxDepth bounds which of them are used
Lv == 1..3
Zero == [d \in Lv |-> 0]
M(m) == Mutant = m
\* the nested requests share the outer request's state (nothing saved, nothing put back)
NoSave == M("outer_only") \/ M("nested_all") \/ M("no_boundary")

Init ==
  /\ pc = "idle" /\ depth = 0 /\ due = 0 /\ last = 0 /\ seen = 0 /\ slvl = 0 /\ skind = 0 /\ rec = 0
  /\ loc = 0 /\ llvl = 0 /\ lkind = 0 /\ svSeen = Zero /\ svLvl = Zero /\ svKind = Zero /\ svRec = Zero
  /\ cur = Zero /\ rid = 0 /\ reqs = 0 /\ nests = 0 /\ ppc = "off" /\ pseen = 0 /\ ploc = 0 /\ plvl = 0
  /\ tasks = 0 /\ waiting = FALSE /\ own = Zero /\ hnd = Zero /\ bad = {} /\ ev = {}

(* the outermost enter_server: css_set_thread_info resets the lock state of the request *)
ReqBegin ==
  /\ pc = "idle" /\ reqs < MaxReq
  /\ pc' = "run" /\ depth' = 1 /\ reqs' = reqs + 1 /\ rid' = rid + 1
  /\ cur' = [cur EXCEPT ![1] = rid + 1]
  /\ own' = [own EXCEPT ![1] = 0] /\ hnd' = [hnd EXCEPT ![1] = 0]
  /\ IF M("no_reset") \/ M("no_boundary")
       \* dead-ok: the request boundary without its reset: `mutant-no-reset`, `mutant-no-boundary` only
       THEN UNCHANGED <<seen, slvl, skind, rec>>
       ELSE seen' = 0 /\ slvl' = 0 /\ skind' = 0 /\ rec' = 0
  /\ UNCHANGED <<due, last, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, nests, ppc, pseen, ploc, plvl, tasks,
                 waiting, bad, ev>>

(* a nested enter_server: the level below keeps its state aside; the exchange of epoch_seen is the one shared write *)
NestBegin ==
  /\ pc = "run" /\ depth < MaxDepth /\ nests < MaxNest
  /\ depth' = depth + 1 /\ nests' = nests + 1 /\ rid' = rid + 1
  /\ cur' = [cur EXCEPT ![depth + 1] = rid + 1]
  /\ own' = [own EXCEPT ![depth + 1] = 0] /\ hnd' = [hnd EXCEPT ![depth + 1] = 0]
  /\ IF NoSave
       \* dead-ok: a nested request that saves nothing: `mutant-outer-only`, `mutant-nested-all`, `mutant-no-boundary` only
       THEN UNCHANGED <<seen, slvl, skind, rec, svSeen, svLvl, svKind, svRec>>
       ELSE /\ svSeen' = [svSeen EXCEPT ![depth + 1] = seen] /\ svLvl' = [svLvl EXCEPT ![depth + 1] = slvl]
            /\ svKind' = [svKind EXCEPT ![depth + 1] = skind] /\ svRec' = [svRec EXCEPT ![depth + 1] = rec]
            /\ seen' = 0 /\ slvl' = 0 /\ skind' = 0 /\ rec' = 0
  /\ UNCHANGED <<pc, due, last, loc, llvl, lkind, reqs, ppc, pseen, ploc, plvl, tasks, waiting, bad, ev>>

(* an undo of the transaction is done (lock_deferred_wake_mark); only its own request thread marks *)
Undo ==
  /\ pc = "run" /\ last < MaxEpoch
  /\ last' = last + 1 /\ due' = last + 1
  /\ UNCHANGED <<pc, depth, seen, slvl, skind, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur, rid, reqs,
                 nests, ppc, pseen, ploc, plvl, tasks, waiting, own, hnd, bad, ev>>

(* a self-lock wait of the session thread came back for a recheck: its request holds the time waited *)
RecWait ==
  /\ pc = "run" /\ rec # cur[depth]
  /\ rec' = cur[depth]
  /\ UNCHANGED <<pc, depth, due, last, seen, slvl, skind, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur, rid,
                 reqs, nests, ppc, pseen, ploc, plvl, tasks, waiting, own, hnd, bad, ev>>

(* lock_deferred_wake_on_row_write: load epoch_seen and the due epoch, then the CAS *)
WriteRead ==
  /\ pc = "run" /\ seen = 0
  /\ pc' = "w_cas" /\ loc' = due
  /\ UNCHANGED <<depth, due, last, seen, slvl, skind, rec, llvl, lkind, svSeen, svLvl, svKind, svRec, cur, rid,
                 reqs, nests, ppc, pseen, ploc, plvl, tasks, waiting, own, hnd, bad, ev>>

WriteCas ==
  /\ pc = "w_cas"
  /\ pc' = "run" /\ loc' = 0
  /\ IF loc # 0 /\ seen = 0
       THEN seen' = loc /\ slvl' = depth /\ skind' = 1 /\ own' = [own EXCEPT ![depth] = loc]
       ELSE UNCHANGED <<seen, slvl, skind, own>>
  /\ UNCHANGED <<depth, due, last, rec, llvl, lkind, svSeen, svLvl, svKind, svRec, cur, rid, reqs, nests, ppc,
                 pseen, ploc, plvl, tasks, waiting, hnd, bad, ev>>

(* the request at this level reserves the pool and a task starts *)
PoolStart ==
  /\ pc = "run" /\ ppc = "off" /\ tasks < MaxTask
  /\ ppc' = "run" /\ plvl' = depth /\ tasks' = tasks + 1
  /\ UNCHANGED <<pc, depth, due, last, seen, slvl, skind, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur,
                 rid, reqs, nests, pseen, ploc, waiting, own, hnd, bad, ev>>

PWriteRead ==
  /\ ppc = "run" /\ pseen = 0
  /\ ppc' = "w_cas" /\ ploc' = due
  /\ UNCHANGED <<pc, depth, due, last, seen, slvl, skind, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur,
                 rid, reqs, nests, pseen, plvl, tasks, waiting, own, hnd, bad, ev>>

PWriteCas ==
  /\ ppc = "w_cas"
  /\ ppc' = "run" /\ pseen' = ploc /\ ploc' = 0
  /\ UNCHANGED <<pc, depth, due, last, seen, slvl, skind, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur,
                 rid, reqs, nests, plvl, tasks, waiting, own, hnd, bad, ev>>

(* lock_end_parallel_task: the exchange of the task's own epoch, then the CAS into the reserver's *)
PEndX ==
  /\ ppc = "run"
  /\ ppc' = "end" /\ ploc' = pseen /\ pseen' = 0
  /\ UNCHANGED <<pc, depth, due, last, seen, slvl, skind, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur,
                 rid, reqs, nests, plvl, tasks, waiting, own, hnd, bad, ev>>

PEndHand ==
  /\ ppc = "end"
  /\ ppc' = "off" /\ ploc' = 0 /\ plvl' = 0
  /\ IF ploc # 0 /\ seen = 0
       THEN /\ seen' = ploc /\ slvl' = plvl /\ skind' = 2
            /\ hnd' = IF depth = plvl THEN [hnd EXCEPT ![plvl] = ploc] ELSE hnd
            /\ ev' = ev \cup {"handed"} \cup (IF depth # plvl THEN {"handed_in_callback"} ELSE {})
       ELSE UNCHANGED <<seen, slvl, skind, hnd, ev>>
  /\ UNCHANGED <<pc, depth, due, last, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur, rid, reqs, nests,
                 pseen, tasks, waiting, own, bad>>

(* exit_server of the request at this level; its tasks have retired. lock_deferred_wake_on_request_end: the exchange *)
EndX ==
  /\ pc = "run" /\ (ppc = "off" \/ plvl < depth \/ M("end_before_tasks"))
  /\ IF depth = 1
       THEN IF M("no_end_wake") \/ M("no_boundary")
              \* dead-ok: the outermost end without the exchange: `mutant-no-end-wake`, `mutant-no-boundary` only
              THEN pc' = "e_reset" /\ UNCHANGED <<seen, slvl, skind, loc, llvl, lkind>>
              ELSE /\ pc' = "e_send" /\ loc' = seen /\ llvl' = slvl /\ lkind' = skind
                   /\ seen' = 0 /\ slvl' = 0 /\ skind' = 0
       ELSE IF M("outer_only") \/ M("no_boundary")
              \* dead-ok: a nested end without the exchange: `mutant-outer-only`, `mutant-no-boundary` only
              THEN pc' = "e_restore" /\ UNCHANGED <<seen, slvl, skind, loc, llvl, lkind>>
              ELSE /\ pc' = "e_send" /\ loc' = seen /\ llvl' = slvl /\ lkind' = skind
                   /\ seen' = 0 /\ slvl' = 0 /\ skind' = 0
  /\ UNCHANGED <<depth, due, last, rec, svSeen, svLvl, svKind, svRec, cur, rid, reqs, nests, ppc, pseen, ploc, plvl,
                 tasks, waiting, own, hnd, bad, ev>>

(* lock_deferred_wake_send: take the epoch if it is still the due one, then wake *)
EndSend ==
  /\ pc = "e_send"
  /\ LET hit == loc # 0 /\ due = loc
         stray == hit /\ llvl # depth /\ (StrictC5 \/ lkind = 1)
     IN /\ due' = IF hit THEN 0 ELSE due
        /\ waiting' = IF hit THEN FALSE ELSE waiting
        /\ bad' = bad \cup (IF stray THEN {"stray"} ELSE {})
        /\ ev' = ev \cup (IF hit /\ depth = 1 THEN {"outer_wake"} ELSE {})
                    \cup (IF hit /\ depth > 1 THEN {"nested_wake"} ELSE {})
                    \cup (IF hit /\ llvl # depth /\ lkind = 2 THEN {"task_wake_in_callback"} ELSE {})
  /\ pc' = IF depth = 1 THEN "e_reset" ELSE "e_restore"
  /\ loc' = 0 /\ llvl' = 0 /\ lkind' = 0
  /\ UNCHANGED <<depth, last, seen, slvl, skind, rec, svSeen, svLvl, svKind, svRec, cur, rid, reqs, nests, ppc,
                 pseen, ploc, plvl, tasks, own, hnd>>

\* the request at level d ends with an epoch it kept or was handed still due
Unsent(d) == (own[d] # 0 /\ due = own[d]) \/ (hnd[d] # 0 /\ due = hnd[d])

(* the nested exit_server puts the level below back: a store of its epoch when it had one *)
EndRestore ==
  /\ pc = "e_restore"
  /\ pc' = "run" /\ depth' = depth - 1
  /\ cur' = [cur EXCEPT ![depth] = 0]
  /\ svSeen' = [svSeen EXCEPT ![depth] = 0] /\ svLvl' = [svLvl EXCEPT ![depth] = 0]
  /\ svKind' = [svKind EXCEPT ![depth] = 0] /\ svRec' = [svRec EXCEPT ![depth] = 0]
  /\ LET put == ~NoSave /\ svSeen[depth] # 0 /\ ~M("no_restore") /\ (~M("restore_cas") \/ seen = 0)
         after == IF put THEN svSeen[depth] ELSE seen
     IN /\ seen' = after
        /\ slvl' = IF put THEN svLvl[depth] ELSE slvl
        /\ skind' = IF put THEN svKind[depth] ELSE skind
        /\ rec' = IF NoSave THEN rec ELSE svRec[depth]
        /\ bad' = bad \cup (IF Unsent(depth) THEN {"unsent"} ELSE {})
                      \cup (IF svSeen[depth] # 0 /\ after # svSeen[depth] THEN {"outer_lost"} ELSE {})
  /\ ev' = ev \cup (IF svSeen[depth] # 0 /\ seen # 0 THEN {"hand_dropped"} ELSE {})
  /\ UNCHANGED <<due, last, loc, llvl, lkind, rid, reqs, nests, ppc, pseen, ploc, plvl, tasks, waiting, own, hnd>>

(* the outermost exit_server ends with css_set_thread_info again *)
EndReset ==
  /\ pc = "e_reset"
  /\ pc' = "idle" /\ depth' = 0
  /\ cur' = [cur EXCEPT ![1] = 0]
  /\ IF M("no_reset") \/ M("no_boundary")
       \* dead-ok: the request boundary without its reset: `mutant-no-reset`, `mutant-no-boundary` only
       THEN UNCHANGED <<seen, slvl, skind, rec>>
       ELSE seen' = 0 /\ slvl' = 0 /\ skind' = 0 /\ rec' = 0
  /\ bad' = bad \cup (IF Unsent(1) THEN {"unsent"} ELSE {})
  /\ UNCHANGED <<due, last, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, rid, reqs, nests, ppc, pseen, ploc,
                 plvl, tasks, waiting, own, hnd, ev>>

(* the request commits or rolls back: lock_deferred_wake_clear, and the self-lock goes *)
TxnEnd ==
  /\ pc = "run" /\ depth = 1 /\ ppc = "off"
  /\ due' = 0 /\ waiting' = FALSE
  /\ UNCHANGED <<pc, depth, last, seen, slvl, skind, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur, rid,
                 reqs, nests, ppc, pseen, ploc, plvl, tasks, own, hnd, bad, ev>>

WaiterSleep ==
  /\ ~waiting /\ waiting' = TRUE
  /\ UNCHANGED <<pc, depth, due, last, seen, slvl, skind, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur,
                 rid, reqs, nests, ppc, pseen, ploc, plvl, tasks, own, hnd, bad, ev>>

(* lock_send_deadlock_wakes: the detector takes the wake of a transaction in a cycle *)
Deadlock ==
  /\ due # 0 /\ waiting
  /\ due' = 0 /\ waiting' = FALSE
  /\ UNCHANGED <<pc, depth, last, seen, slvl, skind, rec, loc, llvl, lkind, svSeen, svLvl, svKind, svRec, cur, rid,
                 reqs, nests, ppc, pseen, ploc, plvl, tasks, own, hnd, bad, ev>>

Done == pc = "idle" /\ reqs = MaxReq /\ UNCHANGED vars

Next == \/ ReqBegin \/ NestBegin \/ Undo \/ RecWait \/ WriteRead \/ WriteCas \/ PoolStart \/ PWriteRead
        \/ PWriteCas \/ PEndX \/ PEndHand \/ EndX \/ EndSend \/ EndRestore \/ EndReset \/ TxnEnd \/ WaiterSleep
        \/ Deadlock \/ Done

Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
Ep == 0..3
Dp == 0..3
Rq == 0..6
PcSet == {"idle", "run", "w_cas", "e_send", "e_restore", "e_reset"}

TypeOK ==
  /\ pc \in PcSet /\ depth \in Dp /\ due \in Ep /\ last \in Ep /\ seen \in Ep
  /\ slvl \in Dp /\ skind \in 0..2 /\ rec \in Rq /\ loc \in Ep
  /\ llvl \in Dp /\ lkind \in 0..2
  /\ svSeen \in [Lv -> Ep] /\ svLvl \in [Lv -> Dp] /\ svKind \in [Lv -> 0..2]
  /\ svRec \in [Lv -> Rq] /\ cur \in [Lv -> Rq]
  /\ rid \in Rq /\ reqs \in 0..3 /\ nests \in 0..3
  /\ ppc \in {"off", "run", "w_cas", "end"} /\ pseen \in Ep /\ ploc \in Ep /\ plvl \in Dp
  /\ tasks \in 0..2 /\ waiting \in BOOLEAN /\ own \in [Lv -> Ep] /\ hnd \in [Lv -> Ep]
  /\ bad \in SUBSET {"stray", "unsent", "outer_lost"}
  /\ ev \in SUBSET {"handed", "handed_in_callback", "outer_wake", "nested_wake", "task_wake_in_callback",
                     "hand_dropped"}
\* the constants bound what TypeOK ranges over
Bounds ==
  /\ depth <= MaxDepth /\ last <= MaxEpoch /\ reqs <= MaxReq /\ nests <= MaxNest /\ tasks <= MaxTask
  /\ \A d \in Lv : cur[d] <= rid /\ svRec[d] <= rid
  /\ rec <= rid

\* C1, C4, C5: a request's end sent the wake of the epoch one of its row writes kept or one of its tasks handed over
Sent == "unsent" \notin bad
\* C2, C5: a request's end wakes only for an epoch of its own
NoStrayWake == "stray" \notin bad
\* C5: a nested request's end leaves the epoch of the request below as it was
OuterKept == "outer_lost" \notin bad
\* C1, C4: between requests no thread of the transaction holds an epoch
AllClear == pc = "idle" => seen = 0 /\ pseen = 0 /\ ppc = "off"
\* C3: a request sees only its own waits
RecFresh == IF pc = "idle" THEN rec = 0 ELSE rec \in {0, cur[depth]}

\* the epoch e of level d, if still due, is where the end of level d will find it
Held(d, e) ==
  \/ d = depth /\ pc \in {"run", "w_cas"} /\ seen = e
  \/ d = depth /\ pc = "e_send" /\ loc = e
  \/ d < depth /\ svSeen[d + 1] = e

Shape ==
  /\ (pc = "idle") <=> (depth = 0)
  /\ pc = "e_reset" => depth = 1
  /\ pc = "e_restore" => depth > 1
  /\ pc \notin {"w_cas", "e_send"} => loc = 0
  /\ rid = reqs + nests /\ last >= due
Tags ==
  /\ (seen = 0) <=> (slvl = 0)
  /\ (seen = 0) <=> (skind = 0)
  /\ slvl <= depth
  /\ pc = "e_send" => /\ (loc = 0) <=> (llvl = 0)
                      /\ (loc = 0) <=> (lkind = 0)
                      /\ llvl <= depth
  /\ pc # "e_send" => llvl = 0 /\ lkind = 0
  /\ \A d \in Lv : /\ (svSeen[d] = 0) <=> (svLvl[d] = 0)
                   /\ (svSeen[d] = 0) <=> (svKind[d] = 0)
                   /\ svLvl[d] < d
                   /\ d > depth => svSeen[d] = 0 /\ svRec[d] = 0 /\ cur[d] = 0
  /\ svSeen[1] = 0 /\ svRec[1] = 0
Epochs ==
  /\ seen <= last /\ loc <= last /\ pseen <= last /\ ploc <= last
  /\ \A d \in Lv : svSeen[d] <= last /\ own[d] <= last /\ hnd[d] <= last
Pool ==
  /\ ppc # "off" => plvl >= 1 /\ plvl <= depth
  /\ ppc = "off" => plvl = 0 /\ pseen = 0 /\ ploc = 0
  /\ ppc = "run" => ploc = 0
  /\ ppc = "end" => pseen = 0
  /\ pc \in {"e_send", "e_restore", "e_reset"} /\ ppc # "off" => plvl < depth
  /\ pc = "idle" => seen = 0
  /\ pc \in {"e_send", "e_restore", "e_reset"} => seen = 0 \/ (skind = 2 /\ slvl < depth)
Carried ==
  \A d \in Lv : d <= depth =>
     /\ own[d] # 0 /\ due = own[d] => Held(d, own[d]) /\ ~(d = depth /\ pc \in {"e_restore", "e_reset"})
     /\ hnd[d] # 0 /\ due = hnd[d] => Held(d, hnd[d]) /\ ~(d = depth /\ pc \in {"e_restore", "e_reset"})
\* an epoch in the session thread belongs to the level it is at, or to a task that ended inside a callback
Levels ==
  /\ seen # 0 /\ skind = 1 => slvl = depth
  /\ pc = "e_send" /\ loc # 0 /\ lkind = 1 => llvl = depth
  /\ \A d \in Lv : d <= depth /\ svSeen[d] # 0 /\ svKind[d] = 1 => svLvl[d] = d - 1
Recs ==
  /\ \A d \in Lv : d <= depth /\ d > 1 => svRec[d] \in {0, cur[d - 1]}

IndInv ==
  /\ TypeOK
  /\ Bounds
  /\ Sent
  /\ NoStrayWake
  /\ OuterKept
  /\ AllClear
  /\ RecFresh
  /\ Shape
  /\ Tags
  /\ Epochs
  /\ Pool
  /\ Carried
  /\ Levels
  /\ Recs

\* witnesses
NotOuterWake == "outer_wake" \notin ev
NotNestedWake == "nested_wake" \notin ev
NotHanded == "handed" \notin ev
NotHandedInCallback == "handed_in_callback" \notin ev
NotTaskWakeInCallback == "task_wake_in_callback" \notin ev
NotHandDropped == "hand_dropped" \notin ev

CInit ==
  /\ MaxEpoch \in 1..3 /\ MaxReq \in 1..3 /\ MaxNest \in 0..3 /\ MaxDepth \in 1..3 /\ MaxTask \in 0..2
  /\ StrictC5 = FALSE /\ Mutant = "none"
=============================================================================
