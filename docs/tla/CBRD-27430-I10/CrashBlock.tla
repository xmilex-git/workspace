----------------------------- MODULE CrashBlock -----------------------------
(* CBRD-27430 I10: a statement that kills the server again and again is refused.

   Session threads 1..NT process driver statements 1..NS.  A thread processing a statement is in the client half
   ("cli": parsing, compiling, the client side of execution; on develop this ran in a CAS) or in the server half
   ("srv": inside enter_server).  A statement in BadC has a defect of the client half and faults there; one in
   BadS faults in the server half; with RandomFaults any thread may fault anywhere (memory another thread broke).

   A fault runs the crash handler on the faulting thread.  The handler writes a record line for the thread's own
   statement when the thread was in the client half; then it sets the signal back to its default action and
   returns, and the fault kills the server.  A fault that arrives after another handler set the default action
   kills the server at once.  The record is a file of the database that outlives the server; a booting server
   counts the lines of its own build once and refuses, at the entry of compilation, every statement with Th lines.
   While the server is down the operator may delete a statement's lines or start another build.

   Locked (user 2026-12-15, round 1): only client-half faults count (Q1); the key is the statement's bytes (Q2,
   a statement is a number here); only the faulting thread's statement is recorded (Q3); Th = 2, a constant (Q4);
   one file per database read once at boot (Q5); unblock = delete lines + restart, another build's lines do not
   count (Q6); a refused statement gets an error at the entry and is not compiled (Q7).

   Mutant:
     "none"
     "count_server"   a server-half fault is recorded too                        (Q1 option B)
     "attrib_all"     every statement in processing is recorded, not the faulting thread's  (Q3 option)
     "user_signal"    a signal sent by a user (kill) records the thread it lands on
     "all_builds"     the boot counts the lines of every build                    (Q6)
     "no_check"       the compile entry does not look at the table
     "reset_first"    the handler sets the default action before it writes the line *)
EXTENDS Naturals, FiniteSets

CONSTANTS NT, NS, NB, Th, MaxDeaths, BadC, BadS, RandomFaults, Mutant

\* apalache-type: NT Int
\* apalache-type: NS Int
\* apalache-type: NB Int
\* apalache-type: Th Int
\* apalache-type: MaxDeaths Int
\* apalache-type: BadC Set(Int)
\* apalache-type: BadS Set(Int)
\* apalache-type: RandomFaults Bool
\* apalache-type: Mutant Str
\* apalache-type: up Bool
\* apalache-type: pc Int -> Str
\* apalache-type: st Int -> Int
\* apalache-type: attr Int -> Bool
\* apalache-type: disp Str
\* apalache-type: rec Int -> (Int -> Int)
\* apalache-type: fc Int -> (Int -> Int)
\* apalache-type: build Int
\* apalache-type: blocked Set(Int)
\* apalache-type: need Bool
\* apalache-type: wrote Bool
\* apalache-type: lost Bool
\* apalache-type: deaths Int
\* apalache-type: refused Set(Int)
\* apalache-type: lines Int
\* apalache-type: dflBy Str
\* apalache-type: lostOwn Bool

VARIABLES up, pc, st, attr, disp, rec, fc, build, blocked, need, wrote, lost, deaths, refused, lines, dflBy, lostOwn

vars == <<up, pc, st, attr, disp, rec, fc, build, blocked, need, wrote, lost, deaths, refused, lines, dflBy, lostOwn>>

T == 1..NT
S == 1..NS
B == 1..NB

(* pc: "idle" no statement | "cli" client half | "srv" server half | "hnd" in the handler, line not yet written |
   "wr" line written (or none to write) | "ret" the default action is set, the handler returns |
   "early" the mutant reset_first: the default action set before the line *)

\* the handler's attribution, decided from the thread's own state at the fault (Q1, Q3)
Attributable(t) == pc[t] = "cli" \/ (Mutant = "count_server" /\ pc[t] = "srv")

\* the lines a boot counts for statement s
Count(s) == IF Mutant = "all_builds" THEN rec[s][1] + rec[s][2] ELSE rec[s][build]

Init ==
  /\ up = TRUE
  /\ pc = [t \in T |-> "idle"]
  /\ st = [t \in T |-> 0]
  /\ attr = [t \in T |-> FALSE]
  /\ disp = "hnd"
  /\ rec = [s \in S |-> [b \in B |-> 0]]
  /\ fc = [s \in S |-> [b \in B |-> 0]]
  /\ build = 1
  /\ blocked = {}
  /\ need = FALSE
  /\ wrote = FALSE
  /\ lost = FALSE
  /\ deaths = 0
  /\ refused = {}
  /\ lines = 0
  /\ dflBy = "none"
  /\ lostOwn = FALSE

\* cas_function.c fn_prepare_internal / fn_execute_batch: the entry looks the statement up in the boot table
Start(t, s) ==
  /\ up /\ pc[t] = "idle"
  /\ IF s \in blocked /\ Mutant # "no_check"
       THEN /\ refused' = refused \cup {s}
            /\ UNCHANGED <<pc, st>>
       ELSE /\ pc' = [pc EXCEPT ![t] = "cli"]
            /\ st' = [st EXCEPT ![t] = s]
            /\ UNCHANGED refused
  /\ UNCHANGED <<up, attr, disp, rec, fc, build, blocked, need, wrote, lost, deaths, lines, dflBy, lostOwn>>

\* network_interface_cl.c enter_server / exit_server (fold_request_depth 0 <-> 1)
Enter(t) ==
  /\ up /\ pc[t] = "cli"
  /\ pc' = [pc EXCEPT ![t] = "srv"]
  /\ UNCHANGED <<up, st, attr, disp, rec, fc, build, blocked, need, wrote, lost, deaths, refused, lines, dflBy, lostOwn>>

Exit(t) ==
  /\ up /\ pc[t] = "srv"
  /\ pc' = [pc EXCEPT ![t] = "cli"]
  /\ UNCHANGED <<up, st, attr, disp, rec, fc, build, blocked, need, wrote, lost, deaths, refused, lines, dflBy, lostOwn>>

\* the statement's request ends (CRASH_SQL_END)
Finish(t) ==
  /\ up /\ pc[t] = "cli"
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ st' = [st EXCEPT ![t] = 0]
  /\ UNCHANGED <<up, attr, disp, rec, fc, build, blocked, need, wrote, lost, deaths, refused, lines, dflBy, lostOwn>>

Die ==
  /\ up' = FALSE
  /\ pc' = [t \in T |-> "idle"]
  /\ st' = [t \in T |-> 0]
  /\ attr' = [t \in T |-> FALSE]
  /\ deaths' = deaths + 1
  /\ lost' = (lost \/ (need /\ ~wrote))
  /\ lostOwn' = (lostOwn \/ (dflBy = "attr" /\ ~wrote))

CanFault(t) ==
  \/ pc[t] = "cli" /\ st[t] \in BadC
  \/ pc[t] = "srv" /\ st[t] \in BadS
  \/ RandomFaults /\ pc[t] \in {"cli", "srv"}

\* a fault on thread t (SIGSEGV, SIGBUS, SIGFPE, SIGILL with si_code > 0, or the thread's own abort ())
Fault(t) ==
  /\ up /\ deaths < MaxDeaths /\ CanFault(t)
  /\ IF disp = "dfl"
       THEN /\ Die
            /\ UNCHANGED <<disp, rec, fc, build, blocked, need, wrote, refused, lines, dflBy>>
       ELSE /\ pc' = [pc EXCEPT ![t] = "hnd"]
            /\ attr' = [attr EXCEPT ![t] = Attributable(t)]
            /\ need' = (need \/ Attributable(t))
            /\ fc' = IF pc[t] = "cli" THEN [fc EXCEPT ![st[t]][build] = @ + 1] ELSE fc
            /\ UNCHANGED <<up, st, disp, rec, build, blocked, wrote, lost, deaths, refused, lines, dflBy, lostOwn>>

\* @type: (Int -> (Int -> Int), Int) => (Int -> (Int -> Int));
AddLine(r, s) == [r EXCEPT ![s][build] = @ + 1]

\* the first handler to set the default action, by whether it records its fault
SetDefault(t) ==
  /\ disp' = "dfl"
  /\ dflBy' = IF disp = "dfl" THEN dflBy ELSE IF attr[t] THEN "attr" ELSE "nonattr"

\* server.c crash_handler: the line first (one write () of the whole line, then fsync); from "early" (the mutant
\* reset_first, the default action already set) the handler goes on to return
Write(t) ==
  /\ \/ pc[t] = "hnd" /\ Mutant # "reset_first"
     \/ pc[t] = "early"
  /\ IF Mutant = "attrib_all"
       THEN LET who == {u \in T : pc[u] \in {"cli", "srv", "hnd"} /\ st[u] > 0}
            IN /\ rec' = [s \in S |-> [b \in B |-> IF b = build /\ \E u \in who : st[u] = s
                                                    THEN rec[s][b] + 1 ELSE rec[s][b]]]
               /\ wrote' = (wrote \/ who # {})
               /\ lines' = lines + Cardinality({st[u] : u \in who})
       ELSE IF attr[t]
              THEN /\ rec' = AddLine(rec, st[t])
                   /\ wrote' = TRUE
                   /\ lines' = lines + 1
              ELSE UNCHANGED <<rec, wrote, lines>>
  /\ pc' = [pc EXCEPT ![t] = IF pc[t] = "early" THEN "ret" ELSE "wr"]
  /\ UNCHANGED <<up, st, attr, disp, fc, build, blocked, need, lost, deaths, refused, dflBy, lostOwn>>

\* os_set_signal_handler (signo, SIG_DFL)
Reset(t) ==
  /\ \/ pc[t] = "wr"
     \/ pc[t] = "hnd" /\ Mutant = "reset_first"
  /\ SetDefault(t)
  /\ pc' = [pc EXCEPT ![t] = IF pc[t] = "wr" THEN "ret" ELSE "early"]
  /\ UNCHANGED <<up, st, attr, rec, fc, build, blocked, need, wrote, lost, deaths, refused, lines, lostOwn>>

\* the handler returns; the faulting instruction runs again under the default action
Return(t) ==
  /\ pc[t] = "ret"
  /\ Die
  /\ UNCHANGED <<disp, rec, fc, build, blocked, need, wrote, refused, lines, dflBy>>

\* a signal a user sent (kill -SEGV / -ABRT: si_code <= 0): the handler records nothing (ADR 0088 decision 5)
UserSignal(t) ==
  /\ up /\ Mutant = "user_signal" /\ pc[t] = "cli"
  /\ rec' = AddLine(rec, st[t]) /\ lines' = lines + 1
  /\ UNCHANGED <<up, pc, st, attr, disp, fc, build, blocked, need, wrote, lost, deaths, refused, dflBy, lostOwn>>

\* kill -9, the OOM killer, a fatal-error exit of another path: the server is gone with no handler
Kill ==
  /\ up /\ deaths < MaxDeaths
  /\ up' = FALSE
  /\ pc' = [t \in T |-> "idle"]
  /\ st' = [t \in T |-> 0]
  /\ attr' = [t \in T |-> FALSE]
  /\ deaths' = deaths + 1
  /\ UNCHANGED <<disp, rec, fc, build, blocked, need, wrote, lost, refused, lines, dflBy, lostOwn>>

\* the server starts (cub_master in HA, or the operator): the table is the record's count, fixed before any session
Boot ==
  /\ ~up
  /\ up' = TRUE
  /\ blocked' = {s \in S : Count(s) >= Th}
  /\ disp' = "hnd"
  /\ dflBy' = "none"
  /\ need' = FALSE
  /\ wrote' = FALSE
  /\ UNCHANGED <<pc, st, attr, rec, fc, build, lost, deaths, refused, lines, lostOwn>>

\* the operator deletes a statement's lines while the server is down (Q6)
Delete(s) ==
  /\ ~up /\ rec[s][build] > 0
  /\ rec' = [rec EXCEPT ![s][build] = 0]
  /\ UNCHANGED <<up, pc, st, attr, disp, fc, build, blocked, need, wrote, lost, deaths, refused, lines, dflBy, lostOwn>>

\* the operator starts another build of the engine (Q6)
Upgrade ==
  /\ ~up /\ build < NB
  /\ build' = build + 1
  /\ UNCHANGED <<up, pc, st, attr, disp, rec, fc, blocked, need, wrote, lost, deaths, refused, lines, dflBy, lostOwn>>

Done ==
  /\ deaths = MaxDeaths /\ ~up
  /\ UNCHANGED vars

Next ==
  \/ \E t \in T, s \in S : Start(t, s)
  \/ \E t \in T : Enter(t) \/ Exit(t) \/ Finish(t) \/ Fault(t) \/ Write(t) \/ Reset(t) \/ Return(t) \/ UserSignal(t)
  \/ Kill \/ Boot \/ Upgrade \/ Done
  \/ \E s \in S : Delete(s)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ up \in BOOLEAN
  /\ pc \in [T -> {"idle", "cli", "srv", "hnd", "wr", "ret", "early"}]
  /\ dflBy \in {"none", "attr", "nonattr"}
  /\ st \in [T -> 0..NS]
  /\ attr \in [T -> BOOLEAN]
  /\ disp \in {"hnd", "dfl"}
  /\ build \in B
  /\ blocked \subseteq S
  /\ deaths \in 0..MaxDeaths

\* C1: a line for s is only ever written by a client-half fault of a thread processing s
LineFromOwnFault == \A s \in S, b \in B : rec[s][b] <= fc[s][b]

\* C2: a running server refuses exactly the statements with Th lines of its build
BlockedMeans == up /\ ~wrote => blocked = {s \in S : rec[s][build] >= Th}

\* C3: a refused statement is never processed
NoBlockedRuns == \A t \in T : pc[t] # "idle" => st[t] \notin blocked

\* C4 (user 2026-12-15 Q8 (a)): when the handler of a recorded fault ends the server, its line is written first.
\* A line of a recorded fault may be lost when an unrecorded fault's handler ends the server first (NoLostLine is
\* a witness of that accepted limit, not a claim).
OwnLineFirst == ~lostOwn
NoLostLine == ~lost

-----------------------------------------------------------------------------
\* the inductive invariant (Apalache: CrashBlock.apalache-indinv.cfg)
HandlerPc == {"hnd", "wr", "ret", "early"}

TypeInd ==
  /\ up \in BOOLEAN
  /\ DOMAIN pc = T /\ \A t \in T : pc[t] \in {"idle", "cli", "srv", "hnd", "wr", "ret", "early"}
  /\ DOMAIN st = T /\ \A t \in T : st[t] >= 0 /\ st[t] <= NS
  /\ DOMAIN attr = T
  /\ disp \in {"hnd", "dfl"}
  /\ dflBy \in {"none", "attr", "nonattr"}
  /\ DOMAIN rec = S /\ \A s \in S : DOMAIN rec[s] = B /\ \A b \in B : rec[s][b] >= 0
  /\ DOMAIN fc = S /\ \A s \in S : DOMAIN fc[s] = B /\ \A b \in B : fc[s][b] >= 0
  /\ build \in B
  /\ blocked \subseteq S
  /\ refused \subseteq S
  /\ deaths >= 0 /\ deaths <= MaxDeaths
  /\ lines >= 0

IdleNoStatement == \A t \in T : (pc[t] = "idle") <=> (st[t] = 0)
DownAllIdle == ~up => \A t \in T : pc[t] = "idle"
AttrInHandler == \A t \in T : attr[t] => pc[t] \in HandlerPc
DefaultMeansSetter == (disp = "dfl") <=> (dflBy # "none")
DefaultOnlyAfterHandler == up /\ disp = "dfl" => \E t \in T : pc[t] = "ret"
WrittenBeforeReset == \A t \in T : attr[t] /\ pc[t] \in {"wr", "ret"} => wrote
AttrSetterWrote == dflBy = "attr" => wrote
PendingCounted == \A s \in S, b \in B :
  rec[s][b] + (IF b = build THEN Cardinality({t \in T : attr[t] /\ pc[t] = "hnd" /\ st[t] = s}) ELSE 0) <= fc[s][b]
NeedMeansAttr == ~need => \A t \in T : ~attr[t]
EarlyOnlyMutant == Mutant # "reset_first" => \A t \in T : pc[t] # "early"
RetMeansDefault == \A t \in T : pc[t] \in {"ret", "early"} => disp = "dfl"
HandlerBudget == \A t \in T : pc[t] \in HandlerPc => deaths < MaxDeaths

IndInv ==
  /\ TypeInd
  /\ IdleNoStatement
  /\ DownAllIdle
  /\ AttrInHandler
  /\ DefaultMeansSetter
  /\ DefaultOnlyAfterHandler
  /\ WrittenBeforeReset
  /\ AttrSetterWrote
  /\ PendingCounted
  /\ NeedMeansAttr
  /\ EarlyOnlyMutant
  /\ RetMeansDefault
  /\ HandlerBudget
  /\ LineFromOwnFault
  /\ BlockedMeans
  /\ NoBlockedRuns
  /\ OwnLineFirst

CInit ==
  /\ NT = 2 /\ NS = 3 /\ NB = 2 /\ Th \in Nat /\ Th >= 1 /\ MaxDeaths \in Nat
  /\ BadC = {1} /\ BadS = {2} /\ RandomFaults \in BOOLEAN /\ Mutant = "none"

-----------------------------------------------------------------------------
\* witnesses
NotRefusedAfterDefect == ~(\E s \in BadC : s \in refused)
NotInnocentLine == ~(\E s \in S \ BadC, b \in B : rec[s][b] > 0)
NotUnblocked == ~(\E s \in refused, t \in T : st[t] = s)
NotServerHalfInHandler == ~(\E t \in T : pc[t] = "hnd" /\ ~attr[t])
NotTwoLines == ~(lines >= 2 /\ deaths = 1)
=============================================================================
