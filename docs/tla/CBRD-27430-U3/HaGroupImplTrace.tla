------------------------- MODULE HaGroupImplTrace -------------------------
(* Trace validation: is a run of the instrumented build (TLATRACE lines of cub_master and of its cub_server on one
   node, ordered by one clock) a behavior of HaGroupImpl? Each event must be the action it names with the logged
   outcome. The end of a process is not logged (SIGKILL, exit): ServerExit, ServerCrash, MasterCrash and the two
   starts may happen in between. Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS HaGroupImpl, HaGroupImplTraceData

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
    /\ i < Len(TraceLog)
    /\ i' = i + 1
    /\ \/ Ev.a = "UserStart" /\ UserStart(Ev.g)
       \/ Ev.a = "Restart" /\ Restart(Ev.g)
       \/ Ev.a = "UserStop" /\ UserStop(Ev.g) /\ (Ev.k = "dead" <=> ent[Ev.g] = "dead")
       \/ Ev.a = "MasterRecv" /\ MasterRecv(Ev.g) /\ Head(wire[Ev.g]).t = Ev.t
       \/ Ev.a = "MasterSeesServerGone" /\ MasterSeesServerGone
       \/ Ev.a = "MasterEscalate" /\ MasterEscalate(Ev.g)
       \/ Ev.a = "ServerRegister" /\ ServerRegister
       \/ /\ Ev.a = "ServerRecv" /\ ServerRecv(Ev.g) /\ Head(toSrv[Ev.g]).t = Ev.t
          /\ Ev.t = "start" =>
                \/ Ev.r = "started" /\ alive'[Ev.g] # alive[Ev.g]
                \/ Ev.r = "refused" /\ alive' = alive /\ q' # q
                \/ Ev.r = "ignored" /\ stopping
       \/ /\ Ev.a = "GroupEnd"
          /\ \E n \in alive[Ev.g] :
                \/ Ev.t = "ended" /\ (GroupFails(Ev.g, n) \/ GroupStopped(Ev.g, n))
                \/ Ev.t = "quit" /\ (GroupQuits(Ev.g, n) \/ (link = "none" /\ GroupStopped(Ev.g, n)))
                \/ Ev.t = "silent" /\ GroupEndsSilent(Ev.g, n)
       \/ Ev.a = "QSend" /\ QSend /\ Head(q).g = Ev.g /\ Head(q).t = Ev.t
       \/ Ev.a = "ServerSeesMasterGone" /\ ServerSeesMasterGone
       \/ Ev.a = "ServerShutdown" /\ ServerShutdown

Hidden == (ServerExit \/ ServerCrash \/ MasterCrash \/ ServerStart \/ MasterStart) /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
