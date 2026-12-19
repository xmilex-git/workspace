------------------------------ MODULE KillRetry ------------------------------
(* CBRD-27430: xlogtb_kill_tran_index retry loop under shared cub_server PID
   (src/transaction/log_tran_table.c).

   Folded local sessions can share cub_server's PID, so user/host/pid alone
   cannot distinguish a killed session from a new client that reused the same
   transaction index slot between retry iterations.  Once signaled, the killer
   records target_client_id and target_trid and stops retrying as soon as a
   snapshot shows the slot empty or occupied by a different client (or a
   different trid when client_id is negative).

   Not claimed: the single-iteration TOCTOU window between TR_TABLE_CS_EXIT and
   logtb_slam_transaction, which takes only tran_index.

   Claims (numbered after KillWake's C1-C3 in MAP.md):
     C4 (NoRetrySlamAfterObservedReuse): once signaled, if a snapshot observes
         a different occupant, the killer never calls logtb_slam_transaction
         again and finishes with killed.
     C5 (StopWhenSlotEmptyAfterSignal): once signaled, if a snapshot observes
         an empty slot, the killer finishes with killed rather than not_found.
     C6 (MismatchBeforeSignalErrors): before signaling, a user/host/pid
         mismatch never slams and finishes with mismatch. *)
EXTENDS Integers

CONSTANTS MaxRetry, MaxTrid, AllowUnassignedCid, Mutant

\* apalache-type: MaxRetry Int
\* apalache-type: MaxTrid Int
\* apalache-type: AllowUnassignedCid Bool
\* apalache-type: Mutant Str
\* apalache-type: active Bool
\* apalache-type: slotCid Int
\* apalache-type: slotTrid Int
\* apalache-type: slotMatch Bool
\* apalache-type: nextTrid Int
\* apalache-type: kpc Str
\* apalache-type: iter Int
\* apalache-type: signaled Bool
\* apalache-type: targetCid Int
\* apalache-type: targetTrid Int
\* apalache-type: snapActive Bool
\* apalache-type: snapCid Int
\* apalache-type: snapTrid Int
\* apalache-type: snapMatch Bool
\* apalache-type: slams Int
\* apalache-type: outcome Str
\* apalache-type: slammedAfterReuse Bool
\* apalache-type: slammedMismatch Bool
\* apalache-type: retriedSameClient Bool
\* apalache-type: stoppedOnReuse Bool

Mutants == {"none", "pid_only", "no_signal_empty_ok", "mismatch_slams"}

ASSUME Assm ==
  /\ MaxRetry \in Nat \ {0}
  /\ MaxTrid \in Nat \ {0}
  /\ AllowUnassignedCid \in BOOLEAN
  /\ Mutant \in Mutants

Cids == IF AllowUnassignedCid THEN {-1, 1, 2} ELSE {1, 2}

VARIABLES active, slotCid, slotTrid, slotMatch, nextTrid,
  kpc, iter, signaled, targetCid, targetTrid,
  snapActive, snapCid, snapTrid, snapMatch,
  slams, outcome,
  slammedAfterReuse, slammedMismatch, retriedSameClient, stoppedOnReuse

slotVars == <<active, slotCid, slotTrid, slotMatch, nextTrid>>
killVars == <<kpc, iter, signaled, targetCid, targetTrid, snapActive, snapCid, snapTrid, snapMatch, slams, outcome>>
\* @type: <<Bool, Bool, Bool, Bool>>;
ghostVars == <<slammedAfterReuse, slammedMismatch, retriedSameClient, stoppedOnReuse>>
vars == <<slotVars, killVars, ghostVars>>

SameOccupant ==
  /\ snapMatch
  /\ IF targetCid >= 0
       THEN snapCid = targetCid
       ELSE snapTrid = targetTrid

TypeOK ==
  /\ active \in BOOLEAN
  /\ slotCid \in Cids
  /\ slotTrid \in 0..MaxTrid
  /\ slotMatch \in BOOLEAN
  /\ nextTrid \in 1..(MaxTrid + 1)
  /\ kpc \in {"read", "act", "sleep", "done"}
  /\ iter \in 0..MaxRetry
  /\ signaled \in BOOLEAN
  /\ targetCid \in {-1, 1, 2}
  /\ targetTrid \in 0..MaxTrid
  /\ snapActive \in BOOLEAN
  /\ snapCid \in Cids
  /\ snapTrid \in 0..MaxTrid
  /\ snapMatch \in BOOLEAN
  /\ slams \in 0..MaxRetry
  /\ outcome \in {"none", "killed", "not_found", "mismatch", "exhausted"}
  /\ slammedAfterReuse \in BOOLEAN
  /\ slammedMismatch \in BOOLEAN
  /\ retriedSameClient \in BOOLEAN
  /\ stoppedOnReuse \in BOOLEAN

Init ==
  /\ active \in BOOLEAN
  /\ slotCid \in Cids
  /\ slotTrid \in (IF active THEN 1..1 ELSE 0..0)
  /\ slotMatch \in BOOLEAN
  /\ nextTrid = IF active THEN 2 ELSE 1
  /\ kpc = "read"
  /\ iter = 0
  /\ signaled = FALSE
  /\ targetCid = -1
  /\ targetTrid = 0
  /\ snapActive = FALSE
  /\ snapCid = 1
  /\ snapTrid = 0
  /\ snapMatch = FALSE
  /\ slams = 0
  /\ outcome = "none"
  /\ slammedAfterReuse = FALSE
  /\ slammedMismatch = FALSE
  /\ retriedSameClient = FALSE
  /\ stoppedOnReuse = FALSE

(* Environment: the occupant of kill_tran_index exits. *)
ClientExit ==
  /\ active
  /\ kpc # "done"
  /\ active' = FALSE
  /\ slotTrid' = 0
  /\ UNCHANGED <<slotCid, slotMatch, nextTrid, killVars, ghostVars>>

(* Environment: a new session (possibly sharing cub_server's PID) reuses the empty slot. *)
ClientReuse(c, m) ==
  /\ ~active
  /\ kpc # "done"
  /\ nextTrid <= MaxTrid
  /\ active' = TRUE
  /\ slotCid' = c
  /\ slotTrid' = nextTrid
  /\ slotMatch' = m
  /\ nextTrid' = nextTrid + 1
  /\ UNCHANGED <<killVars, ghostVars>>

(* Environment: the same client starts a new transaction in the slot. *)
ClientNewTran ==
  /\ active
  /\ kpc # "done"
  /\ nextTrid <= MaxTrid
  /\ slotTrid' = nextTrid
  /\ nextTrid' = nextTrid + 1
  /\ UNCHANGED <<active, slotCid, slotMatch, killVars, ghostVars>>

(* TR_TABLE_CS_ENTER_READ_MODE snapshot + EXIT in xlogtb_kill_tran_index. *)
KRead ==
  /\ kpc = "read"
  /\ iter < MaxRetry
  /\ kpc' = "act"
  /\ iter' = iter + 1
  /\ snapActive' = active
  /\ snapCid' = slotCid
  /\ snapTrid' = slotTrid
  /\ snapMatch' = slotMatch
  /\ UNCHANGED <<slotVars, signaled, targetCid, targetTrid, slams, outcome, ghostVars>>

(* Decision and logtb_slam_transaction after releasing TR_TABLE_CS. *)
KAct ==
  /\ kpc = "act"
  /\ IF ~snapActive
       THEN /\ kpc' = "done"
            /\ outcome' = IF signaled /\ Mutant # "no_signal_empty_ok"
                            THEN "killed"
                            ELSE "not_found"
            /\ UNCHANGED <<signaled, targetCid, targetTrid, slams, ghostVars>>
       ELSE IF signaled
         THEN IF (IF Mutant = "pid_only" THEN snapMatch ELSE SameOccupant)
                THEN /\ kpc' = IF iter = MaxRetry THEN "done" ELSE "sleep"
                     /\ slams' = slams + 1
                     /\ outcome' = IF iter = MaxRetry THEN "exhausted" ELSE "none"
                     /\ slammedAfterReuse' = (slammedAfterReuse \/ ~SameOccupant)
                     /\ retriedSameClient' = (retriedSameClient \/ SameOccupant)
                     /\ UNCHANGED <<signaled, targetCid, targetTrid, slammedMismatch, stoppedOnReuse>>
                ELSE /\ kpc' = "done"
                     /\ outcome' = "killed"
                     /\ stoppedOnReuse' = TRUE
                     /\ UNCHANGED <<signaled, targetCid, targetTrid, slams, slammedAfterReuse, slammedMismatch, retriedSameClient>>
         ELSE IF snapMatch \/ Mutant = "mismatch_slams"
           THEN /\ kpc' = IF iter = MaxRetry THEN "done" ELSE "sleep"
                /\ signaled' = TRUE
                /\ targetCid' = snapCid
                /\ targetTrid' = snapTrid
                /\ slams' = slams + 1
                /\ outcome' = IF iter = MaxRetry THEN "exhausted" ELSE "none"
                /\ slammedMismatch' = (slammedMismatch \/ ~snapMatch)
                /\ UNCHANGED <<slammedAfterReuse, retriedSameClient, stoppedOnReuse>>
           ELSE /\ kpc' = "done"
                /\ outcome' = "mismatch"
                /\ UNCHANGED <<signaled, targetCid, targetTrid, slams, ghostVars>>
  /\ UNCHANGED <<slotVars, iter, snapActive, snapCid, snapTrid, snapMatch>>

(* thread_sleep_for(1s) between retry iterations. *)
KSleep ==
  /\ kpc = "sleep"
  /\ kpc' = "read"
  /\ UNCHANGED <<slotVars, iter, signaled, targetCid, targetTrid, snapActive, snapCid, snapTrid, snapMatch, slams, outcome, ghostVars>>

Finished ==
  /\ kpc = "done"
  /\ UNCHANGED vars

Next ==
  \/ ClientExit
  \/ \E c \in Cids, m \in BOOLEAN : ClientReuse(c, m)
  \/ ClientNewTran
  \/ KRead
  \/ KAct
  \/ KSleep
  \/ Finished

Spec == Init /\ [][Next]_vars

(* ---- safety properties ---- *)

\* C4: never slam again after a snapshot observed another occupant
NoRetrySlamAfterObservedReuse == ~slammedAfterReuse

\* C5: after signaling, an empty slot ends with killed, never not_found
StopWhenSlotEmptyAfterSignal == ~(signaled /\ outcome = "not_found")

\* C6: a mismatch before signaling never calls logtb_slam_transaction
MismatchBeforeSignalErrors == ~slammedMismatch

(* ---- inductive invariant ---- *)

WfSlot ==
  /\ active => slotTrid >= 1 /\ slotTrid < nextTrid
  /\ ~active => slotTrid = 0
  /\ nextTrid >= 1 /\ nextTrid <= MaxTrid + 1

WfKill ==
  /\ kpc = "read" => iter < MaxRetry /\ outcome = "none"
  /\ kpc = "act" => iter >= 1 /\ iter <= MaxRetry /\ outcome = "none"
  /\ kpc = "sleep" => iter >= 1 /\ iter < MaxRetry /\ signaled /\ outcome = "none"
  /\ kpc = "done" => outcome # "none"
  /\ signaled => slams >= 1 /\ targetTrid >= 1 /\ targetTrid < nextTrid
  /\ ~signaled => slams = 0 /\ targetTrid = 0
  /\ slams <= iter
  /\ kpc = "act" => slams < iter
  /\ kpc = "act" /\ snapActive => snapTrid >= 1 /\ snapTrid < nextTrid
  /\ kpc = "act" /\ ~snapActive => snapTrid = 0
  /\ (kpc = "done" /\ outcome = "mismatch") => ~signaled /\ slams = 0
  /\ (kpc = "done" /\ outcome = "killed") => signaled
  /\ (kpc = "done" /\ outcome = "not_found") => ~signaled

IndInv ==
  /\ TypeOK
  /\ WfSlot
  /\ WfKill
  /\ NoRetrySlamAfterObservedReuse
  /\ StopWhenSlotEmptyAfterSignal
  /\ MismatchBeforeSignalErrors

CInit ==
  /\ MaxRetry = 2
  /\ MaxTrid = 3
  /\ AllowUnassignedCid = TRUE
  /\ Mutant = "none"

(* ---- witnesses ---- *)
NotStoppedOnReuse == ~stoppedOnReuse
NotRetriedSameClient == ~retriedSameClient
NotEmptyAfterSignal == ~(outcome = "killed" /\ ~snapActive)
NotMismatch == ~(outcome = "mismatch")

===============================================================================
