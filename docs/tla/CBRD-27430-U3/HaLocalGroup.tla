---------------------------- MODULE HaLocalGroup ----------------------------
(* CBRD-27430 (cbrd_27749-1): non-HA local thread groups (ha_mode=off) between
   single-threaded cub_master and cub_server (src/executables/master.c,
   src/executables/master_request.c, src/executables/master_heartbeat.c).

   When ha_mode=off, hb_Resource and hb_Cluster are NULL.  cub_master tracks
   manually started copylogdb/applylogdb thread groups in hb_Local_groups and
   routes SERVER_START_HA_GROUP / SERVER_STOP_HA_GROUP / SERVER_HA_GROUP_NOTICE
   over the server's existing master socket.  Unlike HA mode, an ENDED notice
   (or ENDED_FOR_GOOD) removes the entry with no auto-restart, and server exit
   clears every entry bound to that server connection.

   Claims:
     NoOrphanGroup: a running thread group on a live server always has an entry
         in hb_Local_groups.
     TruthfulRegistered: an entry marked REGISTERED has its group running, or
         an ENDED notice is already queued, or the server died.
     NoDeregLost: once LocalStop marks an entry DEREGISTERED, a delayed STARTED
         notice never turns it back to REGISTERED.
     CleanAfterServerGone: once MasterServerGone runs after server exit, no
         entry remains for that server connection. *)
EXTENDS Naturals, Sequences

CONSTANTS NG, MaxQueue, Mutant

Mutants == {"none", "no_cleanup_on_gone", "keep_on_ended", "overwrite_dereg"}

ASSUME Assm ==
  /\ NG \in Nat \ {0}
  /\ MaxQueue \in Nat \ {0}
  /\ Mutant \in Mutants

G == 1..NG

VARIABLES entry, grp, toSrv, notices, alive, masterCleaned, deregFlag,
  sawFullCycle, sawStopBeforeStarted, sawServerGone, sawEndedBeforeCleanup

vars == <<entry, grp, toSrv, notices, alive, masterCleaned, deregFlag,
  sawFullCycle, sawStopBeforeStarted, sawServerGone, sawEndedBeforeCleanup>>

EntryStates == {"none", "started", "registered", "deregistered"}
GrpStates == {"none", "running"}

HasNotice(g, kind) ==
  \E i \in 1..Len(notices) : notices[i].g = g /\ notices[i].kind = kind

HasCmd(g, cmd) ==
  \E i \in 1..Len(toSrv) : toSrv[i].g = g /\ toSrv[i].cmd = cmd

TypeOK ==
  /\ entry \in [G -> EntryStates]
  /\ grp \in [G -> GrpStates]
  /\ toSrv \in Seq([g : G, cmd : {"START", "STOP"}])
  /\ Len(toSrv) <= MaxQueue
  /\ notices \in Seq([g : G, kind : {"STARTED", "ENDED"}])
  /\ Len(notices) <= MaxQueue
  /\ alive \in BOOLEAN
  /\ masterCleaned \in BOOLEAN
  /\ deregFlag \in [G -> BOOLEAN]
  /\ sawFullCycle \in BOOLEAN
  /\ sawStopBeforeStarted \in BOOLEAN
  /\ sawServerGone \in BOOLEAN
  /\ sawEndedBeforeCleanup \in BOOLEAN

Init ==
  /\ entry = [g \in G |-> "none"]
  /\ grp = [g \in G |-> "none"]
  /\ toSrv = <<>>
  /\ notices = <<>>
  /\ alive = TRUE
  /\ masterCleaned = FALSE
  /\ deregFlag = [g \in G |-> FALSE]
  /\ sawFullCycle = FALSE
  /\ sawStopBeforeStarted = FALSE
  /\ sawServerGone = FALSE
  /\ sawEndedBeforeCleanup = FALSE

(* hb_local_group_start: caller checks AF_UNIX peer and inserts STARTED entry *)
LocalStart(g) ==
  /\ alive
  /\ entry[g] = "none"
  /\ Len(toSrv) < MaxQueue
  /\ toSrv' = Append(toSrv, [g |-> g, cmd |-> "START"])
  /\ entry' = [entry EXCEPT ![g] = "started"]
  /\ UNCHANGED <<grp, notices, alive, masterCleaned, deregFlag,
       sawFullCycle, sawStopBeforeStarted, sawServerGone, sawEndedBeforeCleanup>>

(* hb_local_group_stop: marks DEREGISTERED and sends SERVER_STOP_HA_GROUP *)
LocalStop(g) ==
  /\ entry[g] \in {"started", "registered"}
  /\ Len(toSrv) < MaxQueue
  /\ toSrv' = Append(toSrv, [g |-> g, cmd |-> "STOP"])
  /\ entry' = [entry EXCEPT ![g] = "deregistered"]
  /\ deregFlag' = [deregFlag EXCEPT ![g] = TRUE]
  /\ UNCHANGED <<grp, notices, alive, masterCleaned,
       sawFullCycle, sawStopBeforeStarted, sawServerGone, sawEndedBeforeCleanup>>

(* master_connector.cpp: ha_group_request -> css_ha_group_start *)
SrvRecvStart ==
  /\ alive
  /\ Len(toSrv) > 0
  /\ Head(toSrv).cmd = "START"
  /\ Len(notices) < MaxQueue
  /\ LET g == Head(toSrv).g IN
       /\ toSrv' = Tail(toSrv)
       /\ IF grp[g] = "none"
          THEN /\ grp' = [grp EXCEPT ![g] = "running"]
               /\ notices' = Append(notices, [g |-> g, kind |-> "STARTED"])
          \* dead-ok: LocalStart prevents a second START while entry is active
          ELSE /\ grp' = grp
               /\ notices' = Append(notices, [g |-> g, kind |-> "ENDED"])
  /\ UNCHANGED <<entry, alive, masterCleaned, deregFlag,
       sawFullCycle, sawStopBeforeStarted, sawServerGone, sawEndedBeforeCleanup>>

(* master_connector.cpp: ha_group_request -> css_ha_group_stop *)
SrvRecvStop ==
  /\ alive
  /\ Len(toSrv) > 0
  /\ Head(toSrv).cmd = "STOP"
  /\ LET g == Head(toSrv).g IN
       /\ toSrv' = Tail(toSrv)
       /\ IF grp[g] = "running"
          THEN /\ Len(notices) < MaxQueue
               /\ grp' = [grp EXCEPT ![g] = "none"]
               /\ notices' = Append(notices, [g |-> g, kind |-> "ENDED"])
          ELSE /\ grp' = grp
               /\ notices' = notices
  /\ UNCHANGED <<entry, alive, masterCleaned, deregFlag,
       sawFullCycle, sawStopBeforeStarted, sawServerGone, sawEndedBeforeCleanup>>

(* css_ha_group_thread ends on its own (normal exit, error, or NO_RESTART) *)
SrvGroupExit(g) ==
  /\ alive
  /\ grp[g] = "running"
  /\ Len(notices) < MaxQueue
  /\ grp' = [grp EXCEPT ![g] = "none"]
  /\ notices' = Append(notices, [g |-> g, kind |-> "ENDED"])
  /\ UNCHANGED <<entry, toSrv, alive, masterCleaned, deregFlag,
       sawFullCycle, sawStopBeforeStarted, sawServerGone, sawEndedBeforeCleanup>>

(* hb_local_group_notice: STARTED moves started->registered; ENDED removes entry *)
MasterRecvNotice ==
  /\ Len(notices) > 0
  /\ LET msg == Head(notices)
         g == msg.g
     IN
       /\ notices' = Tail(notices)
       /\ IF msg.kind = "STARTED"
          THEN IF entry[g] = "started"
               THEN /\ entry' = [entry EXCEPT ![g] = "registered"]
                    /\ deregFlag' = deregFlag
                    /\ sawStopBeforeStarted' = sawStopBeforeStarted
               ELSE IF entry[g] = "deregistered"
                    THEN /\ entry' = IF Mutant = "overwrite_dereg"
                                     THEN [entry EXCEPT ![g] = "registered"]
                                     ELSE entry
                         /\ deregFlag' = deregFlag
                         /\ sawStopBeforeStarted' = TRUE
                    \* dead-ok: STARTED is sent only after LocalStart inserted started/deregistered
                    ELSE /\ entry' = entry
                         /\ deregFlag' = deregFlag
                         /\ sawStopBeforeStarted' = sawStopBeforeStarted
          ELSE /\ entry' = IF Mutant = "keep_on_ended" THEN entry ELSE [entry EXCEPT ![g] = "none"]
               /\ deregFlag' = IF Mutant = "keep_on_ended" THEN deregFlag ELSE [deregFlag EXCEPT ![g] = FALSE]
               /\ sawStopBeforeStarted' = sawStopBeforeStarted
       /\ sawFullCycle' = (sawFullCycle \/ (msg.kind = "ENDED" /\ entry[g] = "deregistered"))
       /\ sawEndedBeforeCleanup' = (sawEndedBeforeCleanup \/ (msg.kind = "ENDED" /\ entry[g] = "registered"))
  /\ UNCHANGED <<grp, toSrv, alive, masterCleaned, sawServerGone>>

(* cub_server dies or closes its socket *)
ServerCrash ==
  /\ alive
  /\ alive' = FALSE
  /\ grp' = [g \in G |-> "none"]
  /\ toSrv' = <<>>
  /\ notices' = <<>>
  /\ masterCleaned' = FALSE
  /\ UNCHANGED <<entry, deregFlag, sawFullCycle, sawStopBeforeStarted, sawServerGone, sawEndedBeforeCleanup>>

(* master.c calls hb_local_group_server_gone before removing server entry *)
MasterServerGone ==
  /\ ~alive
  /\ ~masterCleaned
  /\ masterCleaned' = TRUE
  /\ entry' = IF Mutant = "no_cleanup_on_gone" THEN entry ELSE [g \in G |-> "none"]
  /\ deregFlag' = IF Mutant = "no_cleanup_on_gone" THEN deregFlag ELSE [g \in G |-> FALSE]
  /\ sawServerGone' = (sawServerGone \/ (\E g \in G : entry[g] # "none"))
  /\ UNCHANGED <<grp, toSrv, notices, alive,
       sawFullCycle, sawStopBeforeStarted, sawEndedBeforeCleanup>>

(* Terminal stutter after server exit and master cleanup *)
Done ==
  /\ ~alive
  /\ masterCleaned
  /\ UNCHANGED vars

Next ==
  \/ \E g \in G : LocalStart(g) \/ LocalStop(g) \/ SrvGroupExit(g)
  \/ SrvRecvStart
  \/ SrvRecvStop
  \/ MasterRecvNotice
  \/ ServerCrash
  \/ MasterServerGone
  \/ Done

Spec == Init /\ [][Next]_vars

(* Safety invariants *)
NoOrphanGroup ==
  \A g \in G : grp[g] = "running" => entry[g] # "none"

TruthfulRegistered ==
  \A g \in G :
    entry[g] = "registered" => (grp[g] = "running" \/ HasNotice(g, "ENDED") \/ ~alive)

CleanAfterServerGone ==
  (~alive /\ masterCleaned) => \A g \in G : entry[g] = "none"

NoDeregResurrected ==
  \A g \in G : deregFlag[g] => entry[g] # "registered"

(* Witnesses *)
NotFullCycle == ~sawFullCycle
NotStopBeforeStarted == ~sawStopBeforeStarted
NotServerGone == ~sawServerGone

=============================================================================
