------------------------------ MODULE SessionPool ------------------------------
(* The session thread pool of a CAS fold server (#672 D7; ADR 0084 decision 1).  A handoff needs a thread: it
   takes an idle one from the pool or makes a new one.  A session's thread, once the session ends, clears the
   thread state the session left (TLS) and goes back to the pool, where the next handoff finds it.  Nothing caps
   the pool but the seats: a thread is made only when every thread runs a session.

   The session's token is its thread's kernel thread id (ADR 0064, until I6 #673), so a reused thread hands the
   same token to its next session.  The broker keeps a token table per channel: HANDOFF_ACK (sent by the channel
   thread after the session's thread is registered) adds the token, SESSION_END (sent by the session's thread in
   registry_session_finished, adoption.cpp:1227-1296) removes it.  Both travel on the one channel of the broker,
   in the order they are sent.  The table must hold exactly the tokens of the live sessions once the broker has
   read what was sent.

   The server's stop (adoption manager stop()) refuses new handoffs, ends the running sessions and must end the
   idle pool threads too.  Each action is one section of the mutex that guards what it touches (pool_mutex for the
   pool, registry_mutex for the registry, the channel's send mutex for a message). *)
EXTENDS Naturals, FiniteSets

CONSTANTS Threads, Jobs, Entries, MaxN, Mutant
ASSUME Assm == /\ MaxN \in 1..3
               /\ Mutant \in {"none", "no_tls_reset", "pool_before_end", "stop_skips_idle", "wake_lost",
                              "make_when_idle", "no_trim", "double_take", "entry_per_session"}
               /\ Cardinality(Entries) >= Cardinality(Threads)
\* apalache-type: Threads Set(Str)
\* apalache-type: Jobs Set(Str)
\* apalache-type: Entries Set(Str)
\* apalache-type: MaxN Int
\* apalache-type: Mutant Str
\* apalache-type: thr Str -> Str
\* apalache-type: dirty Str -> Bool
\* apalache-type: given Str -> Str
\* apalache-type: job Str -> Str
\* apalache-type: on Str -> Str
\* apalache-type: q Str -> {n: Int, a: Str, b: Str, c: Str}
\* apalache-type: table Set(Str)
\* apalache-type: stopping Bool
\* apalache-type: badTls Bool
\* apalache-type: reused Bool
\* apalache-type: ent Str -> Str
\* apalache-type: cacheHeap Str -> Str
\* apalache-type: badHeap Bool

(* thr: none (not made), idle (in the pool), start (taken for a handoff), run (runs a session), ending (session
   over, SESSION_END not yet sent), clean (sent, TLS not yet cleared), gone *)
VARIABLES thr,     \* the thread's place
  dirty,           \* the thread holds state of a session it ran (TLS not cleared)
  given,           \* the job the pool handed the thread ("-": none) — the flag the thread waits on
  job,             \* a connection: new, adm (seat taken, thread given), acked, done, refused
  on,              \* the thread a job runs on ("-")
  q,               \* per token: the messages sent and not yet read by the broker, oldest first
  table,           \* the broker's token table
  stopping,        \* the server's stop began
  badTls, reused,  \* ghosts
  ent,             \* the thread entry the thread holds ("-": none) — its private heap
  cacheHeap,       \* the heap a server-side TLS cache of the thread was allocated from ("-": none)
  badHeap          \* ghost: a cache used under an entry whose heap it does not belong to

vars == <<thr, dirty, given, job, on, q, table, stopping, badTls, reused, ent, cacheHeap, badHeap>>
None == "-"
Held == {ent[t] : t \in Threads} \ {None}
Live == {j \in Jobs : job[j] \in {"adm", "acked"}}
Seats == Cardinality(Live)

Init == /\ thr = [t \in Threads |-> "none"]
        /\ dirty = [t \in Threads |-> FALSE]
        /\ given = [t \in Threads |-> None]
        /\ job = [j \in Jobs |-> "new"]
        /\ on = [j \in Jobs |-> None]
        /\ q = [t \in Threads |-> [n |-> 0, a |-> None, b |-> None, c |-> None]]
        /\ table = {}
        /\ stopping = FALSE
        /\ badTls = FALSE /\ reused = FALSE
        /\ ent = [t \in Threads |-> None] /\ cacheHeap = [t \in Threads |-> None] /\ badHeap = FALSE

\* @type: ({n: Int, a: Str, b: Str, c: Str}, Str) => {n: Int, a: Str, b: Str, c: Str};
Push(x, op) == IF x.n = 0 THEN [x EXCEPT !.n = 1, !.a = op]
               ELSE IF x.n = 1 THEN [x EXCEPT !.n = 2, !.b = op]
               ELSE [x EXCEPT !.n = 3, !.c = op]

(* adoption.cpp handle_handoff: the seat (abstracted to MaxN live sessions), then a thread: an idle one from the
   pool, or a new one when the pool is empty *)
Handoff(j, t) ==
  /\ job[j] = "new" /\ ~stopping /\ Seats < MaxN
  /\ \/ /\ thr[t] = "idle"
        \* double_take: the thread is handed over but left on the idle list
        /\ thr' = IF Mutant = "double_take" THEN thr ELSE [thr EXCEPT ![t] = "start"]
        /\ given' = IF Mutant = "wake_lost" THEN given ELSE [given EXCEPT ![t] = j]
        /\ reused' = TRUE
        \* entry_per_session: the reused thread claims an entry again (any free one)
        /\ IF Mutant = "entry_per_session"
           \* dead-ok: Handoff's per-session entry claim: the `entry_per_session` mutant only.
           THEN \E e \in Entries \ Held : ent' = [ent EXCEPT ![t] = e]
           ELSE ent' = ent
     \/ /\ thr[t] = "none" /\ (\A u \in Threads : thr[u] # "idle" \/ Mutant = "make_when_idle")
        /\ thr' = [thr EXCEPT ![t] = "start"] /\ given' = [given EXCEPT ![t] = j]
        /\ reused' = reused
        \* a new thread claims its entry (create_context) and keeps it
        /\ \E e \in Entries \ Held : ent' = [ent EXCEPT ![t] = e]
  /\ job' = [job EXCEPT ![j] = "adm"] /\ on' = [on EXCEPT ![j] = t]
  /\ UNCHANGED <<dirty, q, table, stopping, badTls, cacheHeap, badHeap>>

(* the session's thread wakes on its flag and registers; the channel thread sends HANDOFF_ACK *)
Ack(j) ==
  /\ job[j] = "adm" /\ thr[on[j]] = "start" /\ given[on[j]] = j /\ q[on[j]].n < 3
  /\ LET t == on[j] IN
     /\ thr' = [thr EXCEPT ![t] = "run"]
     /\ badTls' = (badTls \/ dirty[t])
     /\ dirty' = [dirty EXCEPT ![t] = TRUE]
     /\ q' = [q EXCEPT ![t] = Push(@, "ack")]
     \* the session's server half fills or uses a TLS cache from the private heap of the entry it runs with
     /\ badHeap' = (badHeap \/ (cacheHeap[t] # None /\ cacheHeap[t] # ent[t]))
     /\ cacheHeap' = IF cacheHeap[t] = None THEN [cacheHeap EXCEPT ![t] = ent[t]] ELSE cacheHeap
  /\ job' = [job EXCEPT ![j] = "acked"]
  /\ UNCHANGED <<given, on, table, stopping, reused, ent>>

(* the stop refuses a handoff whose ACK is not out: the taken thread goes back *)
Refuse(j) ==
  /\ job[j] = "adm" /\ stopping /\ thr[on[j]] = "start"
  /\ job' = [job EXCEPT ![j] = "refused"] /\ on' = [on EXCEPT ![j] = None]
  /\ thr' = [thr EXCEPT ![on[j]] = "clean"] /\ given' = [given EXCEPT ![on[j]] = None]
  /\ UNCHANGED <<dirty, q, table, stopping, badTls, reused, ent, cacheHeap, badHeap>>

(* the session ends (driver close, or the stop shut its socket): registry_session_finished erases it from the
   registry; SESSION_END goes out next, then the thread clears its TLS and goes back to the pool *)
End(j) ==
  /\ job[j] = "acked" /\ thr[on[j]] = "run"
  /\ job' = [job EXCEPT ![j] = "done"]
  /\ thr' = [thr EXCEPT ![on[j]] = IF Mutant = "pool_before_end" THEN "clean" ELSE "ending"]
  /\ on' = IF Mutant = "pool_before_end" THEN on ELSE [on EXCEPT ![j] = None]
  /\ given' = [given EXCEPT ![on[j]] = None]
  /\ ent' = IF Mutant = "entry_per_session" THEN [ent EXCEPT ![on[j]] = None] ELSE ent
  /\ UNCHANGED <<dirty, q, table, stopping, badTls, reused, cacheHeap, badHeap>>
SendEnd(t) ==
  /\ thr[t] = "ending" /\ q[t].n < 3
  /\ thr' = [thr EXCEPT ![t] = "clean"]
  /\ q' = [q EXCEPT ![t] = Push(@, "end")]
  /\ UNCHANGED <<dirty, given, job, on, table, stopping, badTls, reused, ent, cacheHeap, badHeap>>
(* the mutant's late SESSION_END: sent by a finisher after the thread went back *)
LateEnd(j) ==
  /\ Mutant = "pool_before_end" /\ job[j] = "done" /\ on[j] # None /\ q[on[j]].n < 3
  \* dead-ok: LateEnd's body: the `pool_before_end` mutant only (`\* uncovered-ok` in the pass cfgs).
  /\ q' = [q EXCEPT ![on[j]] = Push(@, "end")] /\ on' = [on EXCEPT ![j] = None]
  /\ UNCHANGED <<thr, dirty, given, job, table, stopping, badTls, reused, ent, cacheHeap, badHeap>>

(* back to the pool with the TLS cleared; out when the server stops, or when the threads already made reach the
   seats (a thread made while this one was finishing) *)
Made == {t \in Threads : thr[t] \notin {"none", "gone"}}
Rest(t) ==
  /\ thr[t] = "clean"
  /\ dirty' = IF Mutant = "no_tls_reset" THEN dirty ELSE [dirty EXCEPT ![t] = FALSE]
  /\ thr' = [thr EXCEPT ![t] = IF stopping \/ (Cardinality(Made) > MaxN /\ Mutant # "no_trim") THEN "gone" ELSE "idle"]
  \* a thread that leaves retires its entry; its caches go with it
  /\ LET out == stopping \/ (Cardinality(Made) > MaxN /\ Mutant # "no_trim") IN
     /\ ent' = IF out THEN [ent EXCEPT ![t] = None] ELSE ent
     /\ cacheHeap' = IF out THEN [cacheHeap EXCEPT ![t] = None] ELSE cacheHeap
  /\ UNCHANGED <<given, job, on, q, table, stopping, badTls, reused, badHeap>>

(* the broker's channel reader reads the oldest message of a token *)
Read(t) ==
  /\ q[t].n > 0
  /\ table' = IF q[t].a = "ack" THEN table \cup {t} ELSE table \ {t}
  /\ q' = [q EXCEPT ![t] = [n |-> @.n - 1, a |-> @.b, b |-> @.c, c |-> None]]
  /\ UNCHANGED <<thr, dirty, given, job, on, stopping, badTls, reused, ent, cacheHeap, badHeap>>

(* stop(): no new handoff, the running sessions end (their sockets are shut), the idle threads are woken *)
Stop ==
  /\ ~stopping
  /\ stopping' = TRUE
  /\ UNCHANGED <<thr, dirty, given, job, on, q, table, badTls, reused, ent, cacheHeap, badHeap>>
Wake(t) ==
  /\ stopping /\ thr[t] = "idle" /\ Mutant # "stop_skips_idle"
  /\ thr' = [thr EXCEPT ![t] = "gone"]
  /\ ent' = [ent EXCEPT ![t] = None] /\ cacheHeap' = [cacheHeap EXCEPT ![t] = None]
  /\ UNCHANGED <<dirty, given, job, on, q, table, stopping, badTls, reused, badHeap>>
ShutSession(j) == stopping /\ End(j)

Done == /\ stopping /\ \A t \in Threads : thr[t] \in {"none", "gone"} /\ q[t].n = 0
        /\ UNCHANGED vars

Next == \/ Done \/ Stop
        \/ \E j \in Jobs : \/ \E t \in Threads : Handoff(j, t)
                           \/ Ack(j) \/ Refuse(j) \/ End(j) \/ LateEnd(j)
        \/ \E t \in Threads : SendEnd(t) \/ Rest(t) \/ Read(t) \/ Wake(t)

Fair == /\ \A j \in Jobs : WF_vars(Ack(j)) /\ WF_vars(Refuse(j)) /\ WF_vars(ShutSession(j))
        /\ \A t \in Threads : WF_vars(SendEnd(t)) /\ WF_vars(Rest(t)) /\ WF_vars(Read(t)) /\ WF_vars(Wake(t))
Spec == Init /\ [][Next]_vars
LiveSpec == Spec /\ Fair

-----------------------------------------------------------------------------
TypeOK == /\ thr \in [Threads -> {"none", "idle", "start", "run", "ending", "clean", "gone"}]
          /\ dirty \in [Threads -> BOOLEAN]
          /\ given \in [Threads -> Jobs \cup {None}]
          /\ job \in [Jobs -> {"new", "adm", "acked", "done", "refused"}]
          /\ on \in [Jobs -> Threads \cup {None}]
          /\ table \in SUBSET Threads
          /\ stopping \in BOOLEAN /\ badTls \in BOOLEAN /\ reused \in BOOLEAN
          /\ ent \in [Threads -> Entries \cup {None}] /\ cacheHeap \in [Threads -> Entries \cup {None}]
          /\ badHeap \in BOOLEAN
          /\ q \in [Threads -> [n: 0..3, a: {"ack", "end", None}, b: {"ack", "end", None}, c: {"ack", "end", None}]]

(* P1: a reused thread starts its session with no state of the one before *)
CleanStart == ~badTls

(* P2: a thread runs one session at a time *)
OneSession == \A j, k \in Jobs : (j # k /\ job[j] \in {"adm", "acked"} /\ job[k] \in {"adm", "acked"})
                                   => on[j] # on[k]

(* P3: once the broker has read every message of a token, its table holds the token exactly when that token's
   thread runs an acked session *)
AckedOn(t) == \E j \in Jobs : job[j] = "acked" /\ on[j] = t
TableRight == \A t \in Threads : q[t].n = 0 => (t \in table <=> AckedOn(t) \/ thr[t] = "ending")
\* the table the broker will hold once it read what was sent: the token's last message decides
\* @type: ({n: Int, a: Str, b: Str, c: Str}) => Str;
LastOp(x) == IF x.n = 3 THEN x.c ELSE IF x.n = 2 THEN x.b ELSE x.a
TableExact == \A t \in Threads : (IF q[t].n = 0 THEN t \in table ELSE LastOp(q[t]) = "ack")
                                    <=> (AckedOn(t) \/ thr[t] = "ending")

(* P6 (D11): a thread's server-side TLS caches belong to the private heap of the entry it holds; a session thread
   keeps its entry for life, as a request worker does *)
CacheOwnHeap == ~badHeap

(* P4: the threads that run or wait in the pool never outnumber the seats (a finishing thread may be one more
   until it rests) *)
ThreadBound == Cardinality({t \in Threads : thr[t] \in {"idle", "start", "run"}}) <= MaxN

(* P5 (liveness): a handed-off connection runs or is refused, and after the stop every thread ends *)
NoStuckHandoff == \A j \in Jobs : job[j] = "adm" ~> job[j] \in {"acked", "refused", "done"}
AllEnd == stopping ~> (\A t \in Threads : thr[t] \in {"none", "gone"})

IndInv == /\ TypeOK
          /\ CacheOwnHeap
          /\ \A t \in Threads : cacheHeap[t] # None => cacheHeap[t] = ent[t]
          /\ \A t \in Threads : thr[t] \in {"none", "gone"} <=> ent[t] = None
          /\ \A t, u \in Threads : (t # u /\ ent[t] # None) => ent[t] # ent[u]
          /\ CleanStart
          /\ OneSession
          /\ TableExact
          /\ ThreadBound
          /\ \A t \in Threads : q[t].n = 0 => q[t].a = None /\ q[t].b = None /\ q[t].c = None
          /\ \A t \in Threads : q[t].n = 1 => q[t].a # None /\ q[t].b = None /\ q[t].c = None
          /\ \A t \in Threads : q[t].n = 2 => q[t].a # None /\ q[t].b # None /\ q[t].c = None
          /\ \A t \in Threads : q[t].n = 3 => q[t].a # None /\ q[t].b # None /\ q[t].c # None
          /\ \A j \in Jobs : job[j] \in {"new", "refused"} => on[j] = None
          /\ \A j \in Jobs : job[j] = "adm" => on[j] # None /\ thr[on[j]] = "start" /\ given[on[j]] = j
          /\ \A j \in Jobs : job[j] = "acked" => on[j] # None /\ thr[on[j]] = "run" /\ given[on[j]] = j
          /\ \A j \in Jobs : job[j] = "done" => on[j] = None
          /\ \A t \in Threads : given[t] # None => job[given[t]] \in {"adm", "acked"} /\ on[given[t]] = t
          /\ \A t \in Threads : thr[t] \in {"start", "run"} => given[t] # None
          /\ \A t \in Threads : thr[t] \notin {"start", "run"} => given[t] = None
          /\ \A t \in Threads : thr[t] \in {"start", "run"} => (dirty[t] <=> thr[t] = "run")
          /\ \A t \in Threads : thr[t] \in {"none", "idle", "gone"} => ~dirty[t]
          /\ \A t \in Threads : thr[t] = "none" => q[t].n = 0 /\ t \notin table

\* Apalache: the inductive check over every value of the integer constant
CInit == /\ Threads = {"t1", "t2", "t3"} /\ Jobs = {"j1", "j2", "j3"} /\ Entries = {"e1", "e2", "e3"} /\ Mutant = "none"
         /\ MaxN \in 1..3

\* witnesses
NotReused == ~reused
=============================================================================
