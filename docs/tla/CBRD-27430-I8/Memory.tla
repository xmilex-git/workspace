---------------------------- MODULE Memory ----------------------------
(* CBRD-27430 I8 (#676): a fold session's memory limits and the server memory limit.

   A session is a driver client of a DIRECT_HANDOFF broker served by a session thread of cub_server.  Its
   session memory (GLOSSARY) is split in two: pin, what the driver's prepared handles hold (their parse trees and
   the class objects those reference in the workspace heap), and loose, the rest (instance objects, statement-cache
   entries no handle holds, free pages of the heap).  The soft limit is APPL_SERVER_MAX_SIZE, the hard limit
   APPL_SERVER_MAX_SIZE_HARD_LIMIT, both of the session's broker (ADR 0084 I8).  The server memory limit is sampled
   from the process's RSS, which also holds memory no session counts, so the sampled flag is an environment
   variable here.

   Open decisions of round 2, as constants:
     HardCheck  "self"   the session thread checks its own memory at each server call (enter_server) and at the
                         end of its driver request, and fails its own statement;
                "daemon" a server daemon reads each session's memory once a second and interrupts the tran index
                         it read (develop's broker kills the CAS process the same way).
     SoftAction "yield"  the reclaim ends the driver connection as a yield does (#672): the session becomes a kept
                         session whose client half (handles, workspace, statement cache) is reset before it can
                         be resumed; the driver reconnects and prepares again, as after develop's CAS restart;
                "inplace" the connection stays: the session drops what no handle holds (loose) and keeps pin.  *)
EXTENDS Naturals, FiniteSets

CONSTANTS
  \* @type: Set(Str);
  S,
  \* @type: Set(Str);
  Dba,
  \* @type: Set(Int);
  T,
  \* @type: Int;
  Soft,
  \* @type: Int;
  Hard,
  \* @type: Int;
  MaxMem,
  \* @type: Str;
  HardCheck,
  \* @type: Str;
  SoftAction,
  \* @type: Str;
  Mutant

ASSUME Dba \subseteq S /\ Hard > 0 /\ Soft < Hard /\ Hard < MaxMem /\ MaxMem <= 5   \* 5: TypeOK's constant range

VARIABLES
  \* @type: Str -> Str;
  st,
  \* @type: Str -> Bool;
  tran,
  \* @type: Str -> Str;
  stmt,
  \* @type: Str -> Int;
  pin,
  \* @type: Str -> Int;
  loose,
  \* @type: Str -> Bool;
  hardAfter,
  \* @type: Str -> Bool;
  done,
  \* @type: Str -> Bool;
  reset,
  \* @type: Str -> Int;
  tidx,
  \* @type: Bool;
  over,
  \* @type: Set(<<Str, Int>>);
  dq,
  \* @type: Set(Str);
  ghost

vars == <<st, tran, stmt, pin, loose, hardAfter, done, reset, tidx, over, dq, ghost>>

States == {"new", "att", "kept", "gone"}
NoT == 0
Ghosts == {"badStart", "badConnect", "okOverHard", "wrongKill", "unsafeReclaim", "twoOwners", "dbaRefused"}

Mem(s) == pin[s] + loose[s]
Holder(t) == {h \in S : st[h] = "att" /\ tidx[h] = t}
FreeT == {t \in T : Holder(t) = {}}
Refused(s) == over /\ s \notin Dba
(* the refusal the code applies; Refused is the one Q6 decided *)
RefusedBy(s) == over /\ (s \notin Dba \/ Mutant = "refuse_dba")
(* a safe point of develop's restart_is_needed: no transaction (so no non-holdable result), no statement running *)
Safe(s) == st[s] = "att" /\ stmt[s] = "none" /\ ~tran[s]
NeedReclaim(s) == Safe(s) /\ ~done[s] /\ ((Soft > 0 /\ Mem(s) > Soft) \/ hardAfter[s])

TypeOK ==
  /\ st \in [S -> States]
  /\ tran \in [S -> BOOLEAN]
  /\ stmt \in [S -> {"none", "run", "fail"}]
  /\ pin \in [S -> 0..5] /\ \A s \in S : pin[s] <= MaxMem
  /\ loose \in [S -> 0..5] /\ \A s \in S : loose[s] <= MaxMem
  /\ hardAfter \in [S -> BOOLEAN]
  /\ done \in [S -> BOOLEAN]
  /\ reset \in [S -> BOOLEAN]
  /\ tidx \in [S -> T \cup {NoT}]
  /\ over \in BOOLEAN
  /\ dq \in SUBSET (S \X T)
  /\ ghost \in SUBSET Ghosts

Init ==
  /\ st = [s \in S |-> "new"]
  /\ tran = [s \in S |-> FALSE]
  /\ stmt = [s \in S |-> "none"]
  /\ pin = [s \in S |-> 0]
  /\ loose = [s \in S |-> 0]
  /\ hardAfter = [s \in S |-> FALSE]
  /\ done = [s \in S |-> FALSE]
  /\ reset = [s \in S |-> FALSE]
  /\ tidx = [s \in S |-> NoT]
  /\ over = FALSE
  /\ dq = {}
  /\ ghost = {}

Flag(g, c) == IF c THEN ghost \cup {g} ELSE ghost

(* adoption (broker handoff) of a new connection or of a kept session's resume; the refusal of Q6 *)
Connect(s) ==
  /\ st[s] \in {"new", "kept"}
  /\ FreeT # {}
  /\ (~RefusedBy(s) \/ Mutant = "no_refuse_connect")
  /\ (~reset[s] \/ Mutant = "publish_before_reset")
  /\ \E t \in FreeT :
       /\ st' = [st EXCEPT ![s] = "att"]
       /\ tidx' = [tidx EXCEPT ![s] = t]
       /\ ghost' = Flag("twoOwners", reset[s]) \cup (IF Refused(s) THEN {"badConnect"} ELSE {})
  /\ tran' = [tran EXCEPT ![s] = FALSE]
  /\ done' = [done EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<stmt, pin, loose, hardAfter, reset, over, dq>>

(* cas dispatch of PREPARE / EXECUTE / EXECUTE_BATCH: the refusal of Q6; the boundary runs a due reclaim first *)
StartStmt(s) ==
  /\ st[s] = "att"
  /\ stmt[s] = "none"
  /\ ~NeedReclaim(s)
  /\ (~RefusedBy(s) \/ Mutant = "no_refuse_stmt")
  /\ stmt' = [stmt EXCEPT ![s] = "run"]
  /\ tran' = [tran EXCEPT ![s] = TRUE]
  /\ done' = [done EXCEPT ![s] = FALSE]
  /\ ghost' = Flag("badStart", Refused(s))
  /\ UNCHANGED <<st, pin, loose, hardAfter, reset, tidx, over, dq>>

(* the statement's client half grows: a handle's parse tree and classes (pin) or anything else (loose) *)
Grow(s) ==
  /\ st[s] = "att"
  /\ stmt[s] = "run"
  /\ Mem(s) < MaxMem
  /\ \/ /\ pin' = [pin EXCEPT ![s] = @ + 1]
        /\ UNCHANGED loose
     \/ /\ loose' = [loose EXCEPT ![s] = @ + 1]
        /\ UNCHANGED pin
  /\ UNCHANGED <<st, tran, stmt, hardAfter, done, reset, tidx, over, dq, ghost>>

(* enter_server of the self check: the session fails its own statement *)
Check(s) ==
  /\ HardCheck = "self"
  /\ Mutant # "no_check"
  /\ st[s] = "att"
  /\ stmt[s] = "run"
  /\ Mem(s) > Hard
  /\ stmt' = [stmt EXCEPT ![s] = "fail"]
  /\ UNCHANGED <<st, tran, pin, loose, hardAfter, done, reset, tidx, over, dq, ghost>>

(* a connection or a statement refused at the server memory limit: the error reply changes nothing else *)
Refuse(s) ==
  /\ RefusedBy(s)
  /\ \/ st[s] \in {"new", "kept"} /\ ~reset[s] /\ FreeT # {}
     \/ st[s] = "att" /\ stmt[s] = "none" /\ ~NeedReclaim(s)
  /\ s \in Dba
  /\ "dbaRefused" \notin ghost
  \* dead-ok: `Refuse`'s effect; violation ghost: a DBA refusal is enabled only under `Mutant = "refuse_dba"` (`Memory.mutant-refus...
  /\ ghost' = ghost \cup {"dbaRefused"}
  /\ UNCHANGED <<st, tran, stmt, pin, loose, hardAfter, done, reset, tidx, over, dq>>

(* the end of the driver request with success; the self check looks once more before the reply *)
EndOk(s) ==
  /\ st[s] = "att"
  /\ stmt[s] = "run"
  /\ (HardCheck = "daemon" \/ Mutant = "no_end_check" \/ Mem(s) <= Hard)
  /\ stmt' = [stmt EXCEPT ![s] = "none"]
  /\ ghost' = Flag("okOverHard", Mem(s) > Hard)
  /\ UNCHANGED <<st, tran, pin, loose, hardAfter, done, reset, tidx, over, dq>>

(* the failed statement's error reply: the transaction is rolled back (Q4 hard), a reclaim is due *)
Fail(s) ==
  /\ st[s] = "att"
  /\ stmt[s] = "fail"
  /\ stmt' = [stmt EXCEPT ![s] = "none"]
  /\ tran' = [tran EXCEPT ![s] = FALSE]
  /\ hardAfter' = [hardAfter EXCEPT ![s] = TRUE]
  /\ UNCHANGED <<st, pin, loose, done, reset, tidx, over, dq, ghost>>

(* END_TRAN commit or rollback: never refused for memory (Q6) *)
EndTran(s) ==
  /\ st[s] = "att"
  /\ stmt[s] = "none"
  /\ tran[s]
  /\ (~Refused(s) \/ Mutant # "refuse_commit")
  \* dead-ok: `EndTran`'s `tran'` inside `ENABLED EndTran(s)`; not dead: `EndTranOpen` evaluates the action under ENABLED, where TL...
  /\ tran' = [tran EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<st, stmt, pin, loose, hardAfter, done, reset, tidx, over, dq, ghost>>

(* the reclaim at the boundary where develop restarted the CAS *)
Reclaim(s) ==
  /\ IF Mutant = "reclaim_in_tran"
       THEN st[s] = "att" /\ stmt[s] = "none" /\ ~done[s] /\ Soft > 0 /\ Mem(s) > Soft
       ELSE NeedReclaim(s)
  /\ ghost' = Flag("unsafeReclaim", tran[s])
  /\ hardAfter' = [hardAfter EXCEPT ![s] = FALSE]
  /\ tran' = [tran EXCEPT ![s] = FALSE]
  /\ IF SoftAction = "yield"
       THEN /\ st' = [st EXCEPT ![s] = "kept"]
            /\ reset' = [reset EXCEPT ![s] = TRUE]
            /\ tidx' = [tidx EXCEPT ![s] = NoT]
            /\ UNCHANGED <<loose, done>>
       \* dead-ok: `Reclaim`'s in-place branch; option-only branch: `SoftAction = "inplace"`, rejected in round 2 Q2 (`Memory.mutant-inp...
       ELSE /\ loose' = [loose EXCEPT ![s] = 0]
            /\ done' = [done EXCEPT ![s] = TRUE]
            /\ UNCHANGED <<st, reset, tidx>>
  /\ UNCHANGED <<stmt, pin, over, dq>>

(* a yield for a seat or a broker reset (#672): the kept session keeps its client half warm, as develop's CHANGE
   CLIENT left the CAS's workspace; only a session over its soft limit is reset (implementation round Q1) *)
Yield(s) ==
  /\ Safe(s)
  /\ st' = [st EXCEPT ![s] = "kept"]
  /\ reset' = [reset EXCEPT ![s] = (Soft > 0 /\ Mem(s) > Soft /\ Mutant # "yield_keeps_over")]
  /\ tidx' = [tidx EXCEPT ![s] = NoT]
  /\ hardAfter' = [hardAfter EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<tran, stmt, pin, loose, done, over, dq, ghost>>

(* the old session thread finishes the reset of a kept session's client half, then the session can be resumed *)
ResetDone(s) ==
  /\ reset[s]
  /\ reset' = [reset EXCEPT ![s] = FALSE]
  /\ pin' = [pin EXCEPT ![s] = IF Mutant = "keep_on_yield" THEN @ ELSE 0]
  /\ loose' = [loose EXCEPT ![s] = IF Mutant = "keep_on_yield" THEN @ ELSE 0]
  /\ UNCHANGED <<st, tran, stmt, hardAfter, done, tidx, over, dq, ghost>>

(* the driver closes; the session ends and its transaction is rolled back *)
Disconnect(s) ==
  /\ st[s] = "att"
  /\ stmt[s] = "none"
  /\ st' = [st EXCEPT ![s] = "gone"]
  /\ tidx' = [tidx EXCEPT ![s] = NoT]
  /\ tran' = [tran EXCEPT ![s] = FALSE]
  /\ pin' = [pin EXCEPT ![s] = 0]
  /\ loose' = [loose EXCEPT ![s] = 0]
  /\ hardAfter' = [hardAfter EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<stmt, done, reset, over, dq, ghost>>

(* the sampler of the server memory limit: RSS moves with memory no session counts *)
Sample ==
  /\ over' = ~over
  /\ UNCHANGED <<st, tran, stmt, pin, loose, hardAfter, done, reset, tidx, dq, ghost>>

(* the daemon option: read a session's memory and tran index, interrupt that tran index later *)
DRead(s) ==
  /\ HardCheck = "daemon"
  /\ st[s] = "att"
  /\ stmt[s] = "run"
  /\ Mem(s) > Hard
  /\ <<s, tidx[s]>> \notin dq
  \* dead-ok: `DRead`'s effect; option-only branch: `HardCheck = "daemon"`, rejected in round 2 Q1 (`Memory.mutant-daemon-*.cfg` fi...
  /\ dq' = dq \cup {<<s, tidx[s]>>}
  /\ UNCHANGED <<st, tran, stmt, pin, loose, hardAfter, done, reset, tidx, over, ghost>>

DKill(e) ==
  /\ e \in dq
  \* dead-ok: `DKill`'s effect; the same option (`Memory.mutant-daemon-kill.cfg` fires it)
  /\ dq' = dq \ {e}
  /\ LET hs == {h \in Holder(e[2]) : stmt[h] = "run"} IN
       \* dead-ok: `DKill`'s effect; the same option (`Memory.mutant-daemon-kill.cfg` fires it)
       /\ stmt' = [h \in S |-> IF h \in hs THEN "fail" ELSE stmt[h]]
       /\ ghost' = Flag("wrongKill", \E h \in hs : h # e[1])
  /\ UNCHANGED <<st, tran, pin, loose, hardAfter, done, reset, tidx, over>>

Finished ==
  /\ \A s \in S : st[s] = "gone"
  /\ dq = {}
  /\ UNCHANGED vars

Next ==
  \/ \E s \in S : Connect(s) \/ StartStmt(s) \/ Refuse(s) \/ Grow(s) \/ Check(s) \/ EndOk(s) \/ Fail(s) \/ EndTran(s)
                  \/ Reclaim(s) \/ Yield(s) \/ ResetDone(s) \/ Disconnect(s) \/ DRead(s)
  \/ \E e \in dq : DKill(e)
  \/ Sample
  \/ Finished

Fairness ==
  /\ \A s \in S : WF_vars(Reclaim(s)) /\ WF_vars(ResetDone(s)) /\ WF_vars(Check(s)) /\ WF_vars(Fail(s))
                  /\ WF_vars(DRead(s))
  /\ \A e \in S \X T : WF_vars(DKill(e))

Spec == Init /\ [][Next]_vars
LiveSpec == Spec /\ Fairness

----------------------------------------------------------------------------
(* claims (MAP.md) *)

\* C1: no session outside the DBA group connects or starts a statement while the server is at its memory limit
NoRefusedWork == "badStart" \notin ghost /\ "badConnect" \notin ghost

\* C2: commit and rollback are never refused for memory
EndTranOpen == \A s \in S : (st[s] = "att" /\ stmt[s] = "none" /\ tran[s]) => ENABLED EndTran(s)

\* C3: a DBA session is never refused for memory
DbaServed == "dbaRefused" \notin ghost

\* C4: a statement never ends with success while its session is over the hard limit
NoOkOverHard == "okOverHard" \notin ghost

\* C5: a hard-limit stop ends only a statement of the session that went over
KillOwnOnly == "wrongKill" \notin ghost

\* C6: the reclaim runs only outside a transaction
ReclaimSafe == "unsafeReclaim" \notin ghost

\* C7: a kept session's client half is touched by one thread: the reset ends before the session can be resumed
OneOwner == "twoOwners" \notin ghost

\* C10: a kept session holds no more client-half memory than its soft limit (none once its reset ended after a reclaim)
KeptBounded == \A s \in S : (st[s] = "kept" /\ ~reset[s] /\ Soft > 0) => Mem(s) <= Soft

\* C8: a session at a safe point over its soft limit comes back under it (or ends)
SoftBack == \A s \in S : (Safe(s) /\ Soft > 0 /\ Mem(s) > Soft) ~> (Mem(s) <= Soft \/ st[s] = "gone")

\* C9: a running statement over the hard limit stops
HardStops == \A s \in S : (st[s] = "att" /\ stmt[s] = "run" /\ Mem(s) > Hard) ~> (stmt[s] # "run")

(* witnesses *)
NotDbaOver == ~\E s \in Dba : over /\ st[s] = "att" /\ stmt[s] = "run"
NotHardFail == ~\E s \in S : hardAfter[s]
NotSoftReclaim == ~\E s \in S : st[s] = "kept" /\ reset[s]
NotKeptWarm == ~\E s \in S : st[s] = "kept" /\ ~reset[s] /\ Mem(s) > 0

----------------------------------------------------------------------------
(* inductive invariant *)
IndInv ==
  /\ TypeOK
  /\ NoRefusedWork
  /\ DbaServed
  /\ NoOkOverHard
  /\ KillOwnOnly
  /\ ReclaimSafe
  /\ OneOwner
  /\ KeptBounded
  /\ \A s \in S : Mem(s) <= MaxMem
  /\ \A s \in S : (st[s] = "att") <=> (tidx[s] # NoT)
  /\ \A s, x \in S : (s # x /\ st[s] = "att" /\ st[x] = "att") => tidx[s] # tidx[x]
  /\ \A s \in S : st[s] # "att" => (stmt[s] = "none" /\ ~tran[s] /\ ~hardAfter[s])
  /\ \A s \in S : stmt[s] # "none" => tran[s]
  /\ \A s \in S : reset[s] => st[s] = "kept"
  /\ \A s \in S : st[s] \in {"new", "gone"} => Mem(s) = 0
  /\ HardCheck = "self" => dq = {}
  /\ \A s \in S : hardAfter[s] => (stmt[s] = "none" /\ ~tran[s])
  /\ \A s \in S : done[s] => (SoftAction = "inplace" /\ ~hardAfter[s])

(* Apalache: the constants of the inductive check, every integer value in range *)
CInit ==
  /\ S = {"s1", "s2"} /\ Dba = {"s2"} /\ T = {1, 2}
  /\ HardCheck = "self" /\ SoftAction = "yield" /\ Mutant = "none"
  /\ Soft \in 0..3 /\ Hard \in 1..4 /\ MaxMem \in 2..5 /\ Soft < Hard /\ Hard < MaxMem

=============================================================================
