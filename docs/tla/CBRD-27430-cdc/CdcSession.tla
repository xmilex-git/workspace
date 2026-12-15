---------------------------- MODULE CdcSession ----------------------------
(* The CDC session of a fold server (#719): which fold session owns the server's one CDC session
   (cdc_Session_owner), how a START_SESSION of another session takes it over, and what happens to the
   session that lost it. Plain TLA+, state-shaped: each action is one owner-lock section
   (a log_extract_owner_ function) or one step of a session thread around it.

   The design (orchestrator round 2 Q5, "revoke"): a START only moves the owner; the old owner's session ends
   itself at its next CDC request, or before the reply of the request it is serving (the owner is checked again
   before the reply). Develop's shape, where the START records the old owner and then ends that session's
   connection from the new owner's thread (develop network_interface_sr.cpp scdc_start_session,
   css_request_shutdown_conn), is kept as two mutants: end_by_id (the old owner found by its identity) and
   end_by_slot (found by the transaction slot it held).
*)
EXTENDS Naturals, FiniteSets

\* apalache-type: CdcS Set(Str)
\* apalache-type: NonDba Set(Str)
\* apalache-type: Other Set(Str)
\* apalache-type: Slots Set(Str)
\* apalache-type: MaxReq Int
\* apalache-type: Mutant Str
\* apalache-type: st Str -> Str
\* apalache-type: slot Str -> Str
\* apalache-type: pc Str -> Str
\* apalache-type: owner Str
\* apalache-type: pend Str -> Str
\* apalache-type: pendWho Str -> Str
\* apalache-type: nreq Str -> Int
\* apalache-type: endedBy Str -> Str
\* apalache-type: lost Str -> Bool
\* apalache-type: okAfterLost Bool
\* apalache-type: foreignEnd Bool
\* apalache-type: badLoss Bool
\* apalache-type: ownerEnded Bool

CONSTANTS CdcS,  \* sessions of CDC clients whose user is in the DBA group
  NonDba,      \* a session of a CDC client whose user is not
  Other,       \* sessions that never send a CDC request (csql, a driver)
  Slots,       \* transaction slots a session holds while it is open (reused after it ends)
  MaxReq,      \* CDC requests per session
  Mutant       \* "none" | "skip_dba" | "release_on_close" | "no_recheck" | "end_by_id" | "end_by_slot"

NoS == "nos"
Sess == CdcS \cup NonDba \cup Other
Senders == CdcS \cup NonDba
Kinds == {"start", "op", "end"}

VARIABLES st,  \* [Sess -> {"none","open","closed"}]: the session's connection
  slot,        \* [Sess -> Slots \cup {NoS}]: the transaction slot it holds while open
  pc,          \* [Sess -> {"idle","start","startEnd","op","opReply","end"}]: its thread on a CDC request
  owner,       \* cdc_Session_owner: the session that owns CDC, or NoS
  pend,        \* [Sess -> Sess \cup Slots \cup {NoS}]: mutants end_*: the handle of the old owner to end
  pendWho,     \* [Sess -> Sess \cup {NoS}]: ghost, the old owner that START recorded
  nreq,        \* [Sess -> 0..MaxReq]; the variables below are ghosts
  endedBy,     \* [Sess -> {"none","client","self","takeover"}]
  lost,        \* [Sess -> BOOLEAN]: another session's START took CDC from it while it was open
  okAfterLost, \* an ok reply reached a session's open connection after it lost CDC
  foreignEnd,  \* a takeover ended a session that was not the old owner it recorded
  badLoss,     \* the owner changed by an event other than its own END or another session's START
  ownerEnded   \* a takeover ended the session that owned CDC at that moment

vars == <<st, slot, pc, owner, pend, pendWho, nreq, endedBy, lost, okAfterLost, foreignEnd, badLoss, ownerEnded>>

TypeOK ==
  /\ st \in [Sess -> {"none", "open", "closed"}]
  /\ slot \in [Sess -> Slots \cup {NoS}]
  /\ pc \in [Sess -> {"idle", "start", "startEnd", "op", "opReply", "end"}]
  /\ owner \in Sess \cup {NoS}
  /\ pend \in [Sess -> Sess \cup Slots \cup {NoS}]
  /\ pendWho \in [Sess -> Sess \cup {NoS}]
  /\ nreq \in [Sess -> 0..MaxReq]
  /\ endedBy \in [Sess -> {"none", "client", "self", "takeover"}]
  /\ lost \in [Sess -> BOOLEAN]
  /\ okAfterLost \in BOOLEAN
  /\ foreignEnd \in BOOLEAN
  /\ badLoss \in BOOLEAN
  /\ ownerEnded \in BOOLEAN

Init ==
  /\ st = [s \in Sess |-> "none"]
  /\ slot = [s \in Sess |-> NoS]
  /\ pc = [s \in Sess |-> "idle"]
  /\ owner = NoS
  /\ pend = [s \in Sess |-> NoS]
  /\ pendWho = [s \in Sess |-> NoS]
  /\ nreq = [s \in Sess |-> 0]
  /\ endedBy = [s \in Sess |-> "none"]
  /\ lost = [s \in Sess |-> FALSE]
  /\ okAfterLost = FALSE
  /\ foreignEnd = FALSE
  /\ badLoss = FALSE
  /\ ownerEnded = FALSE

FreeSlots == Slots \ {slot[s] : s \in Sess}

\* the session's connection ends; its slot is given back (the transaction table entry is freed at the end)
Close(s, by) ==
  \* dead-ok: the body of the operator `Close`: TLC counts its coverage at the uses (`ClientGone`, `Refuse`, `OpReply`, `StartEndPr...
  /\ st' = [st EXCEPT ![s] = "closed"]
  /\ slot' = [slot EXCEPT ![s] = NoS]
  /\ endedBy' = [endedBy EXCEPT ![s] = IF endedBy[s] = "none" THEN by ELSE endedBy[s]]

\* driver_session.cpp: a DIRECT_CONNECT through cub_master is adopted and logs in (db_restart_ex)
Open(s) ==
  /\ st[s] = "none"
  /\ FreeSlots # {}
  /\ \E k \in FreeSlots :
       /\ st' = [st EXCEPT ![s] = "open"]
       /\ slot' = [slot EXCEPT ![s] = k]
  /\ UNCHANGED <<pc, owner, pend, pendWho, nreq, endedBy, lost, okAfterLost, foreignEnd, badLoss, ownerEnded>>

(* the client goes away (kill -9, a closed socket) and the session ends without END_SESSION; develop does
   nothing to the CDC session then: the owner stays recorded until the next START takes it over *)
ClientGone(s) ==
  /\ st[s] = "open"
  /\ Close(s, "client")
  /\ IF Mutant = "release_on_close"
       \* dead-ok: `ClientGone`'s branch of `mutant-release-on-close` only
       THEN /\ owner' = NoS
            /\ badLoss' = (badLoss \/ (owner # NoS /\ owner # s))
       ELSE UNCHANGED <<owner, badLoss>>
  /\ UNCHANGED <<pc, pend, pendWho, nreq, lost, okAfterLost, foreignEnd, ownerEnded>>

\* cubrid_log.c: the client sends one CDC request and waits for its reply
Send(s, k) ==
  /\ s \in Senders
  /\ st[s] = "open"
  /\ pc[s] = "idle"
  /\ nreq[s] < MaxReq
  /\ k \in Kinds
  /\ pc' = [pc EXCEPT ![s] = k]
  /\ nreq' = [nreq EXCEPT ![s] = @ + 1]
  /\ UNCHANGED <<st, slot, owner, pend, pendWho, endedBy, lost, okAfterLost, foreignEnd, badLoss, ownerEnded>>

\* a reply goes out; to a closed connection it is lost. An ok reply to a session that lost CDC is the ghost.
Reply(s, ok) ==
  \* dead-ok: the body of the operator `Reply`: counted at its uses (`StartClaim`, `OpReply`, `EndReq`, `StartEndPrev`)
  /\ okAfterLost' = (okAfterLost \/ (ok /\ st[s] = "open" /\ lost[s]))

\* the refusal of a request of a session that does not own CDC: the session ends, its client reads -10 as develop's
Refuse(s) ==
  /\ Close(s, "self")
  /\ UNCHANGED okAfterLost

EndsOldOwner == Mutant \in {"end_by_id", "end_by_slot"}

(* START_SESSION: the DBA check, then log_extract_owner_claim (takeover = true) under the owner lock *)
StartClaim(s) ==
  /\ pc[s] = "start"
  /\ IF s \in NonDba /\ Mutant # "skip_dba"
       THEN /\ pc' = [pc EXCEPT ![s] = "idle"]
            /\ Reply(s, FALSE)
            /\ UNCHANGED <<owner, pend, pendWho, lost>>
       ELSE /\ owner' = s
            /\ lost' = [y \in Sess |-> IF y = s THEN FALSE ELSE IF y = owner /\ st[y] = "open" THEN TRUE ELSE lost[y]]
            /\ IF EndsOldOwner /\ owner \notin {NoS, s}
                 \* dead-ok: `StartClaim`'s branch of the mutants `end_by_id` and `end_by_slot` only
                 THEN /\ pend' = [pend EXCEPT ![s] = IF Mutant = "end_by_slot" THEN slot[owner] ELSE owner]
                      /\ pendWho' = [pendWho EXCEPT ![s] = owner]
                      /\ pc' = [pc EXCEPT ![s] = "startEnd"]
                      /\ UNCHANGED okAfterLost
                 ELSE /\ pc' = [pc EXCEPT ![s] = "idle"]
                      /\ UNCHANGED <<pend, pendWho, okAfterLost>>    \* the claimer owns CDC when its reply goes out
  /\ UNCHANGED <<st, slot, nreq, endedBy, foreignEnd, badLoss, ownerEnded>>

(* mutants end_*: the new owner's thread ends the old owner's connection, outside the owner lock. end_by_id
   finds it by its identity (its client id, unique while the server runs), checked to be the same open session;
   end_by_slot looks it up by the transaction slot it held, which may have been given to another session. *)
StartEndPrev(s) ==
  /\ pc[s] = "startEnd"
  /\ LET h == pend[s] IN
       IF Mutant = "end_by_slot"
         THEN IF \E y \in Sess : st[y] = "open" /\ slot[y] = h
                THEN LET z == CHOOSE y \in Sess : st[y] = "open" /\ slot[y] = h IN
                       /\ Close(z, "takeover")
                       \* dead-ok: `StartEndPrev`, which only the mutants `end_by_id` and `end_by_slot` enable (`uncovered-ok` in the pass cfgs)
                       /\ foreignEnd' = (foreignEnd \/ z # pendWho[s])
                       /\ ownerEnded' = (ownerEnded \/ z = owner)
                ELSE UNCHANGED <<st, slot, endedBy, foreignEnd, ownerEnded>>
         ELSE IF h \in Sess /\ st[h] = "open"
                THEN /\ Close(h, "takeover")
                     \* dead-ok: `StartEndPrev`, which only the mutants `end_by_id` and `end_by_slot` enable (`uncovered-ok` in the pass cfgs)
                     /\ foreignEnd' = (foreignEnd \/ h # pendWho[s])
                     /\ ownerEnded' = (ownerEnded \/ h = owner)
                ELSE UNCHANGED <<st, slot, endedBy, foreignEnd, ownerEnded>>
  /\ pend' = [pend EXCEPT ![s] = NoS]
  /\ pendWho' = [pendWho EXCEPT ![s] = NoS]
  /\ pc' = [pc EXCEPT ![s] = "idle"]
  /\ Reply(s, TRUE)
  \* dead-ok: `StartEndPrev`, which only the mutants `end_by_id` and `end_by_slot` enable (`uncovered-ok` in the pass cfgs)
  /\ UNCHANGED <<owner, nreq, lost, badLoss>>

(* FIND_LSA, GET_LOGINFO_METADATA, GET_LOGINFO: log_extract_owner_is_owner, then the work (the metadata waits
   for the producer up to the extraction timeout) *)
OpAdmit(s) ==
  /\ pc[s] = "op"
  /\ IF owner = s
       THEN /\ pc' = [pc EXCEPT ![s] = "opReply"]
            /\ UNCHANGED <<st, slot, endedBy, okAfterLost>>
       ELSE /\ pc' = [pc EXCEPT ![s] = "idle"]
            /\ Refuse(s)
  /\ UNCHANGED <<owner, pend, pendWho, nreq, lost, foreignEnd, badLoss, ownerEnded>>

\* the reply: the owner is checked again under the owner lock (cas_csql.cpp); develop does not check
OpReply(s) ==
  /\ pc[s] = "opReply"
  /\ pc' = [pc EXCEPT ![s] = "idle"]
  /\ IF Mutant # "no_recheck" /\ owner # s
       THEN /\ Close(s, "self")
            /\ UNCHANGED okAfterLost
       ELSE /\ Reply(s, TRUE)
            /\ UNCHANGED <<st, slot, endedBy>>
  /\ UNCHANGED <<owner, pend, pendWho, nreq, lost, foreignEnd, badLoss, ownerEnded>>

\* END_SESSION: cdc_cleanup and log_extract_owner_release, by the owner only
EndReq(s) ==
  /\ pc[s] = "end"
  /\ pc' = [pc EXCEPT ![s] = "idle"]
  /\ IF owner = s
       THEN /\ owner' = NoS
            /\ Reply(s, TRUE)
            /\ UNCHANGED <<st, slot, endedBy>>
       ELSE /\ Refuse(s)
            /\ UNCHANGED owner
  /\ UNCHANGED <<pend, pendWho, nreq, lost, foreignEnd, badLoss, ownerEnded>>

Done == \A s \in Sess : pc[s] = "idle" /\ (st[s] # "open" \/ s \notin Senders \/ nreq[s] = MaxReq)

Next ==
  \/ \E s \in Sess : Open(s) \/ ClientGone(s) \/ StartClaim(s) \/ StartEndPrev(s) \/ OpAdmit(s) \/ OpReply(s)
                     \/ EndReq(s)
  \/ \E s \in Sess, k \in Kinds : Send(s, k)
  \/ (Done /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars

---------------------------------------------------------------------------
\* Claims

\* C1: a session whose user is outside the DBA group never owns CDC
NonDbaNeverOwns == owner \notin NonDba

\* C2: CDC leaves its owner only by the owner's END_SESSION or another session's START_SESSION
OwnerStable == ~badLoss

\* C3: a takeover never ends a session other than the old owner it took CDC from; a session that never sends a
\* CDC request is ended by its own client only
NoForeignEnd ==
  /\ ~foreignEnd
  /\ \A x \in Other : endedBy[x] \in {"none", "client"}

\* C4: once another session's START took CDC, no ok reply reaches the old owner's connection
NoOkAfterTakeover == ~okAfterLost

---------------------------------------------------------------------------
\* Witnesses (expected violated)
NotTakenOver == \A s \in Sess : ~lost[s]
NotSelfEnded == \A s \in CdcS : ~(lost[s] /\ endedBy[s] = "self")
NotEndedByTakeover == \A s \in Sess : endedBy[s] # "takeover"
NotSlotReused == ~(\E x \in Other : st[x] = "open" /\ \E s \in CdcS : endedBy[s] # "none")
NotOwnerEndedByTakeover == ~ownerEnded
NotNonDbaRefused == \A n \in NonDba : nreq[n] = 0

---------------------------------------------------------------------------
\* Inductive invariant
IndInv ==
  /\ TypeOK
  /\ NonDbaNeverOwns
  /\ OwnerStable
  /\ NoForeignEnd
  /\ \A s \in Sess : (st[s] = "open") <=> (slot[s] # NoS)
  /\ \A s, t \in Sess : (s # t /\ slot[s] # NoS) => slot[s] # slot[t]
  /\ \A s \in Sess : pc[s] # "idle" => s \in Senders
  /\ \A s \in Sess : pc[s] = "startEnd" => (EndsOldOwner /\ pend[s] # NoS)
  /\ \A s \in Sess : pc[s] # "startEnd" => (pend[s] = NoS /\ pendWho[s] = NoS)
  /\ \A s \in Sess : pc[s] = "startEnd" => pendWho[s] \in Sess \ {s}
  /\ ~EndsOldOwner => (~ownerEnded /\ \A y \in Sess : endedBy[y] # "takeover")
  /\ \A s \in Sess : lost[s] => s \in Senders
  /\ \A s \in Sess : st[s] = "none" => (pc[s] = "idle" /\ nreq[s] = 0 /\ ~lost[s] /\ endedBy[s] = "none")
  /\ \A s \in Sess : endedBy[s] # "none" => st[s] = "closed"
  /\ owner \in Senders \cup {NoS}

\* the constants of the Apalache inductive check
CInit ==
  /\ CdcS = {"a", "b"}
  /\ NonDba = {"n"}
  /\ Other = {"x"}
  /\ Slots = {"k1", "k2", "k3"}
  /\ MaxReq = 2
  /\ Mutant = "none"
=============================================================================
