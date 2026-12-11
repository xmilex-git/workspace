---------------------------- MODULE HaGatePaths ----------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"). HaGate lets a session yield and
   keep its client context (Leave(s, TRUE)) right after its registration. The code is narrower, as a CAS of develop
   was: a connection starts in a transaction (cas_common_main.c, cas_server_support.cpp: con_status IN_TRAN) and
   the session marks itself yieldable (registry_auto_ready) only once a boundary has put it out of one. This module
   is HaGate with a kept Leave only after a boundary of the connection (End2); the cfgs whose paths the engine's path
   tests follow run it (HaGatePaths.<cfg>), the checked model stays HaGate. *)
EXTENDS HaGate

VARIABLE outT     \* the connection has passed a boundary: its session may yield

varsP == <<vars, outT>>

InitP == Init /\ outT = [s \in S |-> FALSE]

\* the steps of HaGate that set or need outT; tla2path names them by these names
RegisterP(s) == Register(s) /\ outT' = [outT EXCEPT ![s] = FALSE]
End2P(s, d) == End2(s, d) /\ outT' = [outT EXCEPT ![s] = TRUE]
LeaveP(s, y) == Leave(s, y) /\ (y => outT[s]) /\ outT' = [outT EXCEPT ![s] = FALSE]

ConnectP(s, t) == Connect(s, t) /\ UNCHANGED outT
AdmitP(s, d) == Admit(s, d) /\ UNCHANGED outT
BeginP(s) == Begin(s) /\ UNCHANGED outT
MBeginP(s) == MBegin(s) /\ UNCHANGED outT
MEndP(s) == MEnd(s) /\ UNCHANGED outT
End1P(s) == End1(s) /\ UNCHANGED outT
WriteP(s, k) == Write(s, k) /\ UNCHANGED outT

\* the changer holds CSECT_HA_SERVER_STATE until its own gate store (server_support.c): the heartbeat's next change
\* starts after it
Demote1P == ~pendDis /\ ~pendEn /\ Demote1 /\ UNCHANGED outT
Promote1P == ~pendDis /\ ~pendEn /\ Promote1 /\ UNCHANGED outT
MaintP == ~pendDis /\ ~pendEn /\ Maint /\ UNCHANGED outT
Demote2P == Demote2 /\ UNCHANGED outT
Promote2P == Promote2 /\ UNCHANGED outT
GateDisP == GateDis /\ UNCHANGED outT
GateEnP == GateEn /\ UNCHANGED outT

NextP ==
  \/ Demote1P \/ Promote1P \/ MaintP \/ Demote2P \/ Promote2P \/ GateDisP \/ GateEnP
  \/ \E s \in S :
       \/ \E t \in TypesC : ConnectP(s, t)
       \/ \E d \in BOOLEAN : AdmitP(s, d)
       \/ RegisterP(s)
       \/ BeginP(s)
       \/ MBeginP(s)
       \/ MEndP(s)
       \/ End1P(s)
       \/ \E k \in KindsC : WriteP(s, k)
       \/ \E d \in BOOLEAN : End2P(s, d)
       \/ \E y \in BOOLEAN : LeaveP(s, y)

SpecP == InitP /\ [][NextP]_varsP
=============================================================================
