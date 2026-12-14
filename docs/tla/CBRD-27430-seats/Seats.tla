-------------------------------- MODULE Seats --------------------------------
(* The seats of a CAS fold server once kept sessions count (#672, I4; ADR 0084 decision 1).
   max_clients (MaxN) bounds every session that holds a seat: a session attached to a connection and a kept
   session whose driver left it (a yield for `cubrid broker reset`, an ON connection that dropped, #689) alike.
   A connection takes its seat at the handoff (css_increment_num_conn_fold under css_Conn_rule_lock); a session
   keeps the seat its connection brought while it is kept; the session-control daemon gives it back when the
   kept session expires.

   A driver that comes back to its kept session must not be refused for want of a seat (D2): its connection
   takes over the seat the kept session holds.  The handoff does not always know whether a connection resumes:
   a cleartext handoff carries the driver session in db_info, an SSL handoff does not (the session thread reads
   db_info after TLS, driver_session.cpp:653-664).  Mode is the open decision:
     "pin"      a cleartext resume pins its kept session at the handoff and takes no new seat; an SSL
                connection takes a seat as any other (it cannot pin)
     "unseated" a connection that finds the normal seats full is still admitted, without a seat, while fewer
                such connections are in flight than there are kept sessions nobody is resuming; its session
                thread settles it once db_info is read: a resume takes over the kept session's seat, anything
                else takes a normal seat if one was given back meanwhile, or is refused (-669)
   The DBA reserve (#671) is left to docs/tla/CBRD-27430-reserve: a session's seat flag moves with it unchanged
   into and out of the kept state.  One driver has one connection at a time; a forgotten kept session (the
   driver's process died) becomes an orphan that only expiry ends. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Drivers, SSL, MaxN, MaxRounds, MaxOrph, Mode, Mutant
ASSUME Assm == /\ SSL \subseteq Drivers /\ MaxN \in 1..4 /\ MaxRounds \in 1..6 /\ MaxOrph \in 0..2
               /\ Mode \in {"pin", "unseated"}
               /\ Mutant \in {"none", "no_transfer", "undo_no_unpin", "fail_releases", "expire_pinned",
                              "claim_keeps_seat", "no_unseated_cap", "unseated_no_recheck", "count_kept_twice"}
\* apalache-type: Drivers Set(Str)
\* apalache-type: SSL Set(Str)
\* apalache-type: MaxN Int
\* apalache-type: MaxRounds Int
\* apalache-type: MaxOrph Int
\* apalache-type: Mode Str
\* apalache-type: Mutant Str
\* apalache-type: used Int
\* apalache-type: ks Str -> Str
\* apalache-type: pin Str -> Bool
\* apalache-type: conn Str -> Str
\* apalache-type: cseat Str -> Str
\* apalache-type: resuming Str -> Bool
\* apalache-type: orphans Int
\* apalache-type: rounds Str -> Int
\* apalache-type: badResumeRefused Bool
\* apalache-type: badRefuse Bool
\* apalache-type: resumedFull Bool
\* apalache-type: refusedKept Bool
\* apalache-type: rekept Bool
\* apalache-type: settledNew Bool

VARIABLES used,    \* css_Conn_rules normal seats in use
  ks,              \* the driver's session: none, attached (a connection runs it), kept (no connection)
  pin,             \* the kept session is pinned by the driver's in-flight resume (Mode "pin")
  conn,            \* the driver's connection: none, adm (handed off, ACK not yet out), run (its thread runs it)
  cseat,           \* what the connection holds: none, seat (a normal seat of its own), pinned, unseated
  resuming,        \* the connection presents the driver session of a kept session
  orphans,         \* kept sessions whose driver is gone
  rounds,          \* connections each driver made
  badResumeRefused,\* ghost: a connection presenting a kept session refused for want of a seat (D2)
  badRefuse,       \* ghost: a connection refused while a normal seat was free
  resumedFull, refusedKept, rekept, settledNew  \* ghosts for the witnesses

vars == <<used, ks, pin, conn, cseat, resuming, orphans, rounds, badResumeRefused, badRefuse, resumedFull,
          refusedKept, rekept, settledNew>>
\* @type: <<Bool, Bool, Bool, Bool, Bool, Bool>>;
ghosts == <<badResumeRefused, badRefuse, resumedFull, refusedKept, rekept, settledNew>>

Kept == {d \in Drivers : ks[d] = "kept"}
\* kept sessions nobody pins or is about to settle into: what an unseated admission may count on
Unseated == {d \in Drivers : conn[d] # "none" /\ cseat[d] = "unseated"}
Free == Cardinality({d \in Kept : ~pin[d]}) + orphans

Init == /\ used = 0
        /\ ks = [d \in Drivers |-> "none"]
        /\ pin = [d \in Drivers |-> FALSE]
        /\ conn = [d \in Drivers |-> "none"]
        /\ cseat = [d \in Drivers |-> "none"]
        /\ resuming = [d \in Drivers |-> FALSE]
        /\ orphans = 0
        /\ rounds = [d \in Drivers |-> 0]
        /\ badResumeRefused = FALSE /\ badRefuse = FALSE /\ resumedFull = FALSE /\ refusedKept = FALSE
        /\ rekept = FALSE /\ settledNew = FALSE

(* adoption.cpp handle_handoff: the admission, one css_Conn_rule_lock section (a pin is one session-mutex section
   before it: session_claim_kept_context's checks without the claim) *)
Connect(d) ==
  /\ conn[d] = "none" /\ rounds[d] < MaxRounds
  /\ rounds' = [rounds EXCEPT ![d] = @ + 1]
  /\ UNCHANGED <<ks, orphans>>
  /\ IF Mode = "pin" /\ ks[d] = "kept" /\ d \notin SSL /\ Mutant # "no_transfer"
     THEN /\ pin' = [pin EXCEPT ![d] = TRUE] /\ cseat' = [cseat EXCEPT ![d] = "pinned"]
          /\ conn' = [conn EXCEPT ![d] = "adm"] /\ used' = used
          /\ resumedFull' = (resumedFull \/ used = MaxN) /\ resuming' = [resuming EXCEPT ![d] = TRUE]
          /\ UNCHANGED <<badResumeRefused, badRefuse, refusedKept, rekept, settledNew>>
     \* count_kept_twice: an admission that adds the kept sessions to a counter that already holds them
     ELSE IF used + (IF Mutant = "count_kept_twice" THEN Cardinality(Kept) + orphans ELSE 0) < MaxN
     THEN /\ used' = used + 1 /\ cseat' = [cseat EXCEPT ![d] = "seat"]
          /\ conn' = [conn EXCEPT ![d] = "adm"] /\ pin' = pin /\ UNCHANGED ghosts
          /\ resuming' = [resuming EXCEPT ![d] = (ks[d] = "kept")]
     ELSE IF Mode = "unseated" /\ Mutant # "no_transfer"
             /\ (Cardinality(Unseated) < Free \/ Mutant = "no_unseated_cap")
     THEN /\ cseat' = [cseat EXCEPT ![d] = "unseated"] /\ conn' = [conn EXCEPT ![d] = "adm"]
          /\ used' = used /\ pin' = pin /\ UNCHANGED ghosts
          /\ resuming' = [resuming EXCEPT ![d] = (ks[d] = "kept")]
     ELSE /\ UNCHANGED <<used, pin, conn, cseat, resuming>>
          /\ badResumeRefused' = (badResumeRefused \/ ks[d] = "kept")
          /\ badRefuse' = (badRefuse \/ used < MaxN)
          /\ refusedKept' = (refusedKept \/ orphans > 0)
          /\ UNCHANGED <<resumedFull, rekept, settledNew>>

\* what an undone admission or an ended connection gives back of its own
\* @type: (Str, Int) => Int;
GiveBack(d, u) == IF cseat[d] = "seat" THEN u - 1 ELSE u

(* the ACK did not go out (stop refusal, the broker gave the handoff up): the admission is undone *)
Undo(d) ==
  /\ conn[d] = "adm"
  /\ used' = GiveBack(d, used)
  /\ pin' = IF cseat[d] = "pinned" /\ Mutant # "undo_no_unpin" THEN [pin EXCEPT ![d] = FALSE] ELSE pin
  /\ conn' = [conn EXCEPT ![d] = "none"] /\ cseat' = [cseat EXCEPT ![d] = "none"]
  /\ resuming' = [resuming EXCEPT ![d] = FALSE]
  /\ UNCHANGED <<ks, orphans, rounds>> /\ UNCHANGED ghosts

(* HANDOFF_ACK sent: the session's thread runs it *)
Ack(d) ==
  /\ conn[d] = "adm"
  /\ conn' = [conn EXCEPT ![d] = "run"]
  /\ UNCHANGED <<used, ks, pin, cseat, resuming, orphans, rounds>> /\ UNCHANGED ghosts

(* driver_session_run after db_info: the claim of a kept session (session_claim_kept_context under the session
   mutex, then the seat bookkeeping under css_Conn_rule_lock), or a new session.  ok is the login's verdict
   (boot_resume_client): a failed resume leaves the session kept (session_rekeep_client_context). *)
Claim(d, ok) ==
  /\ conn[d] = "run" /\ cseat[d] \in {"seat", "pinned", "unseated"} /\ ks[d] # "attached"
  /\ UNCHANGED <<orphans, rounds, resumedFull, refusedKept>>
  /\ IF resuming[d] /\ ks[d] = "kept" /\ (~pin[d] \/ cseat[d] = "pinned")
     THEN IF ok
          THEN /\ ks' = [ks EXCEPT ![d] = "attached"] /\ pin' = [pin EXCEPT ![d] = FALSE]
               \* the connection's own seat, if it brought one, goes back: the session's seat continues
               /\ used' = IF cseat[d] = "seat" /\ Mutant # "claim_keeps_seat" THEN used - 1 ELSE used
               /\ cseat' = [cseat EXCEPT ![d] = "none"] /\ conn' = conn
               /\ resuming' = [resuming EXCEPT ![d] = FALSE]
               /\ badRefuse' = badRefuse /\ UNCHANGED <<rekept, settledNew, badResumeRefused>>
          ELSE /\ ks' = ks /\ pin' = [pin EXCEPT ![d] = FALSE]
               /\ used' = IF Mutant = "fail_releases" THEN GiveBack(d, used) - 1 ELSE GiveBack(d, used)
               /\ cseat' = [cseat EXCEPT ![d] = "none"] /\ conn' = [conn EXCEPT ![d] = "none"]
               /\ resuming' = [resuming EXCEPT ![d] = FALSE]
               /\ rekept' = TRUE /\ UNCHANGED <<badRefuse, settledNew, badResumeRefused>>
     \* not a resume (or its session expired meanwhile): a new session
     ELSE IF cseat[d] = "seat"
     THEN /\ ks' = [ks EXCEPT ![d] = "attached"] /\ cseat' = [cseat EXCEPT ![d] = "none"]
          /\ UNCHANGED <<used, pin, conn, badRefuse, rekept, settledNew, badResumeRefused>>
          /\ resuming' = [resuming EXCEPT ![d] = FALSE]
     ELSE IF cseat[d] = "unseated" /\ (used < MaxN \/ Mutant = "unseated_no_recheck")
     THEN /\ ks' = [ks EXCEPT ![d] = "attached"] /\ cseat' = [cseat EXCEPT ![d] = "none"]
          /\ used' = used + 1 /\ settledNew' = TRUE
          /\ UNCHANGED <<pin, conn, badRefuse, rekept, badResumeRefused>>
          /\ resuming' = [resuming EXCEPT ![d] = FALSE]
     \* an unseated connection with nothing to settle into is refused (-669); a pinned one whose session left
     \* cannot happen (the pin holds the session), a mutant may get here
     ELSE /\ UNCHANGED <<used, ks, pin, rekept, settledNew>>
          /\ cseat' = [cseat EXCEPT ![d] = "none"] /\ conn' = [conn EXCEPT ![d] = "none"]
          /\ resuming' = [resuming EXCEPT ![d] = FALSE]
          /\ badRefuse' = (badRefuse \/ used < MaxN)
          /\ badResumeRefused' = (badResumeRefused \/ cseat[d] = "pinned")

(* the driver closes (CON_CLOSE) or its socket fails on an AUTO session: the session ends with its seat *)
Close(d) ==
  /\ conn[d] = "run" /\ ks[d] = "attached"
  /\ used' = used - 1
  /\ ks' = [ks EXCEPT ![d] = "none"] /\ conn' = [conn EXCEPT ![d] = "none"]
  /\ UNCHANGED <<pin, cseat, resuming, orphans, rounds>> /\ UNCHANGED ghosts

(* `cubrid broker reset` yields the idle AUTO session, or an ON connection drops (#689): kept with its seat *)
Detach(d) ==
  /\ conn[d] = "run" /\ ks[d] = "attached"
  /\ ks' = [ks EXCEPT ![d] = "kept"] /\ conn' = [conn EXCEPT ![d] = "none"]
  /\ UNCHANGED <<used, pin, cseat, resuming, orphans, rounds>> /\ UNCHANGED ghosts

(* the driver's process dies: its kept session stays until it expires *)
Forget(d) ==
  /\ ks[d] = "kept" /\ conn[d] = "none" /\ orphans < MaxOrph
  /\ ks' = [ks EXCEPT ![d] = "none"] /\ orphans' = orphans + 1
  /\ UNCHANGED <<used, pin, conn, cseat, resuming, rounds>> /\ UNCHANGED ghosts

(* the session-control daemon: session_state_timeout ran out on a kept session (state mutex, then the seat).
   A pinned session is skipped; with unseated connections in flight it waits while they count on it. *)
ExpireOk == Mode = "pin" \/ Cardinality(Unseated) < Free
Expire(d) ==
  /\ ks[d] = "kept" /\ (~pin[d] \/ Mutant = "expire_pinned") /\ ExpireOk
  /\ used' = used - 1 /\ ks' = [ks EXCEPT ![d] = "none"]
  /\ pin' = [pin EXCEPT ![d] = FALSE]
  /\ UNCHANGED <<conn, cseat, resuming, orphans, rounds>> /\ UNCHANGED ghosts
ExpireOrphan ==
  /\ orphans > 0 /\ ExpireOk
  /\ used' = used - 1 /\ orphans' = orphans - 1
  /\ UNCHANGED <<ks, pin, conn, cseat, resuming, rounds>> /\ UNCHANGED ghosts

(* every driver made its connections and none is in flight: the run is over (not a deadlock) *)
Done == /\ \A d \in Drivers : rounds[d] = MaxRounds /\ conn[d] = "none"
        /\ UNCHANGED vars

Next == \/ Done
        \/ \E d \in Drivers : \/ Connect(d) \/ Undo(d) \/ Ack(d) \/ Claim(d, TRUE) \/ Claim(d, FALSE)
                              \/ Close(d) \/ Detach(d) \/ Forget(d) \/ Expire(d)
        \/ ExpireOrphan

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK == /\ used \in 0..4 /\ used <= MaxN
          /\ ks \in [Drivers -> {"none", "attached", "kept"}]
          /\ pin \in [Drivers -> BOOLEAN]
          /\ conn \in [Drivers -> {"none", "adm", "run"}]
          /\ cseat \in [Drivers -> {"none", "seat", "pinned", "unseated"}]
          /\ resuming \in [Drivers -> BOOLEAN]
          /\ orphans \in 0..2 /\ orphans <= MaxOrph
          /\ rounds \in [Drivers -> 0..6] /\ \A d \in Drivers : rounds[d] <= MaxRounds
          /\ badResumeRefused \in BOOLEAN /\ badRefuse \in BOOLEAN /\ resumedFull \in BOOLEAN
          /\ refusedKept \in BOOLEAN /\ rekept \in BOOLEAN /\ settledNew \in BOOLEAN

(* C1: every seat in use belongs to exactly one holder — an attached or kept session, an orphan, or a connection's
   own seat — and there are never more than max_clients of them *)
Holders == Cardinality({d \in Drivers : ks[d] # "none"}) + orphans
           + Cardinality({d \in Drivers : conn[d] # "none" /\ cseat[d] = "seat"})
Seats == used = Holders /\ used <= MaxN

(* C2 (D2): a driver that comes back to its kept session is not refused for want of a seat *)
ResumeNotRefused == ~badResumeRefused

(* C3: nobody is refused while a normal seat is free *)
NoEarlyRefuse == ~badRefuse

(* C4: a pin belongs to the one connection resuming its session, and holds the session kept *)
PinOwned == \A d \in Drivers : pin[d] => (conn[d] # "none" /\ cseat[d] = "pinned" /\ ks[d] = "kept")

(* C5: a session runs on at most one connection; a running connection past its claim has its session attached *)
OneConn == \A d \in Drivers : (conn[d] = "run" /\ cseat[d] = "none") => ks[d] = "attached"

(* C6: connections in flight never outnumber the seats, so the threads that run them never do either *)
ThreadBound == Cardinality({d \in Drivers : conn[d] # "none"}) <= MaxN

IndInv == /\ TypeOK
          /\ Seats
          /\ ResumeNotRefused
          /\ NoEarlyRefuse
          /\ PinOwned
          /\ OneConn
          /\ ThreadBound
          /\ \A d \in Drivers : cseat[d] # "none" => conn[d] # "none"
          /\ \A d \in Drivers : ks[d] = "attached" => conn[d] = "run"
          /\ \A d \in Drivers : conn[d] = "adm" => cseat[d] # "none"
          /\ \A d \in Drivers : cseat[d] # "none" => ks[d] # "attached"
          /\ \A d \in Drivers : cseat[d] = "pinned" => pin[d] /\ resuming[d]
          /\ \A d \in Drivers : cseat[d] = "pinned" => Mode = "pin" /\ d \notin SSL
          /\ \A d \in Drivers : cseat[d] = "unseated" => Mode = "unseated"
          /\ \A d \in Drivers : resuming[d] => conn[d] # "none" /\ cseat[d] # "none"
          /\ \A d \in Drivers : (ks[d] = "kept" /\ conn[d] # "none" /\ Mode = "pin" /\ d \notin SSL) => pin[d]

\* Apalache: the inductive check over every value of the integer constants
CInit == /\ Drivers = {"d1", "d2", "d3"} /\ SSL = {} /\ Mode = "pin" /\ Mutant = "none"
         /\ MaxN \in 1..3 /\ MaxRounds \in 1..3 /\ MaxOrph \in 0..2

\* witnesses
NotResumedFull == ~resumedFull
NotRefusedKept == ~refusedKept
NotRekept == ~rekept
NotSettledNew == ~settledNew
=============================================================================
