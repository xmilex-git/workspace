------------------------------ MODULE HaGroup ------------------------------
(* The control plane of the HA thread groups (map ticket #669, CBRD-27430 U3; ADR 0083 decisions 11, 12).
   cub_master keeps one process entry per log receiver and per log applier, as it does for the copylogdb and
   applylogdb processes, but the thing behind an entry is a thread group inside the cub_server of this node.
   The master asks the server to start and to stop a group over the connection the server registered with,
   and the server tells the master when a group began and when it ended. A design model: there is no
   implementation yet. MAP.md has the claims and the map. *)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    Groups,       \* one per (kind, peer host): a receiver or an applier
    \* @type: Int;
    MaxGen,
    \* @type: Int;
    MaxFail,
    \* @type: Int;
    MaxSCrash,
    \* @type: Int;
    MaxMCrash,
    \* @type: Int;
    MaxUser,
    \* @type: Bool;
    GenReset,     \* open decision: a restarted master numbers generations from 1 again
    \* @type: Str;
    Escalate,     \* open decision: what the master does about a group that does not end: "none", "kill_server"
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Str -> Str;
    ent,       \* the master's entry: "none", "started", "registered", "dead", "dereg"
    \* @type: Str -> Int;
    entGen,    \* the generation the master last asked for
    \* @type: Bool;
    mUp,       \* cub_master is running
    \* @type: Int;
    mEp,       \* ghost: which cub_master process this is
    \* @type: Str;
    link,      \* the master-server connection: "none", "up", "srvGone" (the master has not noticed), "masGone"
    \* @type: Bool;
    srvUp,     \* cub_server is running
    \* @type: Int;
    sConn,     \* the server's count of its registrations with a master: names the connection a group was started on
    \* @type: Str -> Set({c: Int, n: Int});
    alive,     \* the thread groups that exist in the server
    \* @type: Str -> Set({c: Int, n: Int});
    stopReq,   \* the groups told to stop (shutdown flag and interrupt)
    \* @type: Seq({t: Str, g: Str, n: Int});
    toSrv,     \* requests of the master on the connection, in order
    \* @type: Seq({t: Str, g: Str, n: Int});
    toMas,     \* notices of the server on the connection, in order
    \* @type: Int;
    nFail,
    \* @type: Int;
    nSCrash,
    \* @type: Int;
    nUser,
    \* @type: Set(Str);
    ev         \* ghost: outcomes seen, for the witnesses

vars == <<ent, entGen, mUp, mEp, link, srvUp, sConn, alive, stopReq, toSrv, toMas, nFail, nSCrash, nUser, ev>>

Msg(t, g, n) == [t |-> t, g |-> g, n |-> n]
MaxConn == 1 + MaxMCrash + MaxSCrash + MaxUser

\* a send reaches the other side only while both ends are attached
SrvQ(m) == IF link = "up" THEN Append(toSrv, m) ELSE toSrv
MasQ(m) == IF link = "up" THEN Append(toMas, m) ELSE toMas
\* the end of a group is told only on the connection the group was started on
EndQ(g, id) == IF id.c = sConn \/ Mutant = "orphan_reports" THEN MasQ(Msg("ended", g, id.n)) ELSE toMas

Init ==
    /\ ent = [g \in Groups |-> "none"]
    /\ entGen = [g \in Groups |-> 0]
    /\ mUp = TRUE /\ mEp = 0
    /\ link = "none"
    /\ srvUp = TRUE /\ sConn = 0
    /\ alive = [g \in Groups |-> {}]
    /\ stopReq = [g \in Groups |-> {}]
    /\ toSrv = <<>> /\ toMas = <<>>
    /\ nFail = 0 /\ nSCrash = 0 /\ nUser = 0
    /\ ev = {}

MasterSeesServer == mUp /\ link \in {"up", "srvGone"}

\* the master numbers a new generation and asks the server for it
AskStart(g) ==
    /\ entGen[g] < MaxGen
    /\ entGen' = [entGen EXCEPT ![g] = @ + 1]
    /\ ent' = [ent EXCEPT ![g] = "started"]
    /\ toSrv' = SrvQ(Msg("start", g, entGen[g] + 1))

\* cubrid heartbeat copylogdb|applylogdb start, heartbeat start, a hand-run cubrid copylogdb|applylogdb
UserStart(g) ==
    /\ MasterSeesServer /\ ent[g] = "none" /\ nUser < MaxUser
    /\ AskStart(g)
    /\ nUser' = nUser + 1
    /\ UNCHANGED <<mUp, mEp, link, srvUp, sConn, alive, stopReq, toMas, nFail, nSCrash, ev>>

\* the restart rule: an entry whose group ended by itself is started again
Restart(g) ==
    /\ MasterSeesServer /\ ent[g] = "dead" /\ Mutant # "no_restart"
    /\ AskStart(g)
    /\ UNCHANGED <<mUp, mEp, link, srvUp, sConn, alive, stopReq, toMas, nFail, nSCrash, nUser, ev>>

\* cubrid heartbeat copylogdb|applylogdb stop: deregister
UserStop(g) ==
    /\ mUp /\ nUser < MaxUser
    /\ ent[g] \in {"started", "registered", "dead"}
    /\ IF ent[g] = "dead"
       THEN ent' = [ent EXCEPT ![g] = "none"] /\ UNCHANGED toSrv
       ELSE ent' = [ent EXCEPT ![g] = "dereg"] /\ toSrv' = SrvQ(Msg("stop", g, entGen[g]))
    /\ nUser' = nUser + 1
    /\ UNCHANGED <<entGen, mUp, mEp, link, srvUp, sConn, alive, stopReq, toMas, nFail, nSCrash, ev>>

\* the master reads one notice
MasterRecv ==
    /\ MasterSeesServer /\ toMas # <<>>
    /\ LET m == Head(toMas)
           match == Mutant = "no_gen_master" \/ m.n = entGen[m.g]
       IN /\ toMas' = Tail(toMas)
          /\ IF m.t = "started"
             THEN ent' = IF ent[m.g] = "started" /\ match THEN [ent EXCEPT ![m.g] = "registered"] ELSE ent
             ELSE ent' = IF match /\ ent[m.g] \in {"started", "registered"} THEN [ent EXCEPT ![m.g] = "dead"]
                         ELSE IF match /\ ent[m.g] = "dereg" THEN [ent EXCEPT ![m.g] = "none"]
                         ELSE ent
    /\ UNCHANGED <<entGen, mUp, mEp, link, srvUp, sConn, alive, stopReq, toSrv, nFail, nSCrash, nUser, ev>>

\* the master sees the server's connection closed: every group of that server is gone with it
MasterSeesServerGone ==
    /\ mUp /\ link = "srvGone"
    /\ link' = "none"
    /\ toMas' = <<>> /\ toSrv' = <<>>
    /\ ent' = [g \in Groups |->
                 IF ent[g] = "dereg" THEN "none"
                 ELSE IF ent[g] \in {"started", "registered"} /\ Mutant # "no_dead_on_close" THEN "dead"
                 ELSE ent[g]]
    /\ UNCHANGED <<entGen, mUp, mEp, srvUp, sConn, alive, stopReq, nFail, nSCrash, nUser, ev>>

\* the last step of a deregistration: the group was told to stop and has not ended within the confirm retries
\* (hb_resource_job_confirm_dereg sent SIGKILL to the process here). The master kills the server process.
MasterEscalate(g) ==
    /\ Escalate = "kill_server"
    /\ MasterSeesServer /\ ent[g] = "dereg" /\ srvUp
    /\ srvUp' = FALSE
    /\ alive' = [h \in Groups |-> {}]
    /\ stopReq' = [h \in Groups |-> {}]
    /\ toSrv' = <<>>
    /\ link' = IF link = "up" THEN "srvGone" ELSE link
    /\ ev' = ev \cup {"escalated"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, sConn, toMas, nFail, nSCrash, nUser>>

MasterCrash ==
    /\ mUp /\ mEp < MaxMCrash
    /\ mUp' = FALSE
    /\ ent' = [g \in Groups |-> "none"]
    /\ entGen' = IF GenReset THEN [g \in Groups |-> 0] ELSE entGen
    /\ toMas' = <<>>
    /\ link' = IF link = "up" THEN "masGone" ELSE IF link = "srvGone" THEN "none" ELSE link
    /\ toSrv' = IF link = "up" THEN toSrv ELSE <<>>
    /\ UNCHANGED <<mEp, srvUp, sConn, alive, stopReq, nFail, nSCrash, nUser, ev>>

MasterStart ==
    /\ ~mUp
    /\ mUp' = TRUE /\ mEp' = mEp + 1
    /\ UNCHANGED <<ent, entGen, link, srvUp, sConn, alive, stopReq, toSrv, toMas, nFail, nSCrash, nUser, ev>>

\* the server registers with the master (boot, or after it lost the old master)
ServerRegister ==
    /\ srvUp /\ mUp /\ link = "none"
    /\ link' = "up" /\ sConn' = sConn + 1
    /\ UNCHANGED <<ent, entGen, mUp, mEp, srvUp, alive, stopReq, toSrv, toMas, nFail, nSCrash, nUser, ev>>

\* the server reads one request
ServerRecv ==
    /\ srvUp /\ link \in {"up", "masGone"} /\ toSrv # <<>>
    /\ LET m == Head(toSrv) IN
       /\ toSrv' = Tail(toSrv)
       /\ IF m.t = "start"
          THEN IF alive[m.g] = {} \/ Mutant = "no_busy"
               THEN /\ alive' = [alive EXCEPT ![m.g] = @ \cup {[c |-> sConn, n |-> m.n]}]
                    /\ toMas' = MasQ([m EXCEPT !.t = "started"])
                    /\ UNCHANGED <<stopReq, ev>>
               ELSE /\ toMas' = MasQ([m EXCEPT !.t = "ended"])      \* a group of that kind and peer still exists
                    /\ ev' = ev \cup {"refused"}
                    /\ UNCHANGED <<alive, stopReq>>
          ELSE /\ stopReq' = [stopReq EXCEPT ![m.g] =
                                @ \cup {id \in alive[m.g] : Mutant = "no_gen_server" \/ id.n = m.n}]
               /\ UNCHANGED <<alive, toMas, ev>>
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, sConn, nFail, nSCrash, nUser>>

\* a group ends by itself: an error, the memory limit, the peer's log rebuilt
GroupFails(g, id) ==
    /\ srvUp /\ id \in alive[g] /\ id \notin stopReq[g] /\ nFail < MaxFail
    /\ alive' = [alive EXCEPT ![g] = @ \ {id}]
    /\ toMas' = EndQ(g, id)
    /\ nFail' = nFail + 1
    /\ ev' = ev \cup {"failed"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, sConn, stopReq, toSrv, nSCrash, nUser>>

\* a group told to stop has ended
GroupStopped(g, id) ==
    /\ srvUp /\ id \in stopReq[g]
    /\ alive' = [alive EXCEPT ![g] = @ \ {id}]
    /\ stopReq' = [stopReq EXCEPT ![g] = @ \ {id}]
    /\ toMas' = EndQ(g, id)
    /\ ev' = ev \cup {"stopped"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, sConn, toSrv, nFail, nSCrash, nUser>>

\* the server sees the master's connection closed: its groups stop, as the processes did
ServerSeesMasterGone ==
    /\ srvUp /\ link = "masGone"
    /\ link' = "none"
    /\ toSrv' = <<>>
    /\ stopReq' = IF Mutant = "no_stop_on_masgone" THEN stopReq ELSE alive
    /\ UNCHANGED <<ent, entGen, mUp, mEp, srvUp, sConn, alive, toMas, nFail, nSCrash, nUser, ev>>

ServerCrash ==
    /\ srvUp /\ nSCrash < MaxSCrash
    /\ srvUp' = FALSE
    /\ alive' = [g \in Groups |-> {}]
    /\ stopReq' = [g \in Groups |-> {}]
    /\ toSrv' = <<>>
    /\ link' = IF link = "up" THEN "srvGone" ELSE IF link = "masGone" THEN "none" ELSE link
    /\ nSCrash' = nSCrash + 1
    /\ UNCHANGED <<ent, entGen, mUp, mEp, sConn, toMas, nFail, nUser, ev>>

ServerStart ==
    /\ ~srvUp
    /\ srvUp' = TRUE
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, sConn, alive, stopReq, toSrv, toMas, nFail, nSCrash, nUser, ev>>

\* nothing is in flight, or the model ran out of generation numbers
Terminated ==
    /\ \/ /\ toSrv = <<>> /\ toMas = <<>> /\ link = "up"
          /\ \A g \in Groups : ent[g] \in {"none", "registered"} /\ stopReq[g] = {}
       \/ \E g \in Groups : entGen[g] = MaxGen
    /\ UNCHANGED vars

Next ==
    \/ \E g \in Groups : UserStart(g) \/ Restart(g) \/ UserStop(g) \/ MasterEscalate(g)
    \/ MasterRecv \/ MasterSeesServerGone \/ MasterCrash \/ MasterStart
    \/ ServerRegister \/ ServerRecv \/ ServerSeesMasterGone \/ ServerCrash \/ ServerStart
    \/ \E g \in Groups : \E id \in alive[g] : GroupFails(g, id) \/ GroupStopped(g, id)
    \/ Terminated

Fairness ==
    /\ \A g \in Groups : WF_vars(Restart(g))
    /\ WF_vars(MasterRecv) /\ WF_vars(MasterSeesServerGone) /\ WF_vars(MasterStart)
    /\ WF_vars(ServerRegister) /\ WF_vars(ServerRecv) /\ WF_vars(ServerSeesMasterGone) /\ WF_vars(ServerStart)
\* the assumption that a group told to stop always ends: every wait of its threads answers the interrupt
FairStop == \A g \in Groups : WF_vars(\E id \in alive[g] : GroupStopped(g, id))
\* the master's confirm job runs
FairEscalate == \A g \in Groups : WF_vars(MasterEscalate(g))

Spec == Init /\ [][Next]_vars
LiveSpecStop == Spec /\ Fairness /\ FairStop
LiveSpecEscalate == Spec /\ Fairness /\ FairEscalate

----------------------------------------------------------------------------
Ids == [c : 0..MaxConn, n : 1..MaxGen]

TypeOK ==
    /\ ent \in [Groups -> {"none", "started", "registered", "dead", "dereg"}]
    /\ entGen \in [Groups -> 0..MaxGen]
    /\ mUp \in BOOLEAN /\ mEp \in 0..MaxMCrash
    /\ link \in {"none", "up", "srvGone", "masGone"}
    /\ srvUp \in BOOLEAN /\ sConn \in 0..MaxConn
    /\ \A g \in Groups : alive[g] \subseteq Ids /\ stopReq[g] \subseteq alive[g]
    /\ nFail \in 0..MaxFail /\ nSCrash \in 0..MaxSCrash /\ nUser \in 0..MaxUser

\* C1: a server never runs two thread groups of one kind for one peer
OneGroup == \A g \in Groups : Cardinality(alive[g]) <= 1

EndedInFlight(g) == \E i \in DOMAIN toMas : toMas[i].t = "ended" /\ toMas[i].g = g /\ toMas[i].n = entGen[g]

\* C2: an entry shown as registered has its group, or the notice of its end is on the way
TruthfulEntry ==
    \A g \in Groups :
        ent[g] = "registered" /\ link = "up" =>
            \/ \E id \in alive[g] : id.n = entGen[g] /\ id.c = sConn
            \/ EndedInFlight(g)

\* C3: a group that was not told to stop belongs to an entry of the master it is connected to
NoOrphanGroup ==
    \A g \in Groups : \A id \in alive[g] \ stopReq[g] :
        link = "up" => ent[g] \in {"started", "registered", "dereg"} /\ entGen[g] = id.n /\ id.c = sConn

\* C4: an entry whose group ended by itself does not stay dead
Restarted == \A g \in Groups : (ent[g] = "dead") ~> (ent[g] # "dead")
\* C5: a deregistered entry goes away
StopDone == \A g \in Groups : (ent[g] = "dereg") ~> (ent[g] # "dereg")
\* C4, C5, C6 together: the system settles with every entry either gone or registered
Settles == <>[](\A g \in Groups : ent[g] \in {"none", "registered"})

\* witnesses
NotRestartedAfterFail == ~(\E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2 /\ "failed" \in ev)
NotRefused == "refused" \notin ev
NotStopped == ~("stopped" \in ev /\ \E g \in Groups : entGen[g] >= 1 /\ ent[g] = "none" /\ mEp = 0)
NotEscalated == ~("escalated" \in ev /\ link = "up" /\ \E g \in Groups : ent[g] = "none" /\ entGen[g] >= 1)
\* the price of the last step: another group of the same server ended with it and was started again
NotCollateral == ~("escalated" \in ev /\ nFail = 0 /\ nSCrash = 0 /\ mEp = 0
                   /\ \E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2)
NotRestartedAfterCrash == ~(nSCrash >= 1 /\ \E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2 /\ ev = {})
=============================================================================
