----------------------------- MODULE DbaReserve -----------------------------
(* The seats of a CAS fold server (#671, I5). css_Conn_rules counts the connections of each client type under
   css_Conn_rule_lock: the normal seats (max_clients), the one seat of an admin client type (a thin command tool,
   csql --sysadm) and the DBA reserve (reserved_dba_clients). A connection of a normal client type that finds the
   normal seats full takes a reserve seat at its admission, before the server knows its user; its login then
   keeps the seat for a member of the DBA group, moves a non-DBA connection to a normal seat one that left has
   handed over, or cuts it.  #672 (D14): a cut cleartext connection goes back to its broker and its next admission
   takes a normal seat only (normal_only); an SSL one waits in its reserve seat for a normal seat while fewer than
   R - 1 others wait there (css_fold_seat_wait_begin), so a DBA still finds one, and is cut at its deadline.

   Seats are pools, as css_Conn_rules keeps them: a connection does not know which seat it sits on, only the
   rule it was admitted under (its conn flag). A normal seat given back while an admin connection or a reserve
   connection waits in its reserve moves that one over (css_decrement_num_conn_internal's loop over the
   CR_NORMAL_FIRST rules); k counts the connections admitted into the reserve, rc those of them still in it, so
   k - rc of them sit on normal seats. Every action is one css_Conn_rule_lock section. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Users, Dbas, Admins, SSL, MaxN, R, MaxRounds, MaxKill, Mutant
ASSUME Assm == /\ MaxN \in 1..10 /\ R \in 0..3 /\ MaxRounds \in 1..6 /\ MaxKill \in 0..2
               /\ Users \cap Dbas = {} /\ Users \cap Admins = {} /\ Dbas \cap Admins = {} /\ SSL \subseteq Users
               /\ Mutant \in {"none", "no_reserve_cap", "reserve_first", "no_login_check", "login_move_no_dec",
                              "login_any_move", "cut_leak", "res_end_plain", "abort_by_type", "no_migrate",
                              "migrate_no_dec", "dba_cut", "wait_no_cap", "returned_takes_reserve",
                              "behind_returned"}
\* apalache-type: Users Set(Str)
\* apalache-type: Dbas Set(Str)
\* apalache-type: Admins Set(Str)
\* apalache-type: SSL Set(Str)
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
\* apalache-type: known Str -> Bool
\* apalache-type: waiters Int
\* apalache-type: dbaBlocked Bool
\* apalache-type: dbaHeld Bool
\* apalache-type: knownRes Bool
\* apalache-type: waited Bool

\* pc: idle (no connection), adm (admitted, login not done), wait (an SSL login waits in its reserve seat for a
\* normal seat), in (logged in)
VARIABLES pc,      \* where the connection is
  seat,            \* the conn flag: none, normal, res (admitted into the DBA reserve), admin (an admin client type)
  rounds,          \* connections this client has made
  cnt,             \* css_Conn_rules: n normal, a admin reserve, rc DBA reserve now, k admitted into the reserve
  kills,           \* sessions killed so far
  badRefuse,       \* ghost: a normal client type refused at admission while a seat was free (C3)
  badCut,          \* ghost: a non-DBA connection cut at login while a normal seat was free
  cut, moved, adminRes, refusedFull, dbaMoved,  \* ghosts for the witnesses
  badDbaCut,       \* ghost: a DBA connection of the reserve cut at its login (C4)
  known,           \* the connection went back to its broker after its login (normal_seat_only of its next handoff)
  waiters,         \* css_Dba_reserve_waiters
  dbaBlocked,      \* ghost: a DBA refused while waiting SSL logins held every reserve seat (C9)
  dbaHeld,         \* ghost: a DBA held at its broker behind returned connections while a reserve seat was free (C11)
  knownRes,        \* ghost: a returned connection admitted into the reserve (C10)
  waited           \* ghost for a witness: an SSL login got a normal seat after a wait

vars == <<pc, seat, rounds, cnt, kills, badRefuse, badCut, cut, moved, adminRes, refusedFull, dbaMoved, badDbaCut,
          known, waiters, dbaBlocked, dbaHeld, knownRes, waited>>
\* @type: <<Str -> Bool, Int, Bool, Bool, Bool, Bool>>;
wv == <<known, waiters, dbaBlocked, dbaHeld, knownRes, waited>>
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
        /\ known = [x \in Conns |-> FALSE] /\ waiters = 0 /\ dbaBlocked = FALSE /\ dbaHeld = FALSE
        /\ knownRes = FALSE /\ waited = FALSE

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

\* broker_direct.cpp brd_dispatch_job: a new connection waits behind those of its database that wait for a seat; under
\* behind_returned also behind the ones that went back after their login, which wait for a normal seat only
Held(x) == /\ Mutant = "behind_returned" /\ ~known[x]
           /\ \E y \in Conns : y # x /\ known[y] /\ pc[y] = "idle" /\ rounds[y] < MaxRounds

\* adoption.cpp handle_handoff / handle_direct_connect: css_increment_num_conn_fold (normal_only for a connection its
\* broker handed over again after its login went back)
Admit(x) ==
  /\ pc[x] = "idle" /\ rounds[x] < MaxRounds
  /\ rounds' = [rounds EXCEPT ![x] = @ + 1]
  /\ kills' = kills
  /\ UNCHANGED <<known, waiters, waited>>
  /\ knownRes' = (knownRes \/ (known[x] /\ cnt.n = MaxN /\ cnt.rc < R /\ Mutant = "returned_takes_reserve"))
  /\ dbaBlocked' = (dbaBlocked \/ (x \in Dbas /\ cnt.n = MaxN /\ cnt.rc = R /\ waiters = R /\ R > 0))
  /\ dbaHeld' = (dbaHeld \/ (Held(x) /\ x \in Dbas /\ cnt.n = MaxN /\ cnt.rc < R))
  /\ IF Held(x)
     \* dead-ok: `Admit`'s branch of `mutant-behind-returned` only (a new connection held behind returned ones)
     THEN UNCHANGED <<pc, seat, cnt>> /\ UNCHANGED ghosts
     ELSE IF x \in Admins
     THEN IF cnt.n < MaxN
          THEN /\ cnt' = [cnt EXCEPT !.n = @ + 1] /\ seat' = [seat EXCEPT ![x] = "admin"]
               /\ pc' = [pc EXCEPT ![x] = "adm"] /\ UNCHANGED ghosts
          ELSE IF cnt.a < 1
          THEN /\ cnt' = [cnt EXCEPT !.a = @ + 1] /\ seat' = [seat EXCEPT ![x] = "admin"]
               /\ pc' = [pc EXCEPT ![x] = "adm"] /\ adminRes' = TRUE
               /\ UNCHANGED <<badRefuse, badCut, cut, moved, refusedFull, dbaMoved, badDbaCut>>
          \* dead-ok: the admin refusal (the admin seat taken and the normal seats full) in `scale-2`, which has one admin client: it fires...
          ELSE UNCHANGED <<pc, seat, cnt>> /\ UNCHANGED ghosts
     ELSE IF Mutant = "reserve_first" /\ cnt.rc < R
     \* dead-ok: `Admit`'s branch of `mutant-reserve-first` only
     THEN /\ cnt' = [cnt EXCEPT !.rc = @ + 1, !.k = @ + 1] /\ seat' = [seat EXCEPT ![x] = "res"]
          /\ pc' = [pc EXCEPT ![x] = "adm"] /\ UNCHANGED ghosts
     ELSE IF cnt.n < MaxN
     THEN /\ cnt' = [cnt EXCEPT !.n = @ + 1] /\ seat' = [seat EXCEPT ![x] = "normal"]
          /\ pc' = [pc EXCEPT ![x] = "adm"] /\ UNCHANGED ghosts
     ELSE IF (cnt.rc < R \/ Mutant = "no_reserve_cap") /\ (~known[x] \/ Mutant = "returned_takes_reserve")
     THEN /\ cnt' = [cnt EXCEPT !.rc = @ + 1, !.k = @ + 1] /\ seat' = [seat EXCEPT ![x] = "res"]
          /\ pc' = [pc EXCEPT ![x] = "adm"] /\ UNCHANGED ghosts
     ELSE /\ UNCHANGED <<pc, seat, cnt>>
          /\ badRefuse' = (badRefuse \/ ~(cnt.n = MaxN /\ (cnt.rc = R \/ known[x])))
          /\ refusedFull' = TRUE
          /\ UNCHANGED <<badCut, cut, moved, adminRes, dbaMoved, badDbaCut>>

\* driver_session.cpp after db_restart_ex / boot_resume_client: css_settle_reserved_seat
Login(x) ==
  /\ pc[x] = "adm"
  /\ UNCHANGED <<rounds, kills, badRefuse, adminRes, refusedFull, dbaBlocked, dbaHeld, knownRes, waited>>
  /\ IF seat[x] = "res" /\ x \in Dbas /\ Mutant = "dba_cut"
     \* dead-ok: `Login`'s branch of `mutant-dba-cut` only
     THEN /\ cnt' = [cnt EXCEPT !.rc = @ - 1, !.k = @ - 1]
          /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
          /\ badDbaCut' = TRUE
          /\ UNCHANGED <<badCut, cut, moved, dbaMoved, known, waiters>>
     ELSE IF seat[x] = "res" /\ x \in Users /\ Mutant # "no_login_check"
     THEN IF cnt.k > cnt.rc
          THEN /\ cnt' = IF Mutant = "login_move_no_dec" THEN cnt ELSE [cnt EXCEPT !.k = @ - 1]
               /\ seat' = [seat EXCEPT ![x] = "normal"] /\ pc' = [pc EXCEPT ![x] = "in"]
               /\ moved' = TRUE /\ UNCHANGED <<badCut, cut, dbaMoved, badDbaCut, waiters>>
               /\ known' = [known EXCEPT ![x] = FALSE]
          ELSE IF x \in SSL /\ (waiters < R - 1 \/ Mutant = "wait_no_cap")
          \* dead-ok: the SSL wait (`Login`'s wait branch, `WaitEnd`) in `DbaReserve.cfg` (`SSL = {}`, `R` 1: no wait below R - 1 = 0): it...
          THEN /\ pc' = [pc EXCEPT ![x] = "wait"] /\ waiters' = waiters + 1
               /\ UNCHANGED <<cnt, seat, badCut, cut, moved, dbaMoved, badDbaCut, known>>
          ELSE IF Mutant = "login_any_move"
          \* dead-ok: `Login`'s branch of `mutant-login-any-move` only
          THEN /\ cnt' = [cnt EXCEPT !.n = @ + 1, !.rc = @ - 1, !.k = @ - 1]
               /\ seat' = [seat EXCEPT ![x] = "normal"] /\ pc' = [pc EXCEPT ![x] = "in"]
               /\ moved' = TRUE /\ UNCHANGED <<badCut, cut, dbaMoved, badDbaCut, known, waiters>>
          \* a cleartext connection goes back to its broker (SESSION_RETURN), an SSL one is refused (-669)
          ELSE /\ cnt' = IF Mutant = "cut_leak" THEN cnt ELSE [cnt EXCEPT !.rc = @ - 1, !.k = @ - 1]
               /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
               /\ cut' = TRUE /\ badCut' = (badCut \/ cnt.n < MaxN)
               /\ known' = [known EXCEPT ![x] = x \notin SSL]
               /\ UNCHANGED <<moved, dbaMoved, badDbaCut, waiters>>
     ELSE /\ UNCHANGED <<cnt, seat, badCut, cut, moved, dbaMoved, badDbaCut, waiters>>
          /\ known' = [known EXCEPT ![x] = FALSE]
          /\ pc' = [pc EXCEPT ![x] = "in"]

(* driver_session.cpp, the SSL wait: css_take_moved_fold_seat after a seat given back, or the deadline's
   registry_settle_seat (a normal seat moved over meanwhile is taken there too); css_fold_seat_wait_end *)
WaitEnd(x) ==
  /\ pc[x] = "wait"
  \* dead-ok: the SSL wait (`Login`'s wait branch, `WaitEnd`) in `DbaReserve.cfg` (`SSL = {}`, `R` 1: no wait below R - 1 = 0): it...
  /\ waiters' = waiters - 1
  /\ IF cnt.k > cnt.rc
     \* dead-ok: the SSL wait (`Login`'s wait branch, `WaitEnd`) in `DbaReserve.cfg` (`SSL = {}`, `R` 1: no wait below R - 1 = 0): it...
     THEN /\ cnt' = [cnt EXCEPT !.k = @ - 1]
          /\ seat' = [seat EXCEPT ![x] = "normal"] /\ pc' = [pc EXCEPT ![x] = "in"] /\ waited' = TRUE
          /\ UNCHANGED <<cut, badCut>>
     ELSE /\ cnt' = [cnt EXCEPT !.rc = @ - 1, !.k = @ - 1]
          /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
          /\ cut' = TRUE /\ badCut' = (badCut \/ cnt.n < MaxN)
          /\ UNCHANGED waited
  /\ UNCHANGED <<rounds, kills, badRefuse, moved, adminRes, refusedFull, dbaMoved, badDbaCut, known, dbaBlocked,
                 dbaHeld, knownRes>>

(* a connection that ends before its login is done: the admission undone (stop refusal, failed ACK, no thread
   entry), a failed login or SSL handshake, a health check *)
LoginFail(x) ==
  /\ pc[x] = "adm"
  /\ cnt' = Rel(x, cnt)
  /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
  /\ UNCHANGED <<rounds, kills>> /\ UNCHANGED ghosts /\ UNCHANGED wv

\* the session ends: the client closes, the session idles out, css_free_conn
End(x) ==
  LET c2 == Rel(x, cnt) IN
  /\ pc[x] = "in"
  /\ cnt' = c2
  /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
  /\ dbaMoved' = (dbaMoved \/ \E d \in Dbas : d # x /\ pc[d] = "in" /\ seat[d] = "res" /\ c2.k > c2.rc)
  /\ UNCHANGED <<rounds, kills, badRefuse, badCut, cut, moved, adminRes, refusedFull, badDbaCut>>
  /\ known' = [known EXCEPT ![x] = FALSE] /\ UNCHANGED <<waiters, dbaBlocked, dbaHeld, knownRes, waited>>

\* KILL TRANSACTION, the server's stop or the client's process killed: the session's loop ends at retire
Kill(x) ==
  LET c2 == Rel(x, cnt) IN
  /\ pc[x] \in {"adm", "in"} /\ kills < MaxKill
  /\ kills' = kills + 1
  /\ cnt' = c2
  /\ seat' = [seat EXCEPT ![x] = "none"] /\ pc' = [pc EXCEPT ![x] = "idle"]
  /\ dbaMoved' = (dbaMoved \/ \E d \in Dbas : d # x /\ pc[d] = "in" /\ seat[d] = "res" /\ c2.k > c2.rc)
  /\ UNCHANGED <<rounds, badRefuse, badCut, cut, moved, adminRes, refusedFull, badDbaCut>>
  /\ known' = [known EXCEPT ![x] = FALSE] /\ UNCHANGED <<waiters, dbaBlocked, dbaHeld, knownRes, waited>>

\* every client has made its connections and none holds a seat: the run is over (not a deadlock)
Done == /\ \A x \in Conns : pc[x] = "idle" /\ rounds[x] = MaxRounds
        /\ UNCHANGED vars

Next == (\E x \in Conns : Admit(x) \/ Login(x) \/ WaitEnd(x) \/ LoginFail(x) \/ End(x) \/ Kill(x)) \/ Done
Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
Holders(f) == {x \in Conns : seat[x] = f}
Seated == {x \in Conns : seat[x] # "none"}

TypeOK == /\ pc \in [Conns -> {"idle", "adm", "wait", "in"}]
          /\ seat \in [Conns -> {"none", "normal", "res", "admin"}]
          /\ rounds \in [Conns -> 0..6] /\ \A x \in Conns : rounds[x] <= MaxRounds
          /\ kills \in 0..2 /\ kills <= MaxKill
          /\ cnt \in [n : 0..10, a : 0..1, rc : 0..3, k : 0..13]
          /\ badRefuse \in BOOLEAN /\ badCut \in BOOLEAN /\ cut \in BOOLEAN /\ moved \in BOOLEAN
          /\ adminRes \in BOOLEAN /\ refusedFull \in BOOLEAN /\ dbaMoved \in BOOLEAN /\ badDbaCut \in BOOLEAN
          /\ known \in [Conns -> BOOLEAN] /\ waiters \in 0..3 /\ dbaBlocked \in BOOLEAN /\ dbaHeld \in BOOLEAN
          /\ knownRes \in BOOLEAN
          /\ waited \in BOOLEAN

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

\* C8 (#672 D14): the SSL logins that wait in the reserve are counted, and fewer than reserved_dba_clients wait
WaitCap == /\ waiters = Cardinality({x \in Conns : pc[x] = "wait"})
           /\ (R > 0 => waiters <= R - 1) /\ (R = 0 => waiters = 0)
           /\ \A x \in Conns : pc[x] = "wait" => x \in SSL /\ seat[x] = "res"

\* C9 (#672 Q14, ReserveWait C13 at the seats): a DBA is never refused because waiting SSL logins hold the reserve
DbaNotBlocked == ~dbaBlocked

\* C10 (#672 D14): a connection its broker hands over again after its login went back never enters the reserve
KnownNormalOnly == ~knownRes

\* C11 (#672): a new connection does not wait behind connections that wait for a normal seat only, so a DBA reaches a
\* free reserve seat while non-DBA connections wait at the broker
DbaNotHeld == ~dbaHeld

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
          /\ WaitCap
          /\ DbaNotBlocked
          /\ KnownNormalOnly
          /\ DbaNotHeld

\* witnesses
NotDbaReserved == ~\E d \in Dbas : pc[d] = "in" /\ seat[d] = "res"     \* C4
NotCut == ~cut
NotMoved == ~moved
NotAdminRes == ~adminRes
NotRefusedFull == ~refusedFull
NotDbaMoved == ~dbaMoved
NotFinished == ~(\A x \in Conns : pc[x] = "idle" /\ rounds[x] = MaxRounds)
NotWaited == ~waited
NotReturned == ~\E x \in Users : known[x] /\ pc[x] = "adm" /\ seat[x] = "normal"

CInit == /\ Users = {"u1", "u2"} /\ Dbas = {"d1"} /\ Admins = {"t1", "t2"} /\ SSL = {"u2"} /\ Mutant = "none"
         /\ MaxN \in 1..3 /\ R \in 0..3 /\ MaxRounds \in 1..3 /\ MaxKill \in 0..2
=============================================================================
