----------------------------- MODULE ReserveWait -----------------------------
(* #672 grill round 4 (Q14 (a), orchestrator 2026-12-14): a fold server whose normal seats are full, the DBA reserve
   of #671 (reserved_dba_clients = R) and the wait of D9.  The server does not know a connection's user before its
   login: a connection that finds the normal seats full takes a reserve seat for its login (#671).  Q14 (a) lets a
   non-DBA wait for a normal seat after its login instead of -669; the orchestrator refused the cost that a waiting
   non-DBA may hold the reserve seat a DBA needs.  Mode is the design that removes that cost:
     "hold"    Q14 (a) as first proposed: a non-DBA waits in its reserve seat (the cost, kept as the bad variant)
     "cap"     (1) waiting non-DBAs hold at most R-1 reserve seats; a non-DBA whose login finds R-1 already waiting
               gets -669
     "evict"   (2) a connection that finds every reserve seat held by a waiting non-DBA is let in for its login over
               the reserve; a DBA's login then cuts the longest waiting non-DBA with -669 and takes its seat; a
               non-DBA's login gets -669
     "return"  (3) a non-DBA's login gives the reserve seat back and its connection goes back to the broker's wait
               list of the database, marked as a known non-DBA that only a normal seat admits; an SSL connection
               cannot go back (its TLS state lives in the server) and follows (1): it waits in its reserve seat while
               fewer than R-1 non-DBAs wait there, else -669 (the user's choice 2026-12-14)
   Develop's behavior (the broker's job queue) is that every connection waits.  The ghost refusedNonDba records each
   non-DBA refused where develop would have let it wait. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Users, Dbas, SSL, R, Mode
ASSUME Assm == /\ Users \cap Dbas = {} /\ SSL \subseteq Users \cup Dbas /\ R \in 1..3
               /\ Mode \in {"hold", "cap", "evict", "return"}
\* apalache-type: Users Set(Str)
\* apalache-type: Dbas Set(Str)
\* apalache-type: SSL Set(Str)
\* apalache-type: R Int
\* apalache-type: Mode Str
\* apalache-type: pc Str -> Str
\* apalache-type: known Str -> Bool
\* apalache-type: res Str -> Bool
\* apalache-type: since Str -> Int
\* apalache-type: free Int
\* apalache-type: clock Int
\* apalache-type: dbaBlocked Bool
\* apalache-type: refusedNonDba Bool
\* apalache-type: dbaIn Bool

(* pc: idle; list (the broker's wait list); login (holds a reserve seat, user not yet known); over (let in over the
   reserve for its login, Mode "evict"); waitR (a non-DBA waiting in a reserve seat); in (a normal seat, or a DBA in
   a reserve seat); out (refused or done) *)
VARIABLES pc,      \* each connection's place
  known,           \* the broker knows the connection is a non-DBA (Mode "return")
  res,             \* the connection holds a reserve seat
  since,           \* when the connection started to wait in a reserve seat (oldest first)
  free,            \* normal seats given back by the busy sessions that filled the server
  clock,           \* a counter that orders the waits
  dbaBlocked,      \* ghost: a DBA sent to the wait list while waiting non-DBAs held every reserve seat
  refusedNonDba,   \* ghost: a non-DBA refused (-669) where develop would have let it wait
  dbaIn            \* ghost: a DBA got in

vars == <<pc, known, res, since, free, clock, dbaBlocked, refusedNonDba, dbaIn>>
Conns == Users \cup Dbas
ReserveUsed == Cardinality({x \in Conns : res[x]})
Waiting == {x \in Conns : pc[x] = "waitR"}
MaxFree == 1   \* the busy sessions give back at most this many normal seats in a run

Init == /\ pc = [x \in Conns |-> "idle"]
        /\ known = [x \in Conns |-> FALSE] /\ res = [x \in Conns |-> FALSE]
        /\ since = [x \in Conns |-> 0]
        /\ free = 0 /\ clock = 0
        /\ dbaBlocked = FALSE /\ refusedNonDba = FALSE /\ dbaIn = FALSE

(* a normal seat: the server is full of busy sessions until one of them ends *)
NormalFree == free > 0

(* the handoff: a free normal seat, else a reserve seat for the login, else (evict) over the reserve, else the list *)
Arrive(x) ==
  /\ pc[x] \in {"idle", "list"}
  /\ IF NormalFree
     THEN pc' = [pc EXCEPT ![x] = "in"] /\ free' = free - 1 /\ UNCHANGED <<dbaBlocked, refusedNonDba>>
     ELSE IF ~known[x] /\ ReserveUsed < R
     THEN pc' = [pc EXCEPT ![x] = "login"] /\ res' = [res EXCEPT ![x] = TRUE] /\ UNCHANGED <<free, dbaBlocked, refusedNonDba>>
     ELSE IF Mode = "evict" /\ ~known[x] /\ Waiting # {} /\ ~\E y \in Conns : pc[y] = "over"
     \* dead-ok: the login over the reserve and its outcomes: Mode "evict" only (a comparison option), exercised by `mutant-opt-evict*`.
     THEN pc' = [pc EXCEPT ![x] = "over"] /\ UNCHANGED <<free, dbaBlocked, refusedNonDba>>
     ELSE /\ pc' = [pc EXCEPT ![x] = "list"] /\ UNCHANGED <<free, refusedNonDba>>
          \* kept out by waiting non-DBAs alone: every reserve seat is held by one
          /\ dbaBlocked' = (dbaBlocked \/ (x \in Dbas /\ ReserveUsed = R /\ \A y \in Conns : res[y] => pc[y] = "waitR"))
  /\ UNCHANGED <<known, since, clock, dbaIn>>
  /\ (pc'[x] # "login") => UNCHANGED res

\* dead-ok: Refuse: in the chosen Mode "return" only an SSL non-DBA beyond the cap is refused (`ReserveWait.ssl`, `mutant-opt-ret...
Refuse(x) == /\ pc' = [pc EXCEPT ![x] = "out"] /\ refusedNonDba' = TRUE /\ res' = [res EXCEPT ![x] = FALSE]

(* the login settles the reserve seat (css_settle_fold_seat) *)
Login(x) ==
  /\ pc[x] = "login"
  /\ IF x \in Dbas
     THEN pc' = [pc EXCEPT ![x] = "in"] /\ dbaIn' = TRUE /\ UNCHANGED <<known, res, since, free, clock, refusedNonDba>>
     ELSE IF NormalFree
     THEN /\ pc' = [pc EXCEPT ![x] = "in"] /\ free' = free - 1 /\ res' = [res EXCEPT ![x] = FALSE]
          /\ UNCHANGED <<known, since, clock, refusedNonDba, dbaIn>>
     \* Mode "return": an SSL connection cannot go back to the broker and follows the cap of (1)
     ELSE IF Mode = "hold" \/ Mode = "evict"
             \/ ((Mode = "cap" \/ (Mode = "return" /\ x \in SSL)) /\ Cardinality(Waiting) < R - 1)
     \* dead-ok: a non-DBA waiting in a reserve seat and its move to a normal seat: modes "hold", "cap", "evict" and SSL connections o...
     THEN /\ pc' = [pc EXCEPT ![x] = "waitR"] /\ since' = [since EXCEPT ![x] = clock + 1] /\ clock' = clock + 1
          /\ UNCHANGED <<known, res, free, refusedNonDba, dbaIn>>
     ELSE IF Mode = "return" /\ x \notin SSL
     \* dead-ok: the return to the broker: Mode "return" and a cleartext connection only (dead in the SSL and comparison cfgs).
     THEN /\ pc' = [pc EXCEPT ![x] = "list"] /\ known' = [known EXCEPT ![x] = TRUE] /\ res' = [res EXCEPT ![x] = FALSE]
          /\ UNCHANGED <<since, free, clock, refusedNonDba, dbaIn>>
     ELSE Refuse(x) /\ UNCHANGED <<known, since, free, clock, dbaIn>>
  /\ UNCHANGED dbaBlocked

(* Mode "evict": the login of a connection let in over the reserve *)
OverLogin(x) ==
  /\ pc[x] = "over"
  /\ IF x \in Dbas /\ Waiting # {}
     THEN \E y \in Waiting :
            /\ \A z \in Waiting : since[y] <= since[z]
            \* dead-ok: the login over the reserve and its outcomes: Mode "evict" only (a comparison option), exercised by `mutant-opt-evict*`.
            /\ pc' = [pc EXCEPT ![x] = "in", ![y] = "out"] /\ refusedNonDba' = TRUE /\ dbaIn' = TRUE
            /\ res' = [res EXCEPT ![x] = TRUE, ![y] = FALSE]
            /\ UNCHANGED <<known, since, free, clock>>
     ELSE IF x \in Dbas
     \* dead-ok: the login over the reserve and its outcomes: Mode "evict" only (a comparison option), exercised by `mutant-opt-evict*`.
     THEN pc' = [pc EXCEPT ![x] = "list"] /\ UNCHANGED <<known, res, since, free, clock, refusedNonDba, dbaIn>>
     ELSE Refuse(x) /\ UNCHANGED <<known, since, free, clock, dbaIn>>
  /\ UNCHANGED dbaBlocked

(* a waiting non-DBA moves to a normal seat given back *)
Promote(x) ==
  /\ pc[x] = "waitR" /\ NormalFree
  \* dead-ok: a non-DBA waiting in a reserve seat and its move to a normal seat: modes "hold", "cap", "evict" and SSL connections o...
  /\ pc' = [pc EXCEPT ![x] = "in"] /\ free' = free - 1 /\ since' = [since EXCEPT ![x] = 0]
  /\ res' = [res EXCEPT ![x] = FALSE]
  /\ UNCHANGED <<known, clock, dbaBlocked, refusedNonDba, dbaIn>>

(* a busy session of the full server ends: a normal seat is given back *)
Release ==
  /\ free < MaxFree /\ clock < 8
  /\ free' = free + 1 /\ clock' = clock + 1
  /\ UNCHANGED <<pc, known, res, since, dbaBlocked, refusedNonDba, dbaIn>>

Done == /\ \A x \in Conns : pc[x] \in {"in", "out", "list", "waitR"}
        /\ UNCHANGED vars

Next == \/ Done \/ Release
        \/ \E x \in Conns : Arrive(x) \/ Login(x) \/ OverLogin(x) \/ Promote(x)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK == /\ pc \in [Conns -> {"idle", "list", "login", "over", "waitR", "in", "out"}]
          /\ known \in [Conns -> BOOLEAN] /\ res \in [Conns -> BOOLEAN] /\ since \in [Conns -> 0..9] /\ free \in 0..1 /\ clock \in 0..9

(* the claim the orchestrator set: a DBA is never kept out because waiting non-DBAs hold the reserve (a seat held by
   a connection still in its login frees at that login, as on #671) *)
DbaNotBlocked == ~dbaBlocked

(* the reserve never holds more than R seats (an "over" login is the one connection let in beyond it, Mode "evict") *)
ReserveBound == ReserveUsed <= R

(* develop's behavior: no non-DBA is refused where develop's job queue would have let it wait *)
DevelopParity == ~refusedNonDba

\* witnesses
NotDbaIn == ~dbaIn
=============================================================================
