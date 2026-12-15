-------------------------------- MODULE Seats --------------------------------
(* The seats of CAS fold servers once each server, not the broker, bounds its attached sessions (#672, I4; ADR 0084
   decision 1 as corrected 2026-12-14).  max_clients (MaxN) bounds the sessions attached to a connection of one server
   — each holding a session thread — summed over every broker; MAX_NUM_APPL_SERVER bounds nothing.  A kept session (a
   yield, an ON connection that dropped, #689) holds no seat and their number has no bound, as on develop.

   One broker fronts two databases (DbA and the rest).  A handoff takes a seat of its database's server at the
   handoff (css_increment_num_conn_fold under css_Conn_rule_lock).  A server whose seats are full refuses the handoff
   with the generation of its seat hints and yields an idle attached session of KEEP_CONNECTION=AUTO (the session's
   connection closes, the session is kept, its seat goes back).  The broker parks the refused connection in that
   database's wait list (D9, grill round 3 Q13 (a)): a connection to the other database goes on.  Every seat given
   back bumps the server's hint generation and sends the hint to every broker (a hint only after a refusal loses
   the connections parked behind a refused one without a try: Seats.live-2 found it); an idle session yields only
   while a refusal is newer than the last hint (manager.seats_wanted, wanted); a parked connection whose database's generation moved
   past the one it saw tries again.  At its deadline (60 s, fixed) it tries once more and is refused
   only if the seats are still full.  A resume is a connection like any other.

   The DBA reserve (#671) is left to docs/tla/CBRD-27430-reserve. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Drivers, DbA, MaxN, MaxRounds, MaxGen, Mutant
ASSUME Assm == /\ DbA \subseteq Drivers /\ MaxN \in 1..3 /\ MaxRounds \in 1..4 /\ MaxGen \in 1..8
               /\ Mutant \in {"none", "yield_keeps_seat", "admit_over", "no_yield", "yield_busy", "claim_takes_seat",
                              "detach_keeps_seat", "deadline_no_try", "late_gen", "one_queue", "close_leaves_session",
                              "no_pass_on"}
\* apalache-type: Drivers Set(Str)
\* apalache-type: DbA Set(Str)
\* apalache-type: MaxN Int
\* apalache-type: MaxRounds Int
\* apalache-type: MaxGen Int
\* apalache-type: Mutant Str
\* apalache-type: used Str -> Int
\* apalache-type: gen Str -> Int
\* apalache-type: ks Str -> Str
\* apalache-type: conn Str -> Str
\* apalache-type: seen Str -> Int
\* apalache-type: last Str -> Bool
\* apalache-type: idle Str -> Bool
\* apalache-type: rounds Str -> Int
\* apalache-type: badYield Bool
\* apalache-type: badRefuse Bool
\* apalache-type: badCross Bool
\* apalache-type: resumed Bool
\* apalache-type: yieldedFor Bool
\* apalache-type: timedOut Bool
\* apalache-type: wanted Str -> Bool
\* apalache-type: waited Str -> Bool

(* conn: none; try (the handoff is on its way to the server); refused (the server's refusal, with its hint generation,
   on its way back); wait (parked in its database's wait list); adm (seat taken, ACK not yet out); run (its thread runs
   it) *)
VARIABLES used,    \* per database: css_Conn_rules normal seats in use
  gen,             \* per database: the server's seat hint generation (bumped with every seat given back)
  ks,              \* the driver's session: none, attached (its connection runs it), kept (no connection)
  conn,            \* the driver's connection
  seen,            \* the hint generation a refused or parked connection waits to see pass
  last,            \* the connection's deadline passed: its next try is its last
  idle,            \* the attached session is idle (yieldable)
  rounds,          \* connections each driver made
  badYield,        \* ghost: a busy session was yielded
  badRefuse,       \* ghost: a connection refused at its deadline while a seat of its database was free
  badCross,        \* ghost: a connection parked behind the other database's wait list
  resumed,         \* ghost: a kept session was resumed
  yieldedFor,      \* ghost: a session was yielded for a refused handoff
  timedOut,        \* ghost: a connection was refused at its deadline
  wanted,          \* per database: a handoff was refused since the server's last hint (manager.seats_wanted)
  waited           \* the connection waited in the list (pending_job.waiting): its ACK passes the turn on

vars == <<used, gen, ks, conn, seen, last, idle, rounds, badYield, badRefuse, badCross, resumed, yieldedFor, timedOut,
          wanted, waited>>
\* @type: <<Bool, Bool, Bool, Bool, Bool, Bool>>;
ghosts == <<badYield, badRefuse, badCross, resumed, yieldedFor, timedOut>>

DBs == {"A", "B"}
Db(d) == IF d \in DbA THEN "A" ELSE "B"
Seated == {d \in Drivers : conn[d] \in {"adm", "run"}}
SeatedOf(x) == {d \in Seated : Db(d) = x}
WaitingOf(x) == {d \in Drivers : conn[d] \in {"refused", "wait"} /\ Db(d) = x}
Yieldable(x) == {d \in Drivers : Db(d) = x /\ ks[d] = "attached" /\ conn[d] = "run" /\ idle[d]}

Init == /\ used = [x \in DBs |-> 0]
        /\ gen = [x \in DBs |-> 0]
        /\ ks = [d \in Drivers |-> "none"]
        /\ conn = [d \in Drivers |-> "none"]
        /\ seen = [d \in Drivers |-> 0]
        /\ last = [d \in Drivers |-> FALSE]
        /\ idle = [d \in Drivers |-> FALSE]
        /\ rounds = [d \in Drivers |-> 0]
        /\ badYield = FALSE /\ badRefuse = FALSE /\ badCross = FALSE /\ resumed = FALSE /\ yieldedFor = FALSE
        /\ timedOut = FALSE
        /\ wanted = [x \in DBs |-> FALSE] /\ waited = [d \in Drivers |-> FALSE]

\* a seat given back: the count and the hint (one css_Conn_rule_lock section; the hint is sent after it)
\* @type: (Str -> Int, Str) => Str -> Int;
Bump(g, x) == [g EXCEPT ![x] = IF @ < MaxGen THEN @ + 1 ELSE 1]

(* brd_dispatch_job: a new connection is sent to its database's server unless that database already has a wait list
   (one_queue: unless any database has one) *)
Connect(d) ==
  /\ conn[d] = "none" /\ rounds[d] < MaxRounds
  /\ rounds' = [rounds EXCEPT ![d] = @ + 1]
  /\ LET blocked == IF Mutant = "one_queue" THEN \E x \in DBs : WaitingOf(x) # {} ELSE WaitingOf(Db(d)) # {} IN
     /\ conn' = [conn EXCEPT ![d] = IF blocked THEN "wait" ELSE "try"]
     /\ seen' = [seen EXCEPT ![d] = gen[Db(d)]]
     /\ badCross' = (badCross \/ (blocked /\ WaitingOf(Db(d)) = {}))
     /\ waited' = [waited EXCEPT ![d] = blocked]
  /\ UNCHANGED <<used, gen, ks, last, idle, badYield, badRefuse, resumed, yieldedFor, timedOut, wanted>>

(* adoption.cpp handle_handoff on the server: a free seat is taken; else HANDOFF_REJECT with the hint generation,
   or the refusal for good at the connection's last try *)
Try(d) ==
  /\ conn[d] = "try"
  /\ LET x == Db(d) IN
     IF used[x] < MaxN \/ Mutant = "admit_over"
     THEN /\ used' = [used EXCEPT ![x] = @ + 1] /\ conn' = [conn EXCEPT ![d] = "adm"]
          /\ UNCHANGED <<seen, last, timedOut, wanted, waited>>
     ELSE IF last[d]
     THEN /\ conn' = [conn EXCEPT ![d] = "none"] /\ last' = [last EXCEPT ![d] = FALSE] /\ timedOut' = TRUE
          /\ wanted' = [wanted EXCEPT ![x] = TRUE] /\ waited' = [waited EXCEPT ![d] = FALSE]
          /\ UNCHANGED <<used, seen>>
     ELSE /\ conn' = [conn EXCEPT ![d] = "refused"] /\ seen' = [seen EXCEPT ![d] = gen[x]]
          /\ wanted' = [wanted EXCEPT ![x] = TRUE]
          /\ UNCHANGED <<used, last, timedOut, waited>>
  /\ UNCHANGED <<gen, ks, idle, rounds, badYield, badRefuse, badCross, resumed, yieldedFor>>

(* the broker reads the refusal and parks the connection in its database's wait list; late_gen: it takes the hint
   generation current when it parks instead of the one the refusal carried *)
Park(d) ==
  /\ conn[d] = "refused"
  /\ conn' = [conn EXCEPT ![d] = "wait"]
  /\ seen' = IF Mutant = "late_gen" THEN [seen EXCEPT ![d] = gen[Db(d)]] ELSE seen
  /\ waited' = [waited EXCEPT ![d] = TRUE]
  /\ UNCHANGED <<used, gen, ks, last, idle, rounds, wanted>> /\ UNCHANGED ghosts

(* a hint newer than the one the parked connection saw: it tries again *)
Wake(d) ==
  /\ conn[d] = "wait" /\ gen[Db(d)] # seen[d]
  /\ conn' = [conn EXCEPT ![d] = "try"]
  /\ UNCHANGED <<used, gen, ks, seen, last, idle, rounds, wanted, waited>> /\ UNCHANGED ghosts

(* the deadline: one last try (deadline_no_try: refused without it) *)
Deadline(d) ==
  /\ conn[d] = "wait"
  /\ IF Mutant = "deadline_no_try"
     \* dead-ok: Deadline's refusal without a last try: the `deadline_no_try` mutant only.
     THEN /\ conn' = [conn EXCEPT ![d] = "none"] /\ timedOut' = TRUE
          /\ badRefuse' = (badRefuse \/ used[Db(d)] < MaxN)
          /\ UNCHANGED last
     ELSE /\ conn' = [conn EXCEPT ![d] = "try"] /\ last' = [last EXCEPT ![d] = TRUE]
          /\ UNCHANGED <<timedOut, badRefuse>>
  /\ UNCHANGED <<used, gen, ks, seen, idle, rounds, badYield, badCross, resumed, yieldedFor, wanted, waited>>

(* the server yields an idle AUTO session for a refused handoff of its database (the YIELD_TRY decided inside the
   server): the session's connection closes, the session is kept, the seat goes back with its hint *)
Yield(e) ==
  /\ LET x == Db(e) IN
     /\ WaitingOf(x) # {} /\ wanted[x] /\ used[x] = MaxN /\ Mutant # "no_yield"
     /\ ks[e] = "attached" /\ conn[e] = "run" /\ (idle[e] \/ Mutant = "yield_busy")
     /\ badYield' = (badYield \/ ~idle[e]) /\ yieldedFor' = TRUE
     /\ ks' = [ks EXCEPT ![e] = "kept"] /\ conn' = [conn EXCEPT ![e] = "none"] /\ idle' = [idle EXCEPT ![e] = FALSE]
     /\ used' = IF Mutant = "yield_keeps_seat" THEN used ELSE [used EXCEPT ![x] = @ - 1]
     /\ gen' = Bump(gen, x) /\ wanted' = [wanted EXCEPT ![x] = FALSE]
  /\ UNCHANGED <<seen, last, rounds, badRefuse, badCross, resumed, timedOut, waited>>

\* a connection ends and gives its seat back, with the hint
GiveBack(d) == /\ used' = [used EXCEPT ![Db(d)] = @ - 1] /\ gen' = Bump(gen, Db(d))
               /\ wanted' = [wanted EXCEPT ![Db(d)] = FALSE] /\ waited' = [waited EXCEPT ![d] = FALSE]
               /\ conn' = [conn EXCEPT ![d] = "none"]

(* the ACK did not go out: the admission is undone *)
Undo(d) ==
  /\ conn[d] = "adm" /\ GiveBack(d) /\ last' = [last EXCEPT ![d] = FALSE]
  /\ UNCHANGED <<ks, seen, idle, rounds>> /\ UNCHANGED ghosts

(* the ACK: a connection that waited passes the turn to one parked connection of its database (seat_pass_on): one that
   joined the list behind it without a try is unknown to the server until it tries *)
Ack(d) ==
  /\ conn[d] = "adm"
  /\ last' = [last EXCEPT ![d] = FALSE] /\ waited' = [waited EXCEPT ![d] = FALSE]
  /\ IF waited[d] /\ Mutant # "no_pass_on" /\ \E e \in Drivers : conn[e] = "wait" /\ Db(e) = Db(d)
     THEN \E e \in Drivers : /\ conn[e] = "wait" /\ Db(e) = Db(d)
                             \* dead-ok: the pass-on of `Ack`: it needs a connection that waited to be admitted while another of its database waits, which tak...
                             /\ conn' = [conn EXCEPT ![d] = "run", ![e] = "try"]
     ELSE conn' = [conn EXCEPT ![d] = "run"]
  /\ UNCHANGED <<used, gen, ks, seen, idle, rounds, wanted>> /\ UNCHANGED ghosts

(* driver_session_run after db_info: the claim of the driver's kept session (session_claim_kept_context), or a new
   session; ok is the login's verdict — a failed resume leaves the session kept and the connection ends with its seat *)
Claim(d, ok) ==
  /\ conn[d] = "run" /\ ks[d] # "attached"
  /\ UNCHANGED <<seen, last, rounds, badYield, badRefuse, badCross, yieldedFor, timedOut>>
  /\ IF ok
     THEN /\ resumed' = (resumed \/ ks[d] = "kept")
          /\ ks' = [ks EXCEPT ![d] = "attached"] /\ idle' = [idle EXCEPT ![d] = FALSE]
          \* claim_takes_seat: the claim takes a seat for the kept session besides the connection's own
          /\ used' = IF Mutant = "claim_takes_seat" /\ ks[d] = "kept" THEN [used EXCEPT ![Db(d)] = @ + 1] ELSE used
          /\ UNCHANGED <<conn, gen, wanted, waited>>
     ELSE /\ GiveBack(d) /\ UNCHANGED <<ks, idle, resumed>>

(* the driver's requests: idle at a request boundary out of a transaction, busy with the next *)
GoIdle(d) ==
  /\ ks[d] = "attached" /\ conn[d] = "run" /\ ~idle[d]
  /\ idle' = [idle EXCEPT ![d] = TRUE]
  /\ UNCHANGED <<used, gen, ks, conn, seen, last, rounds, wanted, waited>> /\ UNCHANGED ghosts
GoBusy(d) ==
  /\ ks[d] = "attached" /\ conn[d] = "run" /\ idle[d]
  /\ idle' = [idle EXCEPT ![d] = FALSE]
  /\ UNCHANGED <<used, gen, ks, conn, seen, last, rounds, wanted, waited>> /\ UNCHANGED ghosts

(* the driver closes or its socket fails: the session ends with its seat *)
Close(d) ==
  /\ ks[d] = "attached" /\ conn[d] = "run" /\ GiveBack(d)
  \* close_leaves_session: the connection ends but its session stays attached
  /\ ks' = IF Mutant = "close_leaves_session" THEN ks ELSE [ks EXCEPT ![d] = "none"]
  /\ idle' = [idle EXCEPT ![d] = FALSE]
  /\ UNCHANGED <<seen, last, rounds>> /\ UNCHANGED ghosts

(* `cubrid broker reset` yields an idle AUTO session; an ON connection drops (#689): kept, and the seat goes back *)
Detach(d) ==
  /\ ks[d] = "attached" /\ conn[d] = "run"
  /\ IF Mutant = "detach_keeps_seat"
     \* dead-ok: Detach's kept seat: the `detach_keeps_seat` mutant only.
     THEN /\ conn' = [conn EXCEPT ![d] = "none"] /\ UNCHANGED <<used, gen, wanted, waited>>
     ELSE GiveBack(d)
  /\ ks' = [ks EXCEPT ![d] = "kept"] /\ idle' = [idle EXCEPT ![d] = FALSE]
  /\ UNCHANGED <<seen, last, rounds>> /\ UNCHANGED ghosts

(* the session-control daemon: session_state_timeout ran out on a kept session (no seat to give back) *)
Expire(d) ==
  /\ ks[d] = "kept"
  /\ ks' = [ks EXCEPT ![d] = "none"]
  /\ UNCHANGED <<used, gen, conn, seen, last, idle, rounds, wanted, waited>> /\ UNCHANGED ghosts

(* every driver made its connections and none is in flight: the run is over (not a deadlock) *)
Done == /\ \A d \in Drivers : rounds[d] = MaxRounds /\ conn[d] = "none"
        /\ UNCHANGED vars

Next == \/ Done
        \/ \E d \in Drivers : \/ Connect(d) \/ Try(d) \/ Park(d) \/ Wake(d) \/ Deadline(d) \/ Yield(d) \/ Undo(d)
                              \/ Ack(d) \/ Claim(d, TRUE) \/ Claim(d, FALSE) \/ GoIdle(d) \/ GoBusy(d) \/ Close(d)
                              \/ Detach(d) \/ Expire(d)

(* liveness: the server's and the broker's steps are weakly fair; the drivers, the deadline and the reset are not *)
Fair == \A d \in Drivers : WF_vars(Try(d)) /\ WF_vars(Park(d)) /\ WF_vars(Wake(d)) /\ WF_vars(Yield(d))
                           /\ WF_vars(Ack(d))
Spec == Init /\ [][Next]_vars
LiveSpec == Spec /\ Fair

-----------------------------------------------------------------------------
TypeOK == /\ used \in [DBs -> 0..4] /\ \A x \in DBs : used[x] <= MaxN + 1
          /\ gen \in [DBs -> 0..8] /\ \A x \in DBs : gen[x] <= MaxGen
          /\ ks \in [Drivers -> {"none", "attached", "kept"}]
          /\ conn \in [Drivers -> {"none", "try", "refused", "wait", "adm", "run"}]
          /\ seen \in [Drivers -> 0..8]
          /\ last \in [Drivers -> BOOLEAN]
          /\ idle \in [Drivers -> BOOLEAN]
          /\ rounds \in [Drivers -> 0..4] /\ \A d \in Drivers : rounds[d] <= MaxRounds
          /\ badYield \in BOOLEAN /\ badRefuse \in BOOLEAN /\ badCross \in BOOLEAN /\ resumed \in BOOLEAN
          /\ yieldedFor \in BOOLEAN /\ timedOut \in BOOLEAN /\ wanted \in [DBs -> BOOLEAN]
          /\ waited \in [Drivers -> BOOLEAN]

(* C1: every seat in use belongs to exactly one connection of its database (an attached session's, or one between its
   admission and its claim), there are never more than max_clients per server, and a kept session holds none *)
Seats == \A x \in DBs : used[x] = Cardinality(SeatedOf(x)) /\ used[x] <= MaxN

(* C2: only an idle session is yielded *)
YieldIdleOnly == ~badYield

(* C3: a connection is refused at its deadline only while every seat of its database is taken *)
NoEarlyRefuse == ~badRefuse

(* C4: the session threads never outnumber the seats; a parked connection holds no thread *)
ThreadBound == \A x \in DBs : Cardinality(SeatedOf(x)) <= MaxN

(* C5: an attached session has its connection *)
AttachedRuns == \A d \in Drivers : ks[d] = "attached" => conn[d] = "run"

(* C6: a connection waits only behind its own database's wait list, never behind another database's *)
NoCrossBlock == ~badCross

(* C7 (liveness): a parked connection is never stuck while a seat of its database is free — it gets a seat, unless
   its deadline (an environment step) ends it first or every seat is held by a busy session.  A lost hint leaves it
   parked with a free seat until its deadline. *)
NothingToDo(x) == Yieldable(x) = {} /\ used[x] = MaxN
WaitEnds == \A d \in Drivers : conn[d] = "wait" ~> (conn[d] \in {"adm", "run", "none"} \/ NothingToDo(Db(d)))

IndInv == /\ TypeOK
          /\ Seats
          /\ YieldIdleOnly
          /\ NoEarlyRefuse
          /\ ThreadBound
          /\ AttachedRuns
          /\ NoCrossBlock
          /\ \A d \in Drivers : idle[d] => ks[d] = "attached"
          /\ \A d \in Drivers : last[d] => conn[d] \in {"try", "adm"}

\* Apalache: the inductive check over every value of the integer constants
CInit == /\ Drivers = {"a1", "a2", "b1"} /\ DbA = {"a1", "a2"} /\ Mutant = "none"
         /\ MaxN \in 1..2 /\ MaxRounds \in 1..3 /\ MaxGen \in 1..4

\* witnesses
NotResumed == ~resumed
NotYieldedFor == ~yieldedFor
NotTimedOut == ~timedOut
\* a connection of database B gets in while one of database A is parked
NotCrossedBy == ~\E a \in Drivers, b \in Drivers : Db(a) = "A" /\ Db(b) = "B" /\ conn[a] = "wait" /\ conn[b] = "run"
=============================================================================
