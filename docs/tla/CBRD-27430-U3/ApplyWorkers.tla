---------------------------- MODULE ApplyWorkers ----------------------------
(* The sessions of one log applier in the server, since develop's applier applies in parallel (CBRD-27508,
   workspace #748). develop's applylogdb runs a coordinator, ha_apply_worker_count workers and an apply info
   thread, each on a client connection of its own (db_restart_sub). In the fold the applier is a thread group of
   the server (ADR 0083 decision 11): each of those threads opens a session of the server of its own
   (log_applier.c la_run_session_begin, driver_session.cpp internal_session_begin), and a stop request of the group
   interrupts the transaction of every session the group knows (server_support.c css_ha_group_request_stop,
   css_ha_group_add_tran_index). A worker applies a committed transaction of the master (a task) in its own
   transaction; the coordinator retires the tasks in commit order and the position it stores in _db_ha_apply_info
   (by itself or through the apply info thread) never passes a task that is not retired. MAP.md has the claims. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    Workers,      \* the workers of the applier
    \* @type: Int;
    MaxTasks,     \* the tasks the coordinator hands out
    \* @type: Str;
    Mutant        \* "none", "add_no_check" (a session that registers after the stop is not interrupted),
                  \* "skip_interrupted" (an item the stop interrupted is skipped as a failed item, develop's branch
                  \* for an item error, and its task commits), "end_before_join" (the group ends with sessions of
                  \* the workers still open), "coordinator_only" (the stop interrupts the coordinator's session alone,
                  \* as before the workers)

\* the coordinator's session, the apply info thread's, and the workers'
Sessions == {"coord", "info"} \cup Workers
Tasks == 1..MaxTasks

VARIABLES
    \* @type: Bool;
    stop,         \* group->stop of the applier's group
    \* @type: Str;
    grp,          \* the group: "run" (in the server's table), "ended" (out of it, its end told to cub_master)
    \* @type: Str;
    cpc,          \* the coordinator: "run", "joining" (saw the stop, the queues are shut, it joins its threads)
    \* @type: Str -> Str;
    sess,         \* a session: "none" (its thread has not begun it), "opening" (begun, its transaction not yet known
                  \* to the group), "open", "closed"
    \* @type: Str -> Bool;
    regd,         \* the session's transaction is in the group's list (tran_indexes)
    \* @type: Str -> Bool;
    intr,         \* the interrupt flag of the session's transaction
    \* @type: Str -> Bool;
    wait,         \* the session waits for a lock
    \* @type: Int -> Str;
    task,         \* "queued", "running", "done" (committed whole), "failed" (rolled back), "lost" (committed without
                  \* an item the stop interrupted: mutant skip_interrupted)
    \* @type: Int -> Str;
    owner,        \* the worker a task was taken by, "none" before
    \* @type: Int;
    retired,      \* the tasks 1..retired are retired, in commit order
    \* @type: Int;
    stored        \* the position stored in _db_ha_apply_info: tasks 1..stored

vars == <<stop, grp, cpc, sess, regd, intr, wait, task, owner, retired, stored>>

Init ==
    /\ stop = FALSE /\ grp = "run" /\ cpc = "run"
    /\ sess = [s \in Sessions |-> IF s = "coord" THEN "open" ELSE "none"]
    /\ regd = [s \in Sessions |-> s = "coord"]
    /\ intr = [s \in Sessions |-> FALSE]
    /\ wait = [s \in Sessions |-> FALSE]
    /\ task = [t \in Tasks |-> "queued"]
    /\ owner = [t \in Tasks |-> "none"]
    /\ retired = 0 /\ stored = 0

\* a thread of the run begins its session (internal_session_begin), or cannot and steps out (la_worker_startup_failed)
Begin(s) ==
    /\ sess[s] = "none"
    /\ \/ sess' = [sess EXCEPT ![s] = "opening"]
       \/ sess' = [sess EXCEPT ![s] = "closed"]
    /\ UNCHANGED <<stop, grp, cpc, regd, intr, wait, task, owner, retired, stored>>

\* css_ha_group_add_tran_index: one section of the group's mutex, which a stop that came first answers at once
Register(s) ==
    /\ sess[s] = "opening"
    /\ sess' = [sess EXCEPT ![s] = "open"]
    /\ regd' = [regd EXCEPT ![s] = TRUE]
    /\ intr' = [intr EXCEPT ![s] = intr[s] \/ (stop /\ Mutant /= "add_no_check")]
    /\ UNCHANGED <<stop, grp, cpc, wait, task, owner, retired, stored>>

\* cub_master's stop: the flag and the interrupt of the transactions the group knows (css_ha_group_request_stop)
StopRequest ==
    /\ ~stop /\ grp = "run"
    /\ stop' = TRUE
    /\ intr' = [s \in Sessions |-> intr[s] \/ (regd[s] /\ (Mutant /= "coordinator_only" \/ s = "coord"))]
    /\ UNCHANGED <<grp, cpc, sess, regd, wait, task, owner, retired, stored>>

\* a worker takes a task from its queue; the queues are shut once the coordinator joins its threads
Take(w, t) ==
    /\ cpc = "run" /\ sess[w] = "open"
    /\ task[t] = "queued"
    /\ ~\E u \in Tasks : task[u] = "running" /\ owner[u] = w
    /\ task' = [task EXCEPT ![t] = "running"]
    /\ owner' = [owner EXCEPT ![t] = w]
    /\ UNCHANGED <<stop, grp, cpc, sess, regd, intr, wait, retired, stored>>

\* the item a worker applies waits for a lock held by a transaction it cannot count on (another worker's, a user's)
LockWait(w, t) ==
    /\ task[t] = "running" /\ owner[t] = w /\ ~wait[w] /\ ~intr[w]
    /\ wait' = [wait EXCEPT ![w] = TRUE]
    /\ UNCHANGED <<stop, grp, cpc, sess, regd, intr, task, owner, retired, stored>>

\* the interrupt ends the wait
Wake(s) ==
    /\ wait[s] /\ intr[s]
    /\ wait' = [wait EXCEPT ![s] = FALSE]
    /\ UNCHANGED <<stop, grp, cpc, sess, regd, intr, task, owner, retired, stored>>

\* the worker ends the task's transaction: an interrupted item fails the task and rolls its transaction back
\* (la_apply_repl_log, ER_INTERRUPTED with the stop), unless it is skipped as a failed item (mutant)
Apply(w, t) ==
    /\ task[t] = "running" /\ owner[t] = w /\ ~wait[w]
    /\ task' = [task EXCEPT ![t] = IF ~intr[w] THEN "done"
                                    ELSE IF Mutant = "skip_interrupted" THEN "lost" ELSE "failed"]
    /\ UNCHANGED <<stop, grp, cpc, sess, regd, intr, wait, owner, retired, stored>>

\* the coordinator retires the next task in commit order; a failed one stops it (la_coordinator_collect_and_retire)
Retire ==
    /\ retired < MaxTasks
    /\ task[retired + 1] \in {"done", "lost"}
    /\ retired' = retired + 1
    /\ UNCHANGED <<stop, grp, cpc, sess, regd, intr, wait, task, owner, stored>>

\* a store of the retired position, by the apply info thread or by the coordinator; a store in an interrupted
\* transaction fails, and the coordinator stores nothing after a stop (ADR 0083 decision 53)
Store(s) ==
    /\ s \in {"coord", "info"} /\ sess[s] = "open" /\ ~intr[s]
    /\ s = "coord" => ~stop
    /\ stored' = retired
    /\ UNCHANGED <<stop, grp, cpc, sess, regd, intr, wait, task, owner, retired>>

\* the coordinator sees the stop, shuts the queues and joins its threads (la_stop_apply_workers)
CoordSeesStop ==
    /\ cpc = "run" /\ stop
    /\ cpc' = "joining"
    /\ UNCHANGED <<stop, grp, sess, regd, intr, wait, task, owner, retired, stored>>

\* a thread of the run ends its session (la_run_session_end): its transaction leaves the group's list
Close(s) ==
    /\ s /= "coord" /\ cpc = "joining"
    /\ sess[s] = "open" /\ ~wait[s]
    /\ ~\E t \in Tasks : task[t] = "running" /\ owner[t] = s
    /\ sess' = [sess EXCEPT ![s] = "closed"]
    /\ regd' = [regd EXCEPT ![s] = FALSE]
    /\ UNCHANGED <<stop, grp, cpc, intr, wait, task, owner, retired, stored>>

\* the coordinator's session ends once it joined every thread, then the group leaves the table and its end is told
\* (ADR 0083 decision 42); mutant end_before_join does not wait for the workers
CoordClose ==
    /\ cpc = "joining" /\ sess["coord"] = "open"
    /\ Mutant /= "end_before_join" => \A s \in Sessions \ {"coord"} : sess[s] = "closed"
    /\ sess' = [sess EXCEPT !["coord"] = "closed"]
    /\ regd' = [regd EXCEPT !["coord"] = FALSE]
    /\ UNCHANGED <<stop, grp, cpc, intr, wait, task, owner, retired, stored>>

GroupEnd ==
    /\ grp = "run" /\ sess["coord"] = "closed"
    /\ grp' = "ended"
    /\ UNCHANGED <<stop, cpc, sess, regd, intr, wait, task, owner, retired, stored>>

\* the applier is gone: nothing of it takes a step any more
Finished ==
    /\ grp = "ended"
    /\ UNCHANGED vars

Next ==
    \/ \E s \in Sessions : Begin(s) \/ Register(s) \/ Wake(s) \/ Store(s) \/ Close(s)
    \/ StopRequest
    \/ \E w \in Workers, t \in Tasks : Take(w, t) \/ LockWait(w, t) \/ Apply(w, t)
    \/ Retire \/ CoordSeesStop \/ CoordClose \/ GroupEnd
    \/ Finished

\* every step of the applier's threads runs when it can; the stop itself and a lock wait are not owed
Fairness ==
    /\ \A s \in Sessions : WF_vars(Begin(s)) /\ WF_vars(Register(s)) /\ WF_vars(Wake(s)) /\ WF_vars(Close(s))
    /\ \A w \in Workers, t \in Tasks : WF_vars(Apply(w, t))
    /\ WF_vars(Retire) /\ WF_vars(CoordSeesStop) /\ WF_vars(CoordClose) /\ WF_vars(GroupEnd)

Spec == Init /\ [][Next]_vars
LiveSpec == Spec /\ Fairness

TypeOK ==
    /\ stop \in BOOLEAN /\ grp \in {"run", "ended"} /\ cpc \in {"run", "joining"}
    /\ sess \in [Sessions -> {"none", "opening", "open", "closed"}]
    /\ regd \in [Sessions -> BOOLEAN] /\ intr \in [Sessions -> BOOLEAN] /\ wait \in [Sessions -> BOOLEAN]
    /\ task \in [Tasks -> {"queued", "running", "done", "failed", "lost"}]
    /\ owner \in [Tasks -> Workers \cup {"none"}]
    /\ retired \in 0..MaxTasks /\ stored \in 0..MaxTasks

\* W1: the stored position never passes a task whose changes are not all committed: a restart from it misses none
StoredApplied == \A t \in Tasks : t <= stored => task[t] = "done"

\* W4: a task commits all its items or none: the applied-tx marker it commits with (LA_APPLIED_TX_MARKER_NAME) makes
\* a restart skip it, so an item left out of its commit would never be applied
TaskAtomic == \A t \in Tasks : task[t] /= "lost"

\* W2: the group ends only after every session of its applier ended (ADR 0083 decision 42)
EndAfterSessions == grp = "ended" => \A s \in Sessions : sess[s] = "closed"

\* W3: a stopped applier ends, whatever its sessions wait for (ADR 0083 decision 33)
StopEnds == stop ~> grp = "ended"

\* the invariant that makes W1 and W2 inductive: after the stop, every registered session is interrupted
IndInv ==
    /\ TypeOK
    /\ StoredApplied
    /\ EndAfterSessions
    /\ stored <= retired
    /\ \A t \in Tasks : t <= retired => task[t] = "done"
    /\ TaskAtomic
    /\ \A s \in Sessions : regd[s] <=> sess[s] = "open"
    /\ \A s \in Sessions : intr[s] => stop
    /\ \A s \in Sessions : (stop /\ regd[s]) => intr[s]
    /\ \A s \in Sessions : wait[s] => (s \in Workers /\ sess[s] = "open"
                                       /\ \E t \in Tasks : task[t] = "running" /\ owner[t] = s)
    /\ \A t \in Tasks : task[t] = "queued" <=> owner[t] = "none"
    /\ \A t \in Tasks : task[t] = "running" => (owner[t] \in Workers /\ sess[owner[t]] = "open")
    /\ \A t, u \in Tasks : (t /= u /\ task[t] = "running" /\ task[u] = "running") => owner[t] /= owner[u]
    /\ sess["coord"] \in {"open", "closed"}
    /\ sess["coord"] = "closed" => (cpc = "joining" /\ \A s \in Sessions : sess[s] = "closed")
    /\ cpc = "joining" => stop
    /\ grp = "run" \/ sess["coord"] = "closed"

\* Apalache: the states IndInv allows, with the constants of the cfg
CInit ==
    /\ Workers = {"w1", "w2"}
    /\ MaxTasks = 2
    /\ Mutant = "none"

\* witnesses: a run where the stop meets a worker in a lock wait and the group still ends; one that stores a task
WitnessStoppedInWait == ~(stop /\ \E s \in Workers : wait[s] /\ intr[s])
WitnessStored == stored = 0
WitnessLateRegister == ~(\E s \in Workers : regd[s] /\ intr[s] /\ sess[s] = "open" /\ cpc = "run" /\ stop)
=============================================================================
