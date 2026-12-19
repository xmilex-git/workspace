--------------------------- MODULE FnStatusProbe ---------------------------
(* CBRD-27430 (cbrd_23633): fn_status lifecycle published by a direct_handoff
   session thread for the broker's ST status probe (src/connection/adoption.hpp,
   src/connection/adoption.cpp, src/connection/driver_session.cpp).

   Before this fix, handle_handoff initialized entry.fn_status to
   FN_STATUS_PROBE_BUSY and registry_set_fn_status had zero callers, so ST
   probes reported BUSY forever even after login, request completion, or loop
   exit.  Now the session thread updates entry.fn_status under registry_mutex
   at each boundary: CONN after login, BUSY in registry_request_begin (after
   releasing current_session->mutex), DONE after cas_process_request returns,
   and IDLE after the request loop exits.

   Claims:
     C7 (PublishedTruth): whenever no fn_status update is pending, entry.fn_status
         matches the session's current lifecycle phase.
     C8 (ProbeMatchesPublished): an ST probe taken when no update is pending
         observes the exact fn_status of the session's current phase.
     C9 (NotStuckBusy): once a session is at idle/done/exited and no update is
         pending, fn_status is never BUSY (and a subsequent ST probe reads the
         non-BUSY value). *)
EXTENDS Naturals

CONSTANTS NS, Mutant

Mutants == {"none", "no_fn_status_update", "stuck_done"}

ASSUME Assm ==
  /\ NS \in Nat \ {0}
  /\ Mutant \in Mutants

S == 1..NS

StatusVals == {"NONE", "IDLE", "CONN", "BUSY", "DONE"}
Phases == {"adopted", "idle", "busy", "done", "exited", "gone"}

ExpectedStatus(p) ==
  CASE p = "adopted" -> "BUSY"
    [] p = "idle"    -> "CONN"
    [] p = "busy"    -> "BUSY"
    [] p = "done"    -> "DONE"
    [] p = "exited"  -> "IDLE"
    [] OTHER         -> "NONE"

VARIABLES phase, fnStatus, pending, probeVal, probeAtPhase, probeAtPending,
  sawFullCycle, sawExitedIdle

vars == <<phase, fnStatus, pending, probeVal, probeAtPhase, probeAtPending,
  sawFullCycle, sawExitedIdle>>

TypeOK ==
  /\ phase \in [S -> Phases]
  /\ fnStatus \in [S -> StatusVals]
  /\ pending \in [S -> StatusVals]
  /\ probeVal \in [S -> StatusVals]
  /\ probeAtPhase \in [S -> Phases]
  /\ probeAtPending \in [S -> BOOLEAN]
  /\ sawFullCycle \in BOOLEAN
  /\ sawExitedIdle \in BOOLEAN

Init ==
  /\ phase = [s \in S |-> "adopted"]
  /\ fnStatus = [s \in S |-> "BUSY"]
  /\ pending = [s \in S |-> "NONE"]
  /\ probeVal = [s \in S |-> "NONE"]
  /\ probeAtPhase = [s \in S |-> "adopted"]
  /\ probeAtPending = [s \in S |-> FALSE]
  /\ sawFullCycle = FALSE
  /\ sawExitedIdle = FALSE

(* driver_session.cpp:1472: after login completes, publish CONN *)
Login(s) ==
  /\ phase[s] = "adopted"
  /\ pending[s] = "NONE"
  /\ phase' = [phase EXCEPT ![s] = "idle"]
  /\ pending' = [pending EXCEPT ![s] = IF Mutant = "no_fn_status_update" THEN "NONE" ELSE "CONN"]
  /\ UNCHANGED <<fnStatus, probeVal, probeAtPhase, probeAtPending, sawFullCycle, sawExitedIdle>>

(* adoption.cpp:657: registry_request_begin releases session->mutex, then publishes BUSY *)
ReqBegin(s) ==
  /\ phase[s] \in {"idle", "done"}
  /\ pending[s] = "NONE"
  /\ phase' = [phase EXCEPT ![s] = "busy"]
  /\ pending' = [pending EXCEPT ![s] =
       IF Mutant \in {"no_fn_status_update", "stuck_done"} THEN "NONE" ELSE "BUSY"]
  /\ UNCHANGED <<fnStatus, probeVal, probeAtPhase, probeAtPending, sawFullCycle, sawExitedIdle>>

(* driver_session.cpp:574: after cas_process_request returns, publish DONE *)
ReqEnd(s) ==
  /\ phase[s] = "busy"
  /\ pending[s] = "NONE"
  /\ phase' = [phase EXCEPT ![s] = "done"]
  /\ pending' = [pending EXCEPT ![s] = IF Mutant = "no_fn_status_update" THEN "NONE" ELSE "DONE"]
  /\ UNCHANGED <<fnStatus, probeVal, probeAtPhase, probeAtPending, sawFullCycle, sawExitedIdle>>

(* driver_session.cpp:597: after request loop exits, publish IDLE *)
LoopExit(s) ==
  /\ phase[s] \in {"idle", "done"}
  /\ pending[s] = "NONE"
  /\ phase' = [phase EXCEPT ![s] = "exited"]
  /\ pending' = [pending EXCEPT ![s] = IF Mutant = "no_fn_status_update" THEN "NONE" ELSE "IDLE"]
  /\ UNCHANGED <<fnStatus, probeVal, probeAtPhase, probeAtPending, sawFullCycle, sawExitedIdle>>

(* adoption.cpp: registry_set_fn_status under registry_mutex *)
PublishStatus(s) ==
  /\ pending[s] # "NONE"
  /\ fnStatus' = [fnStatus EXCEPT ![s] = pending[s]]
  /\ pending' = [pending EXCEPT ![s] = "NONE"]
  /\ UNCHANGED <<phase, probeVal, probeAtPhase, probeAtPending, sawFullCycle, sawExitedIdle>>

(* adoption.cpp: registry_session_finished erases the registry entry *)
SessionEnd(s) ==
  /\ phase[s] = "exited"
  /\ pending[s] = "NONE"
  /\ phase' = [phase EXCEPT ![s] = "gone"]
  /\ fnStatus' = [fnStatus EXCEPT ![s] = "NONE"]
  /\ UNCHANGED <<pending, probeVal, probeAtPhase, probeAtPending, sawFullCycle, sawExitedIdle>>

(* adoption.cpp: handle_status ST probe reads entry.fn_status under registry_mutex *)
ProbeRead(s) ==
  /\ probeVal' = [probeVal EXCEPT ![s] = fnStatus[s]]
  /\ probeAtPhase' = [probeAtPhase EXCEPT ![s] = phase[s]]
  /\ probeAtPending' = [probeAtPending EXCEPT ![s] = (pending[s] # "NONE")]
  /\ sawFullCycle' = (sawFullCycle \/ (phase[s] = "done" /\ pending[s] = "NONE" /\ fnStatus[s] = "DONE"))
  /\ sawExitedIdle' = (sawExitedIdle \/ (phase[s] = "exited" /\ pending[s] = "NONE" /\ fnStatus[s] = "IDLE"))
  /\ UNCHANGED <<phase, fnStatus, pending>>

Next ==
  \E s \in S :
    \/ Login(s)
    \/ ReqBegin(s)
    \/ ReqEnd(s)
    \/ LoopExit(s)
    \/ PublishStatus(s)
    \/ SessionEnd(s)
    \/ ProbeRead(s)

Spec == Init /\ [][Next]_vars

(* Safety invariants *)
PublishedTruth ==
  \A s \in S :
    (phase[s] # "gone" /\ pending[s] = "NONE") => fnStatus[s] = ExpectedStatus(phase[s])

ProbeMatchesPublished ==
  \A s \in S :
    (probeAtPhase[s] # "gone" /\ ~probeAtPending[s] /\ probeVal[s] # "NONE")
      => probeVal[s] = ExpectedStatus(probeAtPhase[s])

NotStuckBusy ==
  \A s \in S :
    (phase[s] \in {"idle", "done", "exited"} /\ pending[s] = "NONE")
      => fnStatus[s] # "BUSY"

(* Witnesses (violated when reached) *)
NotFullCycle == ~sawFullCycle
NotExitedIdle == ~sawExitedIdle

=============================================================================
