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
    GenReset,     \* a restarted master numbers generations from 1 again
    \* @type: Bool;
    UseGen,       \* the master and the server compare generation numbers (the design does not: FALSE)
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
    \* @type: Str -> Seq({t: Str, n: Int});
    toSrv,     \* requests of the master on the connection, in order per group (the connection keeps the order
               \* of all of them; the model keeps less, so it allows more)
    \* @type: Str -> Seq({t: Str, n: Int});
    toMas,     \* notices of the server on the connection, in order per group
    \* @type: Int;
    nFail,
    \* @type: Int;
    nSCrash,
    \* @type: Int;
    nUser,
    \* @type: Set(Str);
    ev,        \* ghost: outcomes seen, for the witnesses
    \* @type: Str -> Bool;
    quitRead   \* ghost: the master read that the group ended for good, and no user started it since

vars == <<ent, entGen, mUp, mEp, link, srvUp, sConn, alive, stopReq, toSrv, toMas, nFail, nSCrash, nUser, ev,
          quitRead>>

Msg(t, n) == [t |-> t, n |-> n]
NoMsgs == [g \in Groups |-> <<>>]

\* a send reaches the other side only while both ends are attached
\* @type: (Str, {t: Str, n: Int}) => Str -> Seq({t: Str, n: Int});
SrvQ(g, m) == IF link = "up" THEN [toSrv EXCEPT ![g] = Append(@, m)] ELSE toSrv
\* @type: (Str, {t: Str, n: Int}) => Str -> Seq({t: Str, n: Int});
MasQ(g, m) == IF link = "up" THEN [toMas EXCEPT ![g] = Append(@, m)] ELSE toMas
\* the end of a group is told only on the connection the group was started on
\* @type: (Str, {c: Int, n: Int}) => Str -> Seq({t: Str, n: Int});
EndQ(g, id) == IF id.c = sConn \/ Mutant = "orphan_reports" THEN MasQ(g, Msg("ended", id.n)) ELSE toMas
\* @type: (Str, {c: Int, n: Int}) => Str -> Seq({t: Str, n: Int});
QuitQ(g, id) == IF id.c = sConn THEN MasQ(g, Msg("quit", id.n)) ELSE toMas

Init ==
    /\ ent = [g \in Groups |-> "none"]
    /\ entGen = [g \in Groups |-> 0]
    /\ mUp = TRUE /\ mEp = 0
    /\ link = "none"
    /\ srvUp = TRUE /\ sConn = 0
    /\ alive = [g \in Groups |-> {}]
    /\ stopReq = [g \in Groups |-> {}]
    /\ toSrv = NoMsgs /\ toMas = NoMsgs
    /\ nFail = 0 /\ nSCrash = 0 /\ nUser = 0
    /\ ev = {}
    /\ quitRead = [g \in Groups |-> FALSE]

MasterSeesServer == mUp /\ link \in {"up", "srvGone"}

\* the master numbers a new generation and asks the server for it
AskStart(g) ==
    /\ entGen[g] < MaxGen
    /\ entGen' = [entGen EXCEPT ![g] = @ + 1]
    /\ ent' = [ent EXCEPT ![g] = "started"]
    /\ toSrv' = SrvQ(g, Msg("start", entGen[g] + 1))

\* cubrid heartbeat copylogdb|applylogdb start, heartbeat start, a hand-run cubrid copylogdb|applylogdb
UserStart(g) ==
    /\ MasterSeesServer /\ ent[g] = "none" /\ nUser < MaxUser
    /\ AskStart(g)
    /\ nUser' = nUser + 1
    /\ quitRead' = [quitRead EXCEPT ![g] = FALSE]
    /\ UNCHANGED <<mUp, mEp, link, srvUp, sConn, alive, stopReq, toMas, nFail, nSCrash, ev>>

\* the restart rule: an entry whose group ended by itself is started again
Restart(g) ==
    /\ MasterSeesServer /\ ent[g] = "dead" /\ Mutant # "no_restart"
    /\ AskStart(g)
    /\ UNCHANGED <<mUp, mEp, link, srvUp, sConn, alive, stopReq, toMas, nFail, nSCrash, nUser, ev, quitRead>>

\* cubrid heartbeat copylogdb|applylogdb stop: deregister
UserStop(g) ==
    /\ mUp /\ nUser < MaxUser
    /\ ent[g] \in {"started", "registered", "dead"}
    /\ IF ent[g] = "dead"
       THEN ent' = [ent EXCEPT ![g] = "none"] /\ UNCHANGED toSrv
       ELSE ent' = [ent EXCEPT ![g] = "dereg"] /\ toSrv' = SrvQ(g, Msg("stop", entGen[g]))
    /\ nUser' = nUser + 1
    /\ UNCHANGED <<entGen, mUp, mEp, link, srvUp, sConn, alive, stopReq, toMas, nFail, nSCrash, ev, quitRead>>

\* the master reads one notice
MasterRecv(g) ==
    /\ MasterSeesServer /\ toMas[g] # <<>>
    /\ LET m == Head(toMas[g])
           match == ~UseGen \/ m.n = entGen[g]
       IN /\ toMas' = [toMas EXCEPT ![g] = Tail(@)]
          /\ IF m.t = "started"
             THEN ent' = IF ent[g] = "started" /\ match THEN [ent EXCEPT ![g] = "registered"] ELSE ent
             ELSE IF m.t = "quit" /\ Mutant # "quit_as_ended"
             THEN \* the group ended for good: its entry goes away, whatever was asked of it
                  ent' = IF match /\ ent[g] \in {"started", "registered", "dereg"}
                         THEN [ent EXCEPT ![g] = "none"] ELSE ent
             ELSE ent' = IF match /\ ent[g] \in {"started", "registered"} THEN [ent EXCEPT ![g] = "dead"]
                         ELSE IF match /\ ent[g] = "dereg" THEN [ent EXCEPT ![g] = "none"]
                         ELSE ent
          /\ quitRead' = IF m.t = "quit" /\ match /\ ent[g] \in {"started", "registered", "dereg"}
                         THEN [quitRead EXCEPT ![g] = TRUE] ELSE quitRead
    /\ UNCHANGED <<entGen, mUp, mEp, link, srvUp, sConn, alive, stopReq, toSrv, nFail, nSCrash, nUser, ev>>

\* the master sees the server's connection closed: every group of that server is gone with it
MasterSeesServerGone ==
    /\ mUp /\ link = "srvGone"
    /\ link' = "none"
    /\ toMas' = NoMsgs /\ toSrv' = NoMsgs
    /\ ent' = [g \in Groups |->
                 IF ent[g] = "dereg" THEN "none"
                 ELSE IF ent[g] \in {"started", "registered"} /\ Mutant # "no_dead_on_close" THEN "dead"
                 ELSE ent[g]]
    /\ UNCHANGED <<entGen, mUp, mEp, srvUp, sConn, alive, stopReq, nFail, nSCrash, nUser, ev, quitRead>>

\* the last step of a deregistration: the group was told to stop and has not ended within the confirm retries
\* (hb_resource_job_confirm_dereg sent SIGKILL to the process here). The master kills the server process.
MasterEscalate(g) ==
    /\ Escalate = "kill_server"
    /\ MasterSeesServer /\ ent[g] = "dereg" /\ srvUp
    \* dead-ok: `MasterEscalate`: `HaGroup.liveness-stop-assumed` is the option without it
    /\ srvUp' = FALSE
    /\ alive' = [h \in Groups |-> {}]
    /\ stopReq' = [h \in Groups |-> {}]
    /\ toSrv' = NoMsgs
    /\ link' = IF link = "up" THEN "srvGone" ELSE link
    /\ ev' = ev \cup {"escalated"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, sConn, toMas, nFail, nSCrash, nUser, quitRead>>

MasterCrash ==
    /\ mUp /\ mEp < MaxMCrash
    \* dead-ok: `MasterCrash`, `MasterStart`: the liveness cfgs have no cub_master crash (a group left by it refuses starts for an un...
    /\ mUp' = FALSE
    /\ ent' = [g \in Groups |-> "none"]
    /\ entGen' = IF GenReset THEN [g \in Groups |-> 0] ELSE entGen
    /\ toMas' = NoMsgs
    /\ link' = IF link = "up" THEN "masGone" ELSE IF link = "srvGone" THEN "none" ELSE link
    /\ toSrv' = IF link = "up" THEN toSrv ELSE NoMsgs
    /\ UNCHANGED <<mEp, srvUp, sConn, alive, stopReq, nFail, nSCrash, nUser, ev, quitRead>>

MasterStart ==
    /\ ~mUp
    \* dead-ok: `MasterCrash`, `MasterStart`: the liveness cfgs have no cub_master crash (a group left by it refuses starts for an un...
    /\ mUp' = TRUE /\ mEp' = mEp + 1
    /\ UNCHANGED <<ent, entGen, link, srvUp, sConn, alive, stopReq, toSrv, toMas, nFail, nSCrash, nUser, ev, quitRead>>

\* the server registers with the master (boot, or after it lost the old master)
ServerRegister ==
    /\ srvUp /\ mUp /\ link = "none"
    /\ link' = "up" /\ sConn' = sConn + 1
    /\ UNCHANGED <<ent, entGen, mUp, mEp, srvUp, alive, stopReq, toSrv, toMas, nFail, nSCrash, nUser, ev, quitRead>>

\* the server reads one request
ServerRecv(g) ==
    /\ srvUp /\ link \in {"up", "masGone"} /\ toSrv[g] # <<>>
    /\ LET m == Head(toSrv[g]) IN
       /\ toSrv' = [toSrv EXCEPT ![g] = Tail(@)]
       /\ IF m.t = "start"
          THEN IF alive[g] = {} \/ Mutant = "no_busy"
               THEN /\ alive' = [alive EXCEPT ![g] = @ \cup {[c |-> sConn, n |-> m.n]}]
                    /\ toMas' = MasQ(g, Msg("started", m.n))
                    /\ UNCHANGED <<stopReq, ev>>
               \* dead-ok: the refusal of a start: reached only after a cub_master crash (`HaGroup.witness-refused`)
               ELSE /\ toMas' = MasQ(g, Msg("ended", m.n))      \* a group of that kind and peer still exists
                    /\ ev' = ev \cup {"refused"}
                    /\ UNCHANGED <<alive, stopReq>>
          ELSE /\ stopReq' = [stopReq EXCEPT ![g] = @ \cup {id \in alive[g] : ~UseGen \/ id.n = m.n}]
               /\ UNCHANGED <<alive, toMas, ev>>
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, sConn, nFail, nSCrash, nUser, quitRead>>

\* a group ends by itself: an error, the memory limit, the peer's log rebuilt
\* @type: (Str, {c: Int, n: Int}) => Bool;
GroupFails(g, id) ==
    /\ srvUp /\ id \in alive[g] /\ id \notin stopReq[g] /\ nFail < MaxFail
    /\ alive' = [alive EXCEPT ![g] = @ \ {id}]
    /\ toMas' = EndQ(g, id)
    /\ nFail' = nFail + 1
    /\ ev' = ev \cup {"failed"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, sConn, stopReq, toSrv, nSCrash, nUser, quitRead>>

\* a group told to stop has ended
\* @type: (Str, {c: Int, n: Int}) => Bool;
GroupStopped(g, id) ==
    /\ srvUp /\ id \in stopReq[g]
    /\ alive' = [alive EXCEPT ![g] = @ \ {id}]
    /\ stopReq' = [stopReq EXCEPT ![g] = @ \ {id}]
    /\ toMas' = EndQ(g, id)
    /\ ev' = ev \cup {"stopped"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, sConn, toSrv, nFail, nSCrash, nUser, quitRead>>

\* a group ends for good: an error a restart cannot cure, or a copy a user asked for once. The process
\* deregistered itself before it exited (hb_deregister_from_master); the server says so in the notice of its end.
\* @type: (Str, {c: Int, n: Int}) => Bool;
GroupQuits(g, id) ==
    /\ srvUp /\ id \in alive[g] /\ nFail < MaxFail
    /\ alive' = [alive EXCEPT ![g] = @ \ {id}]
    /\ stopReq' = [stopReq EXCEPT ![g] = @ \ {id}]
    /\ toMas' = QuitQ(g, id)
    /\ nFail' = nFail + 1
    /\ ev' = ev \cup {"quit"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, sConn, toSrv, nSCrash, nUser, quitRead>>

\* the server sees the master's connection closed: its groups stop, as the processes did
ServerSeesMasterGone ==
    /\ srvUp /\ link = "masGone"
    \* dead-ok: `ServerSeesMasterGone`: same
    /\ link' = "none"
    /\ toSrv' = NoMsgs
    /\ stopReq' = IF Mutant = "no_stop_on_masgone" THEN stopReq ELSE alive
    /\ UNCHANGED <<ent, entGen, mUp, mEp, srvUp, sConn, alive, toMas, nFail, nSCrash, nUser, ev, quitRead>>

ServerCrash ==
    /\ srvUp /\ nSCrash < MaxSCrash
    /\ srvUp' = FALSE
    /\ alive' = [g \in Groups |-> {}]
    /\ stopReq' = [g \in Groups |-> {}]
    /\ toSrv' = NoMsgs
    /\ link' = IF link = "up" THEN "srvGone" ELSE IF link = "masGone" THEN "none" ELSE link
    /\ nSCrash' = nSCrash + 1
    /\ UNCHANGED <<ent, entGen, mUp, mEp, sConn, toMas, nFail, nUser, ev, quitRead>>

ServerStart ==
    /\ ~srvUp
    /\ srvUp' = TRUE
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, sConn, alive, stopReq, toSrv, toMas, nFail, nSCrash, nUser, ev, quitRead>>

\* nothing is in flight, or the model ran out of generation numbers
Terminated ==
    /\ \/ /\ toSrv = NoMsgs /\ toMas = NoMsgs /\ link = "up"
          /\ \A g \in Groups : ent[g] \in {"none", "registered"} /\ stopReq[g] = {}
       \/ \E g \in Groups : entGen[g] = MaxGen
    /\ UNCHANGED vars

Next ==
    \/ \E g \in Groups : UserStart(g) \/ Restart(g) \/ UserStop(g) \/ MasterEscalate(g)
    \/ \E g \in Groups : MasterRecv(g) \/ ServerRecv(g)
    \/ MasterSeesServerGone \/ MasterCrash \/ MasterStart
    \/ ServerRegister \/ ServerSeesMasterGone \/ ServerCrash \/ ServerStart
    \/ \E g \in Groups : \E id \in alive[g] : GroupFails(g, id) \/ GroupStopped(g, id) \/ GroupQuits(g, id)
    \/ Terminated

Fairness ==
    /\ \A g \in Groups : WF_vars(Restart(g))
    /\ \A g \in Groups : WF_vars(MasterRecv(g)) /\ WF_vars(ServerRecv(g))
    /\ WF_vars(MasterSeesServerGone) /\ WF_vars(MasterStart)
    /\ WF_vars(ServerRegister) /\ WF_vars(ServerSeesMasterGone) /\ WF_vars(ServerStart)
\* the assumption that a group told to stop always ends: every wait of its threads answers the interrupt
FairStop == \A g \in Groups : WF_vars(\E id \in alive[g] : GroupStopped(g, id))
\* the master's confirm job runs
FairEscalate == \A g \in Groups : WF_vars(MasterEscalate(g))

Spec == Init /\ [][Next]_vars
LiveSpecStop == Spec /\ Fairness /\ FairStop
LiveSpecEscalate == Spec /\ Fairness /\ FairEscalate

----------------------------------------------------------------------------
\* @type: ({t: Str, n: Int}, Set(Str)) => Bool;
MsgOK(m, types) == m.t \in types /\ m.n \in 1..MaxGen

TypeOK ==
    /\ ent \in [Groups -> {"none", "started", "registered", "dead", "dereg"}]
    /\ entGen \in [Groups -> 0..MaxGen]
    /\ mUp \in BOOLEAN /\ mEp \in 0..MaxMCrash
    /\ link \in {"none", "up", "srvGone", "masGone"}
    /\ srvUp \in BOOLEAN /\ sConn \in Nat
    /\ DOMAIN alive = Groups /\ DOMAIN stopReq = Groups /\ DOMAIN toSrv = Groups /\ DOMAIN toMas = Groups
    /\ \A g \in Groups :
          /\ \A id \in alive[g] : id.c \in Nat /\ id.n \in 1..MaxGen
          /\ stopReq[g] \subseteq alive[g]
          /\ Len(toSrv[g]) <= 3 /\ Len(toMas[g]) <= 2
          /\ \A i \in DOMAIN toSrv[g] : MsgOK(toSrv[g][i], {"start", "stop"})
          /\ \A i \in DOMAIN toMas[g] : MsgOK(toMas[g][i], {"started", "ended", "quit"})
    /\ nFail \in 0..MaxFail /\ nSCrash \in 0..MaxSCrash /\ nUser \in 0..MaxUser
    /\ ev \in SUBSET {"refused", "failed", "stopped", "escalated", "quit"}
    /\ quitRead \in [Groups -> BOOLEAN]

\* C1: a server never runs two thread groups of one kind for one peer
OneGroup == \A g \in Groups : Cardinality(alive[g]) <= 1

EndedInFlight(g) == \E i \in DOMAIN toMas[g] : toMas[g][i].t \in {"ended", "quit"}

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

\* C7: an entry whose group ended for good is gone until a user starts it again
QuitRemoves == \A g \in Groups : quitRead[g] => ent[g] = "none"

\* C4: an entry whose group ended by itself does not stay dead
Restarted == \A g \in Groups : (ent[g] = "dead") ~> (ent[g] # "dead")
\* C5: a deregistered entry goes away
StopDone == \A g \in Groups : (ent[g] = "dereg") ~> (ent[g] # "dereg")
\* C4, C5, C6 together: the system settles with every entry either gone or registered
Settles == <>[](\A g \in Groups : ent[g] \in {"none", "registered"})

----------------------------------------------------------------------------
\* The inductive invariant. Up(P) reads "while both ends are attached, P".
HasStart(g) == \E i \in DOMAIN toSrv[g] : toSrv[g][i].t = "start"
NoCurrent(g) == \A id \in alive[g] : id.c < sConn

\* what each end knows of the other when the connection is not whole
ConnShape ==
    /\ link = "up" => mUp /\ srvUp /\ sConn >= 1
    /\ link = "srvGone" => mUp /\ toSrv = NoMsgs /\ \A g \in Groups : alive[g] = {}
    /\ link = "masGone" => srvUp /\ toMas = NoMsgs /\ \A g \in Groups : ent[g] = "none"
    /\ link = "none" => /\ toSrv = NoMsgs /\ toMas = NoMsgs
                        /\ \A g \in Groups : ent[g] \in {"none", "dead"} /\ alive[g] = stopReq[g]
    /\ ~mUp => link \in {"masGone", "none"} /\ mEp < MaxMCrash /\ \A g \in Groups : ent[g] = "none"
    /\ ~srvUp => link \in {"srvGone", "none"} /\ \A g \in Groups : alive[g] = {}

\* a group of an earlier connection was told to stop
OldStopped == \A g \in Groups : \A id \in alive[g] : id.c <= sConn /\ (id.c < sConn => id \in stopReq[g])

\* the requests in flight for one group: at most stop, start, stop
SrvShape ==
    link = "up" => \A g \in Groups :
        /\ \A i \in DOMAIN toSrv[g] : toSrv[g][i].t = "start" =>
              /\ toSrv[g][i].n = entGen[g] /\ ent[g] \in {"started", "dereg"}
              /\ NoCurrent(g) /\ toMas[g] = <<>>
              /\ i >= Len(toSrv[g]) - 1
              /\ \A j \in DOMAIN toSrv[g] : j # i => toSrv[g][j].t = "stop"
        /\ \A i \in DOMAIN toSrv[g] : toSrv[g][i].t = "stop" =>
              /\ i = Len(toSrv[g]) => ent[g] \in {"dereg", "none"}
              /\ i < Len(toSrv[g]) => toSrv[g][i + 1].t = "start"
        /\ ent[g] = "dead" => toSrv[g] = <<>>
        /\ ent[g] = "none" => Len(toSrv[g]) <= 1
        /\ ent[g] \in {"started", "registered"} /\ ~HasStart(g) => toSrv[g] = <<>>

\* the notices in flight for one group: at most started, ended
MasShape ==
    link = "up" => \A g \in Groups :
        /\ \A i \in DOMAIN toMas[g] :
              /\ toMas[g][i].n = entGen[g]
              /\ toMas[g][i].t = "started" => i = 1 /\ ent[g] \in {"started", "dereg"}
              /\ toMas[g][i].t \in {"ended", "quit"} => i = Len(toMas[g]) /\ NoCurrent(g)
        /\ toMas[g] # <<>> => ent[g] \in {"started", "registered", "dereg"}

\* the group of the current connection is the one the entry asked for
CurrentShape ==
    link = "up" => \A g \in Groups :
        /\ \A id \in alive[g] : id.c = sConn => id.n = entGen[g] /\ ent[g] \in {"started", "registered", "dereg"}
        /\ ent[g] \in {"none", "dead"} => NoCurrent(g) /\ toMas[g] = <<>>
        /\ ent[g] \in {"started", "registered"} =>
              \/ HasStart(g) /\ ent[g] = "started"
              \/ \E id \in alive[g] : id.c = sConn /\ id \notin stopReq[g]
              \/ EndedInFlight(g)

IndInv ==
    /\ TypeOK
    /\ OneGroup
    /\ TruthfulEntry
    /\ NoOrphanGroup
    /\ ConnShape
    /\ OldStopped
    /\ SrvShape
    /\ MasShape
    /\ CurrentShape
    /\ QuitRemoves

\* witnesses
NotQuit == ~(\E g \in Groups : quitRead[g])
NotRestartedAfterFail == ~(\E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2 /\ "failed" \in ev)
NotRefused == "refused" \notin ev
NotStopped == ~("stopped" \in ev /\ \E g \in Groups : entGen[g] >= 1 /\ ent[g] = "none" /\ mEp = 0)
NotEscalated == ~("escalated" \in ev /\ link = "up" /\ \E g \in Groups : ent[g] = "none" /\ entGen[g] >= 1)
\* the price of the last step: another group of the same server ended with it and was started again
NotCollateral == ~("escalated" \in ev /\ nFail = 0 /\ nSCrash = 0 /\ mEp = 0
                   /\ \E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2)
NotRestartedAfterCrash == ~(nSCrash >= 1 /\ \E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2 /\ ev = {})
=============================================================================
