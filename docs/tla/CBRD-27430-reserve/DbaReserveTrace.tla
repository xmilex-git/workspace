--------------------------- MODULE DbaReserveTrace ---------------------------
(* Trace validation: is a run of the instrumented build a behavior of DbaReserve? The build logs every
   css_Conn_rule_lock section of a fold session's seat inside the section (connection_sr.c): an admission
   (Admit: the client type, the seat taken or the refusal), a login (Login: whether the user is in the DBA group,
   the seat kept, moved or cut; the login does not know the client type) and a seat given back (Rel: the seat the conn flag names), each with the four
   counters after it. The build does not know which model connection an event is about: the spec chooses one of
   the client type's set, and the counters and the outcome have to match. *)
EXTENDS DbaReserve, DbaReserveTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
After == cnt' = [n |-> Ev.cn, a |-> Ev.ca, rc |-> Ev.crc, k |-> Ev.ck]

(* Connections of one role in the same place are interchangeable, so the spec picks one with CHOOSE instead of
   trying each (TLC's SYMMETRY over 11 users does not fit its bound on a permutation set). What stays open is what
   the build does not log: whether a reserve connection's user is in the DBA group (known at its Login), and
   whether a seat given back was before or after a login. A login that keeps a normal or admin seat changes no
   counter and is not logged: such a connection stays at "adm" in this spec, where LoginFail gives its seat back
   as End would. *)
Idle(S) == {x \in S : pc[x] = "idle" /\ rounds[x] < MaxRounds}
Holding(S, f, p) == {x \in S : seat[x] = f /\ pc[x] = p}
\* the one that has made the fewest connections, so no role runs out of MaxRounds while another has some left
Pick(S) == CHOOSE x \in S : \A y \in S : rounds[x] <= rounds[y]

AdmitEv ==
  LET cls == IF Ev.ct = "admin" THEN {Admins} ELSE IF Ev.out = "normal" THEN {Users} ELSE {Users, Dbas} IN
  \E S \in cls :
    /\ Idle(S) # {}
    /\ LET x == Pick(Idle(S)) IN
         /\ Admit(x)
         /\ IF Ev.out = "refused" THEN pc'[x] = "idle" ELSE seat'[x] = Ev.out

LoginEv ==
  LET S == IF Ev.dba = 1 THEN Dbas ELSE Users IN
  /\ Holding(S, "res", "adm") # {}
  /\ LET x == Pick(Holding(S, "res", "adm")) IN
       /\ Login(x)
       /\ \/ Ev.out = "kept" /\ pc'[x] = "in" /\ seat'[x] = "res"
          \/ Ev.out = "moved" /\ seat'[x] = "normal"
          \/ Ev.out = "cut" /\ pc'[x] = "idle"

(* An unlogged Dealloc step runs immediately before a Rel event of an "in" connection so that FreeRel matches it. *)
DeallocEv ==
  /\ i < Len(TraceLog) /\ Ev.a = "Rel"
  /\ \A w \in Conns : pc[w] # "freeing"
  /\ LET roles == IF Ev.ct = "admin" THEN {Admins} ELSE {Users, Dbas}
         f == IF Ev.seat = "res" THEN "res" ELSE IF Ev.ct = "admin" THEN "admin" ELSE "normal" IN
     \E S \in roles :
       /\ Holding(S, f, "in") # {}
       /\ Dealloc(Pick(Holding(S, f, "in")))
       /\ i' = i

RelEv ==
  LET f == IF Ev.seat = "res" THEN "res" ELSE IF Ev.ct = "admin" THEN "admin" ELSE "normal"
      roles == IF Ev.ct = "admin" THEN {Admins} ELSE {Users, Dbas} IN
  \E S \in roles, p \in {"adm", "freeing"} :
    /\ Holding(S, f, p) # {}
    /\ LET x == Pick(Holding(S, f, p)) IN
         IF p = "adm" THEN LoginFail(x) ELSE FreeRel(x)

Logged ==
  \/ DeallocEv
  \/ /\ i < Len(TraceLog)
     /\ i' = i + 1
     /\ \/ Ev.a = "Admit" /\ AdmitEv
        \/ Ev.a = "Login" /\ LoginEv
        \/ Ev.a = "Rel" /\ RelEv
     /\ After

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
