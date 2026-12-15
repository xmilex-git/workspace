---------------------------- MODULE HaGroupImpl ----------------------------
(* The control plane of the HA thread groups as it is implemented (map ticket #669, CBRD-27430 U3), one action
   per section of cub_master's hb_Resource->lock and of the server's css_Ha_group_mutex. It refines HaGroup, the
   design's model, through the mapping at the end of the module. What the implementation has and the design
   does not:
     - the server's notices go through a queue (master_connector.cpp ha_notices) that the connector's thread
       empties onto the connection, so a notice can be queued and not yet sent when the server dies;
     - an HA server that loses cub_master, or is told to stop, stops its groups and exits: it never registers
       a second time, and from the moment it stops its groups (css_Ha_groups_stopping) it tells cub_master
       nothing more about them;
     - the requests carry the group's args only: the generation numbers here are ghosts.
   MAP.md has the map. *)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    Groups,       \* cub_master's entries, one per args
    \* @type: Str -> Str;
    Key,          \* the kind and copy-log path an entry's args name: the server's table has one group per key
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
    \* @type: Int;
    MaxShut,      \* how often a server stops by itself (cubrid server stop, the loss of cub_master)
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Str -> Str;
    ent,       \* HB_PROC_ENTRY.state of the group's entry: "none", "started", "registered", "dead", "dereg"
    \* @type: Str -> Int;
    entGen,    \* ghost: how many starts cub_master asked for
    \* @type: Bool;
    mUp,
    \* @type: Int;
    mEp,
    \* @type: Str;
    link,      \* "none", "up", "srvGone" (cub_master has not noticed), "masGone" (the server has not noticed)
    \* @type: Bool;
    srvUp,     \* the cub_server process exists
    \* @type: Bool;
    stopping,  \* css_Ha_groups_stopping: the server stops its groups for its own end
    \* @type: Bool;
    registered,\* this server process registered with a cub_master (it does so once)
    \* @type: Int;
    sConn,     \* ghost: the server's registrations with a cub_master
    \* @type: Str -> Set(Int);
    alive,     \* css_Ha_groups: the groups of the server's table, by the ghost number of their start
    \* @type: Str -> Set(Int);
    stopReq,   \* the groups whose stop flag a request of cub_master set
    \* @type: Str -> Seq({t: Str, n: Int});
    toSrv,     \* cub_master's requests on the connection, per group
    \* @type: Str -> Seq({t: Str, n: Int});
    wire,      \* the server's notices on the connection, per group
    \* @type: Seq({g: Str, t: Str, n: Int});
    q,         \* ha_notices: queued by the groups' threads, not yet written
    \* @type: Str -> Seq({t: Str, n: Int});
    lost,      \* ghost: the notices that were queued when the server process ended
    \* @type: Int;
    nFail,
    \* @type: Int;
    nSCrash,
    \* @type: Int;
    nShut,
    \* @type: Int;
    nUser,
    \* @type: Set(Str);
    ev,
    \* @type: Str -> Bool;
    quitRead

vars == <<ent, entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, alive, stopReq, toSrv, wire, q, lost,
          nFail, nSCrash, nShut, nUser, ev, quitRead>>

\* every entry names its own kind and peer (cub_master's own entries), or two entries name one (a hand-run tool
\* beside cub_master's own, with other args)
KeyOwn == [g \in Groups |-> g]
KeyTwin == [g \in Groups |-> "k"]

Msg(t, n) == [t |-> t, n |-> n]
NoMsgs == [g \in Groups |-> <<>>]
NoGroups == [g \in Groups |-> {}]

\* css_send_heartbeat_data on the server's connection: it arrives only while both ends are attached
\* @type: (Str, {t: Str, n: Int}) => Str -> Seq({t: Str, n: Int});
SrvQ(g, m) == IF link = "up" THEN [toSrv EXCEPT ![g] = Append(@, m)] ELSE toSrv
\* post_ha_group_notice: always queued
\* @type: (Str, Str, Int) => Seq({g: Str, t: Str, n: Int});
Post(g, t, n) == Append(q, [g |-> g, t |-> t, n |-> n])

\* the notices of one group in the queue, in order
RECURSIVE Proj(_, _)
\* @type: (Seq({g: Str, t: Str, n: Int}), Str) => Seq({t: Str, n: Int});
Proj(s, g) == IF s = <<>> THEN <<>>
              ELSE IF Head(s).g = g THEN <<Msg(Head(s).t, Head(s).n)>> \o Proj(Tail(s), g)
              ELSE Proj(Tail(s), g)

Init ==
    /\ ent = [g \in Groups |-> "none"]
    /\ entGen = [g \in Groups |-> 0]
    /\ mUp = TRUE /\ mEp = 0
    /\ link = "none"
    /\ srvUp = TRUE /\ stopping = FALSE /\ registered = FALSE /\ sConn = 0
    /\ alive = NoGroups /\ stopReq = NoGroups
    /\ toSrv = NoMsgs /\ wire = NoMsgs /\ q = <<>> /\ lost = NoMsgs
    /\ nFail = 0 /\ nSCrash = 0 /\ nShut = 0 /\ nUser = 0
    /\ ev = {}
    /\ quitRead = [g \in Groups |-> FALSE]

\* cub_master has an entry of the server with its connection (hb_return_server_proc)
MasterSeesServer == mUp /\ link \in {"up", "srvGone"}

AskStart(g) ==
    /\ entGen[g] < MaxGen
    /\ entGen' = [entGen EXCEPT ![g] = @ + 1]
    /\ ent' = [ent EXCEPT ![g] = "started"]
    /\ toSrv' = SrvQ(g, Msg("start", entGen[g] + 1))

\* hb_start_util_process: the entry and the request in one section of hb_Resource->lock. Only on a connection that is
\* up: once the server's process is gone (link = "srvGone") the request's send fails and the start is refused with
\* no entry (hb_group_send, then hb_remove_proc)
UserStart(g) ==
    /\ mUp /\ link = "up" /\ ent[g] = "none" /\ nUser < MaxUser
    /\ AskStart(g)
    /\ nUser' = nUser + 1
    /\ quitRead' = [quitRead EXCEPT ![g] = FALSE]
    /\ UNCHANGED <<mUp, mEp, link, srvUp, stopping, registered, sConn, alive, stopReq, wire, q, lost, nFail, nSCrash, nShut, ev>>

\* hb_resource_job_proc_start for a dead group's entry; a send that fails (the server's process is gone) puts the job
\* back with the entry dead
Restart(g) ==
    /\ mUp /\ link = "up" /\ ent[g] = "dead" /\ Mutant # "no_restart"
    /\ AskStart(g)
    /\ UNCHANGED <<mUp, mEp, link, srvUp, stopping, registered, sConn, alive, stopReq, wire, q, lost, nFail, nSCrash, nShut,
                   nUser, ev, quitRead>>

\* hb_deregister_by_args -> hb_deregister_process: the state and the stop request in one section. The mutant is
\* the two sections cub_master had for a process: the state now, the signal from the deregistration job.
UserStop(g) ==
    /\ mUp /\ nUser < MaxUser
    /\ ent[g] \in {"started", "registered", "dead"}
    /\ IF ent[g] = "dead"
       THEN ent' = [ent EXCEPT ![g] = "none"] /\ UNCHANGED toSrv
       ELSE /\ ent' = [ent EXCEPT ![g] = "dereg"]
            /\ toSrv' = IF Mutant = "stop_from_job" THEN toSrv ELSE SrvQ(g, Msg("stop", entGen[g]))
    /\ nUser' = nUser + 1
    /\ UNCHANGED <<entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, alive, stopReq, wire, q, lost, nFail, nSCrash,
                   nShut, ev, quitRead>>

\* the mutant's deregistration job
StopJob(g) ==
    /\ Mutant = "stop_from_job" /\ mUp /\ ent[g] = "dereg"
    /\ ~(\E i \in DOMAIN toSrv[g] : toSrv[g][i].t = "stop")
    /\ link = "up"
    \* dead-ok: `StopJob`: the deregistration job of `HaGroupImpl.mutant-stop-from-job` only
    /\ toSrv' = SrvQ(g, Msg("stop", entGen[g]))
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, alive, stopReq, wire, q, lost, nFail,
                   nSCrash, nShut, nUser, ev, quitRead>>

\* hb_resource_receive_group_notice
MasterRecv(g) ==
    /\ MasterSeesServer /\ wire[g] # <<>>
    /\ LET m == Head(wire[g]) IN
       /\ wire' = [wire EXCEPT ![g] = Tail(@)]
       /\ ent' = IF m.t = "started"
                 THEN IF ent[g] = "started" THEN [ent EXCEPT ![g] = "registered"] ELSE ent
                 ELSE IF ent[g] = "dereg" \/ (m.t = "quit" /\ Mutant # "quit_as_ended" /\ ent[g] \in {"started", "registered"})
                 THEN [ent EXCEPT ![g] = "none"]
                 ELSE IF ent[g] \in {"started", "registered"} THEN [ent EXCEPT ![g] = "dead"]
                 ELSE ent
       /\ quitRead' = IF m.t = "quit" /\ ent[g] \in {"started", "registered", "dereg"}
                      THEN [quitRead EXCEPT ![g] = TRUE] ELSE quitRead
    /\ UNCHANGED <<entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, alive, stopReq, toSrv, q, lost, nFail, nSCrash,
                   nShut, nUser, ev>>

\* hb_cleanup_conn_and_start_process -> hb_group_server_gone
MasterSeesServerGone ==
    /\ mUp /\ link = "srvGone"
    /\ link' = "none"
    /\ wire' = NoMsgs /\ lost' = NoMsgs /\ toSrv' = NoMsgs
    /\ ent' = [g \in Groups |->
                 IF ent[g] = "dereg" THEN "none"
                 ELSE IF ent[g] \in {"started", "registered"} /\ Mutant # "no_dead_on_close" THEN "dead"
                 ELSE ent[g]]
    /\ UNCHANGED <<entGen, mUp, mEp, srvUp, stopping, registered, sConn, alive, stopReq, q, nFail, nSCrash, nShut, nUser, ev,
                   quitRead>>

\* the server process ends: its table, its queue and what it had not read are gone
\* @type: Str;
LinkWithoutServer == IF link = "up" THEN "srvGone" ELSE IF link = "masGone" THEN "none" ELSE link
ProcessEnds ==
    /\ srvUp' = FALSE /\ stopping' = FALSE /\ registered' = FALSE
    /\ alive' = NoGroups /\ stopReq' = NoGroups
    /\ toSrv' = NoMsgs
    /\ lost' = IF link = "up" THEN [g \in Groups |-> lost[g] \o Proj(q, g)] ELSE lost
    /\ q' = <<>>
    /\ link' = LinkWithoutServer

\* hb_resource_job_confirm_dereg after the confirm retries: SIGKILL to the pid of the entry, the server's. Only while
\* the connection is up: the entry's pid is the server the stop went to, and once that process is gone
\* (link = "srvGone") kill (pid, 0) says ESRCH and the job only removes the entry, which MasterSeesServerGone does
MasterEscalate(g) ==
    /\ mUp /\ link = "up" /\ ent[g] = "dereg" /\ srvUp /\ Mutant # "no_escalation"
    /\ ProcessEnds
    /\ ev' = IF stopping THEN ev ELSE ev \cup {"escalated"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, sConn, wire, nFail, nSCrash, nShut, nUser, quitRead>>

MasterCrash ==
    /\ mUp /\ mEp < MaxMCrash
    \* dead-ok: `MasterCrash`, `MasterStart`, `ServerSeesMasterGone` in `HaGroupImpl.liveness`: no cub_master crash there, as in `HaG...
    /\ mUp' = FALSE
    /\ ent' = [g \in Groups |-> "none"]
    /\ entGen' = [g \in Groups |-> 0]
    /\ wire' = NoMsgs /\ lost' = NoMsgs
    /\ link' = IF link = "up" THEN "masGone" ELSE IF link = "srvGone" THEN "none" ELSE link
    /\ toSrv' = IF link = "up" THEN toSrv ELSE NoMsgs
    /\ UNCHANGED <<mEp, srvUp, stopping, registered, sConn, alive, stopReq, q, nFail, nSCrash, nShut, nUser, ev, quitRead>>

MasterStart ==
    /\ ~mUp
    \* dead-ok: `MasterCrash`, `MasterStart`, `ServerSeesMasterGone` in `HaGroupImpl.liveness`: no cub_master crash there, as in `HaG...
    /\ mUp' = TRUE /\ mEp' = mEp + 1
    /\ UNCHANGED <<ent, entGen, link, srvUp, stopping, registered, sConn, alive, stopReq, toSrv, wire, q, lost, nFail, nSCrash,
                   nShut, nUser, ev, quitRead>>

\* master_connector.cpp: the server registers when it boots, once
ServerRegister ==
    /\ srvUp /\ ~stopping /\ ~registered /\ mUp /\ link = "none"
    /\ link' = "up" /\ sConn' = sConn + 1 /\ registered' = TRUE
    /\ UNCHANGED <<ent, entGen, mUp, mEp, srvUp, stopping, alive, stopReq, toSrv, wire, q, lost, nFail, nSCrash,
                   nShut, nUser, ev, quitRead>>

\* connector::ha_group_request -> css_ha_group_start, css_ha_group_stop: one section of css_Ha_group_mutex
ServerRecv(g) ==
    /\ srvUp /\ link \in {"up", "masGone"} /\ toSrv[g] # <<>>
    /\ LET m == Head(toSrv[g]) IN
       /\ toSrv' = [toSrv EXCEPT ![g] = Tail(@)]
       /\ IF m.t = "start"
          THEN IF stopping
               THEN UNCHANGED <<alive, stopReq, q, ev>>           \* refused, and said to nobody
               ELSE IF (\A h \in Groups : Key[h] = Key[g] => alive[h] = {}) \/ Mutant = "no_busy"
               THEN /\ alive' = [alive EXCEPT ![g] = @ \cup {m.n}]
                    /\ q' = Post(g, "started", m.n)
                    /\ UNCHANGED <<stopReq, ev>>
               \* dead-ok: the refusal of a start: reached only when two entries name one kind and peer (`Key <- KeyTwin`, `HaGroupImpl.witness-...
               ELSE /\ q' = Post(g, "ended", m.n)                 \* a group of that kind and peer still exists
                    /\ ev' = ev \cup {"refused"}
                    /\ UNCHANGED <<alive, stopReq>>
          ELSE /\ stopReq' = [stopReq EXCEPT ![g] = alive[g]]
               /\ UNCHANGED <<alive, q, ev>>
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, wire, lost, nFail, nSCrash, nShut, nUser,
                   quitRead>>

\* css_ha_group_thread's last section: the group leaves the table and its end is queued
GroupFails(g, n) ==
    /\ srvUp /\ ~stopping /\ link # "none" /\ n \in alive[g] /\ n \notin stopReq[g] /\ nFail < MaxFail
    /\ alive' = [alive EXCEPT ![g] = @ \ {n}]
    /\ q' = Post(g, "ended", n)
    /\ nFail' = nFail + 1
    /\ ev' = ev \cup {"failed"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, stopReq, toSrv, wire, lost, nSCrash, nShut,
                   nUser, quitRead>>

\* the group was told to stop by cub_master, or its server lost cub_master and has not begun to stop yet
GroupStopped(g, n) ==
    /\ srvUp /\ ~stopping /\ n \in alive[g] /\ (n \in stopReq[g] \/ link = "none")
    /\ alive' = [alive EXCEPT ![g] = @ \ {n}]
    /\ stopReq' = [stopReq EXCEPT ![g] = @ \ {n}]
    /\ q' = Post(g, "ended", n)
    /\ ev' = ev \cup {"stopped"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, toSrv, wire, lost, nFail, nSCrash, nShut,
                   nUser, quitRead>>

\* css_ha_group_no_restart: the group ends for good
GroupQuits(g, n) ==
    /\ srvUp /\ ~stopping /\ link # "none" /\ n \in alive[g] /\ nFail < MaxFail
    /\ alive' = [alive EXCEPT ![g] = @ \ {n}]
    /\ stopReq' = [stopReq EXCEPT ![g] = @ \ {n}]
    /\ q' = Post(g, "quit", n)
    /\ nFail' = nFail + 1
    /\ ev' = ev \cup {"quit"}
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, toSrv, wire, lost, nSCrash, nShut, nUser,
                   quitRead>>

\* a group ends while the server stops its groups: nothing is queued
GroupEndsSilent(g, n) ==
    /\ srvUp /\ stopping /\ n \in alive[g]
    /\ alive' = [alive EXCEPT ![g] = @ \ {n}]
    /\ stopReq' = [stopReq EXCEPT ![g] = @ \ {n}]
    /\ q' = IF Mutant = "notice_while_stopping" THEN Post(g, "ended", n) ELSE q
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, toSrv, wire, lost, nFail, nSCrash, nShut,
                   nUser, ev, quitRead>>

\* connector::send_ha_group_notice: one queued notice goes onto the connection, or nowhere when cub_master is
\* gone and the connector has not seen it yet
QSend ==
    /\ srvUp /\ link \in {"up", "masGone"} /\ q # <<>>
    /\ wire' = IF link = "up" THEN [wire EXCEPT ![Head(q).g] = Append(@, Msg(Head(q).t, Head(q).n))] ELSE wire
    /\ q' = Tail(q)
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, stopping, registered, sConn, alive, stopReq, toSrv, lost, nFail, nSCrash,
                   nShut, nUser, ev, quitRead>>

\* the connector sees cub_master's connection closed: an HA server shuts itself down (m_stop)
ServerSeesMasterGone ==
    /\ srvUp /\ link = "masGone"
    \* dead-ok: `MasterCrash`, `MasterStart`, `ServerSeesMasterGone` in `HaGroupImpl.liveness`: no cub_master crash there, as in `HaG...
    /\ link' = "none"
    /\ toSrv' = NoMsgs
    /\ UNCHANGED <<ent, entGen, mUp, mEp, srvUp, stopping, registered, sConn, alive, stopReq, wire, q, lost, nFail, nSCrash,
                   nShut, nUser, ev, quitRead>>

\* css_ha_group_stop_all: the server stops, because a user stops it or because it lost its cub_master
ServerShutdown ==
    /\ srvUp /\ ~stopping
    /\ nShut < MaxShut \/ (registered /\ link = "none")
    /\ stopping' = TRUE
    /\ nShut' = nShut + 1
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, srvUp, registered, sConn, alive, stopReq, toSrv, wire, q, lost, nFail, nSCrash,
                   nUser, ev, quitRead>>

ServerExit ==
    /\ srvUp /\ stopping
    /\ ProcessEnds
    /\ UNCHANGED <<ent, entGen, mUp, mEp, sConn, wire, nFail, nSCrash, nShut, nUser, ev, quitRead>>

ServerCrash ==
    /\ srvUp /\ ~stopping /\ nSCrash < MaxSCrash
    /\ ProcessEnds
    /\ nSCrash' = nSCrash + 1
    /\ UNCHANGED <<ent, entGen, mUp, mEp, sConn, wire, nFail, nShut, nUser, ev, quitRead>>

ServerStart ==
    /\ ~srvUp
    /\ srvUp' = TRUE
    /\ UNCHANGED <<ent, entGen, mUp, mEp, link, stopping, registered, sConn, alive, stopReq, toSrv, wire, q, lost, nFail,
                   nSCrash, nShut, nUser, ev, quitRead>>

Terminated ==
    /\ \/ /\ toSrv = NoMsgs /\ wire = NoMsgs /\ q = <<>> /\ link = "up" /\ ~stopping
          /\ \A g \in Groups : ent[g] \in {"none", "registered"} /\ stopReq[g] = {}
       \/ \E g \in Groups : entGen[g] = MaxGen
    /\ UNCHANGED vars

Next ==
    \/ \E g \in Groups : UserStart(g) \/ Restart(g) \/ UserStop(g) \/ StopJob(g) \/ MasterEscalate(g)
    \/ \E g \in Groups : MasterRecv(g) \/ ServerRecv(g)
    \/ MasterSeesServerGone \/ MasterCrash \/ MasterStart
    \/ ServerRegister \/ ServerSeesMasterGone \/ ServerShutdown \/ ServerExit \/ ServerCrash \/ ServerStart
    \/ \E g \in Groups : \E n \in alive[g] :
          GroupFails(g, n) \/ GroupStopped(g, n) \/ GroupQuits(g, n) \/ GroupEndsSilent(g, n)
    \/ QSend
    \/ Terminated

Spec == Init /\ [][Next]_vars

\* the fairness of HaGroup (C4-C6) on the implementation's steps, with cub_master's confirm job (Escalate = kill_server):
\* cub_master's resource jobs run, the server reads its requests, sends its queued notices, registers, and a server
\* that stops its groups exits
Fairness ==
    /\ \A g \in Groups : WF_vars(Restart(g)) /\ WF_vars(MasterRecv(g)) /\ WF_vars(ServerRecv(g))
    /\ \A g \in Groups : WF_vars(MasterEscalate(g))
    /\ WF_vars(QSend) /\ WF_vars(MasterSeesServerGone) /\ WF_vars(MasterStart)
    /\ WF_vars(ServerRegister) /\ WF_vars(ServerSeesMasterGone) /\ WF_vars(ServerExit) /\ WF_vars(ServerStart)
LiveSpec == Spec /\ Fairness

----------------------------------------------------------------------------
\* @type: ({t: Str, n: Int}, Set(Str)) => Bool;
MsgOK(m, types) == m.t \in types /\ m.n \in 1..MaxGen

TypeOK ==
    /\ ent \in [Groups -> {"none", "started", "registered", "dead", "dereg"}]
    /\ entGen \in [Groups -> 0..MaxGen]
    /\ mUp \in BOOLEAN /\ mEp \in 0..MaxMCrash
    /\ link \in {"none", "up", "srvGone", "masGone"}
    /\ srvUp \in BOOLEAN /\ stopping \in BOOLEAN /\ registered \in BOOLEAN /\ sConn \in Nat
    /\ DOMAIN alive = Groups /\ DOMAIN stopReq = Groups
    /\ DOMAIN toSrv = Groups /\ DOMAIN wire = Groups /\ DOMAIN lost = Groups
    /\ \A g \in Groups :
          /\ alive[g] \subseteq 1..MaxGen /\ stopReq[g] \subseteq alive[g]
          /\ \A i \in DOMAIN toSrv[g] : MsgOK(toSrv[g][i], {"start", "stop"})
          /\ \A i \in DOMAIN wire[g] : MsgOK(wire[g][i], {"started", "ended", "quit"})
          /\ \A i \in DOMAIN lost[g] : MsgOK(lost[g][i], {"started", "ended", "quit"})
    /\ \A i \in DOMAIN q : q[i].g \in Groups /\ MsgOK(Msg(q[i].t, q[i].n), {"started", "ended", "quit"})
    /\ nFail \in 0..MaxFail /\ nSCrash \in 0..MaxSCrash /\ nShut \in 0..(MaxShut + MaxMCrash) /\ nUser \in 0..MaxUser
    /\ ev \in SUBSET {"refused", "failed", "stopped", "escalated", "quit"}
    /\ quitRead \in [Groups -> BOOLEAN]

\* C1 on the server's own table: one group per kind and peer, whatever entries ask for it
OneGroup ==
    /\ \A g \in Groups : Cardinality(alive[g]) <= 1
    /\ \A g, h \in Groups : g # h /\ Key[g] = Key[h] => alive[g] = {} \/ alive[h] = {}

\* what the mapping below relies on
ProcessShape ==
    /\ ~srvUp => ~stopping /\ ~registered /\ q = <<>> /\ \A g \in Groups : alive[g] = {}
    /\ (\E g \in Groups : alive[g] # {}) \/ q # <<>> => registered
    /\ (\E g \in Groups : lost[g] # <<>>) => link = "srvGone" /\ q = <<>>
    /\ link = "up" => srvUp /\ mUp /\ registered
    /\ link = "masGone" => srvUp /\ registered

\* witnesses
NotQuit == ~(\E g \in Groups : quitRead[g])
NotRefused == "refused" \notin ev
NotEscalated == ~("escalated" \in ev /\ link = "up" /\ \E g \in Groups : ent[g] = "none" /\ entGen[g] >= 1)
\* a notice was queued and never sent: the server died first, and the entry was started again all the same
NotLostNotice == ~(\E g \in Groups : lost[g] # <<>>)
NotRestartedAfterLoss == ~(nSCrash >= 1 /\ "failed" \in ev /\ \E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2)
\* a server that stopped by itself: its groups ended silently and were started again in the next server
NotRestartedAfterShutdown == ~(nShut >= 1 /\ nSCrash = 0 /\ nFail = 0 /\ ev = {}
                               /\ \E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2)

\* the witnesses of HaGroup's outcomes, on the implementation (path tests of the code, MAP.md "Path tests")
NotRestartedAfterFail == ~(\E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2 /\ "failed" \in ev)
NotRestartedAfterCrash == ~(nSCrash >= 1 /\ \E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2 /\ ev = {})
NotStopped == ~("stopped" \in ev /\ \E g \in Groups : entGen[g] >= 1 /\ ent[g] = "none" /\ mEp = 0)
NotCollateral == ~("escalated" \in ev /\ nFail = 0 /\ nSCrash = 0 /\ mEp = 0
                   /\ \E g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2)

\* C4-C6 on the implementation's entries
Restarted == \A g \in Groups : (ent[g] = "dead") ~> (ent[g] # "dead")
StopDone == \A g \in Groups : (ent[g] = "dereg") ~> (ent[g] # "dereg")
Settles == <>[](\A g \in Groups : ent[g] \in {"none", "registered"})
\* the end of a run of the liveness cfg: an entry started again is registered and nothing is in flight
Finished == /\ link = "up" /\ q = <<>> /\ toSrv = NoMsgs /\ wire = NoMsgs /\ ~stopping
            /\ \A g \in Groups : ent[g] = "registered" /\ entGen[g] >= 2
NotFinished == ~Finished

----------------------------------------------------------------------------
\* The refinement mapping. A server that stops its groups is, for the design's model, a server that is gone:
\* it starts nothing, reads nothing and says nothing, and what is left of it ends with the process.
\* @type: (Str -> Set(Int)) => Str -> Set({c: Int, n: Int});
Ids(f) == [g \in Groups |-> {[c |-> sConn, n |-> n] : n \in f[g]}]

AbsSrvUp == srvUp /\ ~stopping
AbsLink == IF stopping /\ link = "up" THEN "srvGone" ELSE IF stopping /\ link = "masGone" THEN "none" ELSE link
AbsAlive == IF stopping THEN [g \in Groups |-> {}] ELSE Ids(alive)
AbsStopReq == IF stopping THEN [g \in Groups |-> {}] ELSE IF link = "none" THEN Ids(alive) ELSE Ids(stopReq)
AbsToSrv == IF stopping THEN NoMsgs ELSE toSrv
AbsToMas == IF link \in {"up", "srvGone"}
            THEN [g \in Groups |-> wire[g] \o lost[g] \o Proj(q, g)]
            ELSE NoMsgs

H == INSTANCE HaGroup WITH
        MaxSCrash <- MaxSCrash + MaxShut + MaxMCrash, GenReset <- TRUE, UseGen <- FALSE, Escalate <- "kill_server",
        Mutant <- "none",
        srvUp <- AbsSrvUp, link <- AbsLink, alive <- AbsAlive, stopReq <- AbsStopReq,
        toSrv <- AbsToSrv, toMas <- AbsToMas, nSCrash <- nSCrash + nShut

Refines == H!Spec
AbsTruthfulEntry == H!TruthfulEntry
AbsNoOrphanGroup == H!NoOrphanGroup
AbsQuitRemoves == H!QuitRemoves
=============================================================================
