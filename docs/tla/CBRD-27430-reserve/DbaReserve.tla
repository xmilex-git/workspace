----------------------------- MODULE DbaReserve -----------------------------
(* The seats of a CAS fold server (#671, I5). css_Conn_rules counts the connections of each client type under
   css_Conn_rule_lock: the normal seats (max_clients), the one seat of an admin client type (a thin command tool,
   csql --sysadm) and the DBA reserve (reserved_dba_clients). A connection of a normal client type that finds the
   normal seats full takes a reserve seat at its admission, before the server knows its user; its login then
   keeps the seat for a member of the DBA group, moves a non-DBA connection to a normal seat one that left has
   handed over, or cuts it with -669.

   Seats are pools, as css_Conn_rules keeps them: a connection does not know which seat it sits on, only the
   rule it was admitted under (its conn flag). A normal seat given back while an admin connection or a reserve
   connection waits in its reserve moves that one over (css_decrement_num_conn_internal's loop over the
   CR_NORMAL_FIRST rules); k counts the connections admitted into the reserve, rc those of them still in it, so
   k - rc of them sit on normal seats. Every action is one css_Conn_rule_lock section. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Users, Dbas, Admins, MaxN, R, MaxRounds, MaxKill, Mutant
ASSUME Assm == /\ MaxN \in 1..10 /\ R \in 0..3 /\ MaxRounds \in 1..6 /\ MaxKill \in 0..2
               /\ Users \cap Dbas = {} /\ Users \cap Admins = {} /\ Dbas \cap Admins = {}
               /\ Mutant \in {"none", "no_reserve_cap", "reserve_first", "no_login_check", "login_move_no_dec",
                              "login_any_move", "cut_leak", "res_end_plain", "abort_by_type", "no_migrate",
                              "migrate_no_dec", "dba_cut"}
\* apalache-type: Users Set(Str)
\* apalache-type: Dbas Set(Str)
\* apalache-type: Admins Set(Str)
\* apalache-type: MaxN Int
\* apalache-type: R Int
\* apalache-type: MaxRounds Int
\* apalache-type: MaxKill Int
\* apalache-type: Mutant Str
\* apalache-type: pc Str -> Str
\* apalache-type: seat Str -> Str
\* apalache-type: rounds Str -> Int
\* apalache-type: cnt {n: Int, a: Int, rc: Int, k: Int}
\* apalache-type: kills Int
\* apalache-type: badRefuse Bool
\* apalache-type: badCut Bool
\* apalache-type: cut Bool
\* apalache-type: moved Bool
\* apalache-type: adminRes Bool
\* apalache-type: refusedFull Bool
\* apalache-type: dbaMoved Bool
\* apalache-type: badDbaCut Bool

VARIABLES pc,      \* idle (no connection), adm (admitted, login not done), in (logged in)
  seat,            \* the conn flag: none, normal, res (admitted into the DBA reserve), admin (an admin client type)
  rounds,          \* connections this client has made
  cnt,             \* css_Conn_rules: n normal, a admin reserve, rc DBA reserve now, k admitted into the reserve
  kills,           \* sessions killed so far
  badRefuse,       \* ghost: a normal client type refused at admission while a seat was free (C3)
  badCut,          \* ghost: a non-DBA connection cut at login while a normal seat was free
  cut, moved, adminRes, refusedFull, dbaMoved,  \* ghosts for the witnesses
  badDbaCut        \* ghost: a DBA connection of the reserve cut at its login (C4)

vars == <<pc, seat, rounds, cnt, kills, badRefuse, badCut, cut, moved, adminRes, refusedFull, dbaMoved, badDbaCut>>
Conns == Users \cup Dbas \cup Admins
Normal == Users \cup Dbas
\* @type: <<Bool, Bool, Bool, Bool, Bool, Bool, Bool, Bool>>;
ghosts == <<badRefuse, badCut, cut, moved, adminRes, refusedFull, dbaMoved, badDbaCut>>

Init == /\ pc = [x \in Conns |-> "idle"]
        /\ seat = [x \in Conns |-> "none"]
        /\ rounds = [x \in Conns |-> 0]
        /\ cnt = [n |-> 0, a |-> 0, rc |-> 0, k |-> 0]
        /\ kills = 0
        /\ badRefuse = FALSE /\ badCut = FALSE /\ cut = FALSE /\ moved = FALSE
        /\ adminRes = FALSE /\ refusedFull = FALSE /\ dbaMoved = FALSE /\ badDbaCut = FALSE

(* css_decrement_num_conn_internal (CR_NORMAL_ONLY): a normal seat given back first moves a connection waiting in
   a CR_NORMAL_FIRST reserve (the admin rule, then the DBA reserve rule) onto it *)
\* @type: ({n: Int, a: Int, rc: Int, k: Int}) => {n: Int, a: Int, rc: Int, k: Int};
DecN(s) == IF s.a > 0 THEN [s EXCEPT !.a = @ - 1]
           ELSE IF s.rc > 0 /\ Mutant # "no_migrate"
                THEN (IF Mutant = "migrate_no_dec" THEN s ELSE [s EXCEPT !.rc = @ - 1])
           ELSE [s EXCEPT !.n = @ - 1]

(* css_decrement_num_conn_fold: what a connection gives back, by its conn flag *)
\* @type: (Str, {n: Int, a: Int, rc: Int, k: Int}) => {n: Int, a: Int, rc: Int, k: Int};
Rel(x, s) == IF seat[x] = "normal" THEN DecN(s)
             ELSE IF seat[x] = "admin" THEN (IF s.a > 0 THEN [s EXCEPT !.a = @ - 1] ELSE DecN(s))
             ELSE IF seat[x] = "res" /\ Mutant = "abort_by_type" THEN DecN(s)
             ELSE IF seat[x] = "res" /\ s.k > s.rc /\ Mutant # "res_end_plain"
                  THEN DecN([s EXCEPT !.k = @ - 1])
             ELSE IF seat[x] = "res" THEN [s EXCEPT !.rc = @ - 1, !.k = @ - 1]
             ELSE s

\* adoption.cpp handle_handoff / handle_direct_connect: css_increment_num_conn_fold
Admit(x) ==
  /\ pc[x] = "idle" /\ rounds[x] < MaxRounds
  /\ rounds' = [rounds EXCEPT ![x] = @ + 1]
  /\ kills' = kills
  /\ IF x \in Admins
     THEN IF cnt.n < MaxN
          THEN /\ cnt' = [cnt EXCEPT !.n = @ + 1] /\ seat' = [seat EXCEPT ![x] = "admin"]
               /\ pc' = [pc EXCEPT ![x] = "adm"] /\ UNCHANGED ghosts
          ELSE IF cnt.a < 1
          THEN /\ cnt' = [cnt EXCEPT !.a = @ + 1] /\ seat' = [seat EXCEPT ![x] = "admin"]
               /\ pc' = [pc EXCEPT ![x] = "adm"] /\ adminRes' = TRUE
               /\ UNCHANGED <<badRefuse, badCut, cut, moved, refusedFull, dbaMoved, badDbaCut>>
          ELSE UNCHANGED <<pc, seat, cnt>> /\ UNCHANGED ghosts
     ELSE IF Mutant = "reserve_first" /\ cnt.rc < R
     THEN /\ cnt' = [cnt EXCEPT !.rc = @ + 1, !.k = @ + 1] /\ seat' = [seat EXCEPT ![x] = "res"]
          /\ pc' = [pc EXCEPT ![x] = "adm"] /\ UNCHANGED ghosts
     ELSE IF cnt.n < MaxN
     THEN /\ cnt' = [cnt EXCEPT !.n = @ + 1] /\ seat' = [seat EXCEPT ![x] = "normal"]
          /\ pc' = [pc EXCEPT ![x] = "adm"] /\ UNCHANGED ghosts
     ELSE IF cnt.rc < R \/ Mutant = "no_reserve_cap"
     THEN /\ cnt' = [cnt EXCEPT !.rc = @ + 1, !.k = @ + 1] /\ seat' = [seat EXCEPT ![x] = "res"]
          /\ pc' = [pc EXCEPT ![x] = "adm"] /\ UNCHANGED ghosts
     ELSE /\ UNCHANGED <<pc, seat, cnt>>
          /\ badRefuse' = (badRefuse \/ ~(cnt.n = MaxN /\ cnt.rc = R))
          /\ refusedFull' = TRUE
          /\ UNCHANGED <<badCut, cut, moved, adminRes, dbaMoved, badDbaCut>>

\* driver_session.cpp after db_restart_ex / boot_resume_client: css_settle_reserved_seat
Login(x) ==
  /\ pc[x] = "adm"
  /\ UNCHANGED <<rounds, kills, badRefuse, adminRes, refusedFull>>
  /\ IF seat[x] = "res" /\ x \in Dbas /\ Mutant = "dba_cut"
     THEN /\ cnt' = [cnt EXCEPT !.rc = @ - 1, !.k = @ - 1]
          /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
          /\ badDbaCut' = TRUE
          /\ UNCHANGED <<badCut, cut, moved, dbaMoved>>
     ELSE IF seat[x] = "res" /\ x \in Users /\ Mutant # "no_login_check"
     THEN IF cnt.k > cnt.rc
          THEN /\ cnt' = IF Mutant = "login_move_no_dec" THEN cnt ELSE [cnt EXCEPT !.k = @ - 1]
               /\ seat' = [seat EXCEPT ![x] = "normal"] /\ pc' = [pc EXCEPT ![x] = "in"]
               /\ moved' = TRUE /\ UNCHANGED <<badCut, cut, dbaMoved, badDbaCut>>
          ELSE IF Mutant = "login_any_move"
          THEN /\ cnt' = [cnt EXCEPT !.n = @ + 1, !.rc = @ - 1, !.k = @ - 1]
               /\ seat' = [seat EXCEPT ![x] = "normal"] /\ pc' = [pc EXCEPT ![x] = "in"]
               /\ moved' = TRUE /\ UNCHANGED <<badCut, cut, dbaMoved, badDbaCut>>
          ELSE /\ cnt' = IF Mutant = "cut_leak" THEN cnt ELSE [cnt EXCEPT !.rc = @ - 1, !.k = @ - 1]
               /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
               /\ cut' = TRUE /\ badCut' = (badCut \/ cnt.n < MaxN)
               /\ UNCHANGED <<moved, dbaMoved, badDbaCut>>
     ELSE /\ UNCHANGED <<cnt, seat, badCut, cut, moved, dbaMoved, badDbaCut>>
          /\ pc' = [pc EXCEPT ![x] = "in"]

(* a connection that ends before its login is done: the admission undone (stop refusal, failed ACK, no thread
   entry), a failed login or SSL handshake, a health check *)
LoginFail(x) ==
  /\ pc[x] = "adm"
  /\ cnt' = Rel(x, cnt)
  /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
  /\ UNCHANGED <<rounds, kills>> /\ UNCHANGED ghosts

\* the session ends: the client closes, the session idles out, css_free_conn
End(x) ==
  LET c2 == Rel(x, cnt) IN
  /\ pc[x] = "in"
  /\ cnt' = c2
  /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
  /\ dbaMoved' = (dbaMoved \/ \E d \in Dbas : d # x /\ pc[d] = "in" /\ seat[d] = "res" /\ c2.k > c2.rc)
  /\ UNCHANGED <<rounds, kills, badRefuse, badCut, cut, moved, adminRes, refusedFull, badDbaCut>>

\* KILL TRANSACTION, the server's stop or the client's process killed: the session's loop ends at retire
Kill(x) ==
  LET c2 == Rel(x, cnt) IN
  /\ pc[x] \in {"adm", "in"} /\ kills < MaxKill
  /\ kills' = kills + 1
  /\ cnt' = c2
  /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
  /\ dbaMoved' = (dbaMoved \/ \E d \in Dbas : d # x /\ pc[d] = "in" /\ seat[d] = "res" /\ c2.k > c2.rc)
  /\ UNCHANGED <<rounds, badRefuse, badCut, cut, moved, adminRes, refusedFull, badDbaCut>>

\* every client has made its connections and none holds a seat: the run is over (not a deadlock)
Done == /\ \A x \in Conns : pc[x] = "idle" /\ rounds[x] = MaxRounds
        /\ UNCHANGED vars

Next == (\E x \in Conns : Admit(x) \/ Login(x) \/ LoginFail(x) \/ End(x) \/ Kill(x)) \/ Done
Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
Holders(f) == {x \in Conns : seat[x] = f}
Seated == {x \in Conns : seat[x] # "none"}

TypeOK == /\ pc \in [Conns -> {"idle", "adm", "in"}]
          /\ seat \in [Conns -> {"none", "normal", "res", "admin"}]
          /\ rounds \in [Conns -> 0..6] /\ \A x \in Conns : rounds[x] <= MaxRounds
          /\ kills \in 0..2 /\ kills <= MaxKill
          /\ cnt \in [n : 0..10, a : 0..1, rc : 0..3, k : 0..13]
          /\ badRefuse \in BOOLEAN /\ badCut \in BOOLEAN /\ cut \in BOOLEAN /\ moved \in BOOLEAN
          /\ adminRes \in BOOLEAN /\ refusedFull \in BOOLEAN /\ dbaMoved \in BOOLEAN /\ badDbaCut \in BOOLEAN

\* C1: a logged-in connection of a non-DBA user never holds a reserve seat
NonDbaNormal == \A u \in Users : pc[u] = "in" => seat[u] = "normal"

\* C2: within the limits, and the counters equal the seats the connections hold, on every path
Seats == /\ cnt.n >= 0 /\ cnt.a >= 0 /\ cnt.rc >= 0
         /\ cnt.n <= MaxN /\ cnt.a <= 1 /\ cnt.rc <= R /\ cnt.rc <= cnt.k
         /\ cnt.k = Cardinality(Holders("res"))
         /\ cnt.n + cnt.a + cnt.rc = Cardinality(Seated)
         /\ cnt.a <= Cardinality(Holders("admin"))

\* C3: a normal client type is refused at admission only when the normal seats and the reserve are all taken
NoEarlyRefuse == ~badRefuse

\* C4: a DBA connection admitted into the reserve keeps its seat at its login (it is never cut there)
DbaNotCut == ~badDbaCut

\* C5: when no connection holds a seat, every counter is back at 0
Quiet == Seated = {} => cnt = [n |-> 0, a |-> 0, rc |-> 0, k |-> 0]

\* Q3 (orchestrator 2026-12-14): a non-DBA connection is cut at login only when no normal seat is free
NoEarlyCut == ~badCut

\* Q4: a connection sits in the DBA reserve only while the normal seats are all taken
ResOnlyWhenFull == cnt.rc > 0 => cnt.n = MaxN

\* the conn flag agrees with where the connection is
FlagOK == /\ \A x \in Conns : (seat[x] = "none") <=> (pc[x] = "idle")
          /\ \A x \in Conns : seat[x] = "admin" <=> (x \in Admins /\ pc[x] # "idle")
          /\ \A x \in Admins : seat[x] \in {"none", "admin"}

IndInv == /\ TypeOK
          /\ FlagOK
          /\ NonDbaNormal
          /\ Seats
          /\ NoEarlyRefuse
          /\ DbaNotCut
          /\ NoEarlyCut
          /\ ResOnlyWhenFull
          /\ Quiet

\* witnesses
NotDbaReserved == ~\E d \in Dbas : pc[d] = "in" /\ seat[d] = "res"     \* C4
NotCut == ~cut
NotMoved == ~moved
NotAdminRes == ~adminRes
NotRefusedFull == ~refusedFull
NotDbaMoved == ~dbaMoved
NotFinished == ~(\A x \in Conns : pc[x] = "idle" /\ rounds[x] = MaxRounds)

CInit == /\ Users = {"u1", "u2"} /\ Dbas = {"d1"} /\ Admins = {"t1", "t2"} /\ Mutant = "none"
         /\ MaxN \in 1..3 /\ R \in 0..3 /\ MaxRounds \in 1..3 /\ MaxKill \in 0..2
=============================================================================
