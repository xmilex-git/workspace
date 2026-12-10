------------------------------ MODULE KillWake ------------------------------
(* KILL TRANSACTION and the server's shutdown against a fold session. The session thread S reads its driver's
   socket itself and runs each request in-process; no connection worker closes its connection and no request
   worker runs its statement. The killer K (another session's KILL TRANSACTION, css_shutdown_conn_by_tran_index)
   shuts the read side of the socket, raises the transaction's interrupt, wakes a thread suspended in SLEEP, and
   wakes the other suspended kinds when it counts a thread running a request of the transaction. The aborter A
   (log_abort_all_active_transaction at shutdown) aborts the transaction only when it counts no such thread.

   One session, one killer, one aborter. Time is not modeled: a statement suspended in SLEEP with no wake
   pending is the statement that sleeps its whole time. *)
EXTENDS Naturals

CONSTANTS MaxReq, WithAbort, Mutant
ASSUME Assm == /\ MaxReq \in Nat /\ WithAbort \in BOOLEAN
               /\ Mutant \in {"none", "shut_only", "gated", "wake_first", "pool_only"}
\* apalache-type: MaxReq Int
\* apalache-type: WithAbort Bool
\* apalache-type: Mutant Str
\* apalache-type: spc Str
\* apalache-type: buf Int
\* apalache-type: reqs Int
\* apalache-type: cur Int
\* apalache-type: shut Bool
\* apalache-type: inreq Bool
\* apalache-type: intr Bool
\* apalache-type: resumed Bool
\* apalache-type: took Bool
\* apalache-type: kpc Str
\* apalache-type: kcnt Int
\* apalache-type: victim Int
\* apalache-type: apc Str
\* apalache-type: acnt Int
\* apalache-type: aSaw Bool
\* apalache-type: abortUnder Bool

(* spc: S "wire" reads the socket, "got" serves a driver's request it has read and is outside an in-process
        request, "run" is inside one, "susp" is suspended in SLEEP, "end" is inside one whose statement took the
        interrupt, "gone" has retired
   buf: requests in the socket; reqs: requests the driver has sent; cur: the request S has read last
   shut: the read side of the socket is shut; inreq: S's in_process_request; intr: the transaction's interrupt
   resumed: S's resume status is "interrupt", not yet read
   kpc, kcnt: K; apc, acnt: A
   victim (ghost): the driver's request S was serving when K shut the socket, or 0
   took (ghost): the driver's request S serves has taken the interrupt
   aSaw (ghost): S was inside a request when A counted
   abortUnder (ghost): A started the abort after a count taken while S was inside a request *)
VARIABLES spc, buf, reqs, cur, shut, inreq, intr, resumed, took, kpc, kcnt, victim, apc, acnt, aSaw, abortUnder

vars == <<spc, buf, reqs, cur, shut, inreq, intr, resumed, took, kpc, kcnt, victim, apc, acnt, aSaw, abortUnder>>

Init == /\ spc = "wire" /\ buf = 0 /\ reqs = 0 /\ cur = 0 /\ shut = FALSE /\ inreq = FALSE /\ intr = FALSE
        /\ resumed = FALSE /\ took = FALSE /\ kpc = "idle" /\ kcnt = 0 /\ victim = 0 /\ apc = "idle" /\ acnt = 0
        /\ aSaw = FALSE /\ abortUnder = FALSE

sv == <<spc, buf, reqs, cur, inreq, intr, resumed, took>>
kv == <<shut, kpc, kcnt, victim>>
av == <<apc, acnt, aSaw, abortUnder>>

\* the driver sends its next request when it has the reply of the one before (the kernel takes it after a
\* shutdown of the read side too)
Send == /\ spc = "wire" /\ buf = 0 /\ reqs < MaxReq
        /\ buf' = 1 /\ reqs' = reqs + 1
        /\ UNCHANGED <<spc, cur, inreq, intr, resumed, took>> /\ UNCHANGED kv /\ UNCHANGED av
Read == /\ spc = "wire" /\ buf = 1
        /\ spc' = "got" /\ buf' = 0 /\ cur' = cur + 1 /\ took' = FALSE
        /\ UNCHANGED <<reqs, inreq, intr, resumed>> /\ UNCHANGED kv /\ UNCHANGED av
Eof == /\ spc = "wire" /\ buf = 0 /\ shut
       /\ spc' = "gone"
       /\ UNCHANGED <<buf, reqs, cur, inreq, intr, resumed, took>> /\ UNCHANGED kv /\ UNCHANGED av
\* the outermost enter_server: a driver's request enters the server half any number of times
Enter == /\ spc = "got"
         /\ spc' = "run" /\ inreq' = TRUE
         /\ UNCHANGED <<buf, reqs, cur, intr, resumed, took>> /\ UNCHANGED kv /\ UNCHANGED av
\* the statement reads the interrupt and takes it
Check == /\ spc = "run" /\ intr
         /\ spc' = "end" /\ intr' = FALSE /\ took' = TRUE
         /\ UNCHANGED <<buf, reqs, cur, inreq, resumed>> /\ UNCHANGED kv /\ UNCHANGED av
\* the outermost exit_server, after the interrupt or without reading it again
Leave == /\ spc \in {"run", "end"}
         /\ spc' = "got" /\ inreq' = FALSE
         /\ UNCHANGED <<buf, reqs, cur, intr, resumed, took>> /\ UNCHANGED kv /\ UNCHANGED av
\* SLEEP: under the entry lock, no interrupt, so suspend (the lock goes with the wait)
Sleep == /\ spc = "run" /\ ~intr
         /\ spc' = "susp" /\ resumed' = FALSE
         /\ UNCHANGED <<buf, reqs, cur, inreq, intr, took>> /\ UNCHANGED kv /\ UNCHANGED av
Woken == /\ spc = "susp" /\ resumed
         /\ spc' = "run" /\ resumed' = FALSE
         /\ UNCHANGED <<buf, reqs, cur, inreq, intr, took>> /\ UNCHANGED kv /\ UNCHANGED av
\* the sleep's own time is over
SleepOver == /\ spc = "susp" /\ ~resumed
             /\ spc' = "run"
             /\ UNCHANGED <<buf, reqs, cur, inreq, intr, resumed, took>> /\ UNCHANGED kv /\ UNCHANGED av
\* the end of the driver's request clears what is left of an interrupt
Reply == /\ spc = "got"
         /\ spc' = "wire" /\ intr' = FALSE
         /\ UNCHANGED <<buf, reqs, cur, inreq, resumed, took>> /\ UNCHANGED kv /\ UNCHANGED av

InFlight == spc \in {"got", "run", "susp"}

KShut == /\ kpc = "idle"
         /\ shut' = TRUE /\ victim' = IF InFlight THEN cur ELSE 0
         /\ kpc' = CASE Mutant = "shut_only" -> "done"
                     [] Mutant \in {"gated", "pool_only"} -> "count"
                     [] Mutant = "wake_first" -> "wake"
                     [] OTHER -> "intr"
         /\ UNCHANGED kcnt /\ UNCHANGED sv /\ UNCHANGED av
KIntr == /\ kpc = "intr"
         /\ intr' = TRUE
         /\ kpc' = IF Mutant = "wake_first" THEN "count" ELSE "wake"
         /\ UNCHANGED <<spc, buf, reqs, cur, inreq, resumed, took>> /\ UNCHANGED <<shut, kcnt, victim>> /\ UNCHANGED av
KWake == /\ kpc = "wake"
         /\ resumed' = (resumed \/ spc = "susp")
         /\ kpc' = IF Mutant = "wake_first" THEN "intr" ELSE "count"
         /\ UNCHANGED <<spc, buf, reqs, cur, inreq, intr, took>> /\ UNCHANGED <<shut, kcnt, victim>> /\ UNCHANGED av
KCount == /\ kpc = "count"
          /\ kcnt' = IF inreq /\ Mutant # "pool_only" THEN 1 ELSE 0
          /\ kpc' = "wake2"
          /\ UNCHANGED <<shut, victim>> /\ UNCHANGED sv /\ UNCHANGED av
\* net_server_wakeup_workers: with a running thread counted, the interrupt if it is not up, and the wake of a
\* suspended thread (SLEEP is one of the suspended kinds it wakes)
KWake2 == /\ kpc = "wake2"
          /\ intr' = (intr \/ kcnt > 0)
          /\ resumed' = (resumed \/ (kcnt > 0 /\ spc = "susp" /\ Mutant # "wake_first"))
          /\ kpc' = "done"
          /\ UNCHANGED <<spc, buf, reqs, cur, inreq, took>> /\ UNCHANGED <<shut, kcnt, victim>> /\ UNCHANGED av

ACount == /\ WithAbort /\ apc = "idle"
          /\ acnt' = IF inreq /\ Mutant # "pool_only" THEN 1 ELSE 0
          /\ aSaw' = inreq
          /\ apc' = "counted"
          /\ UNCHANGED abortUnder /\ UNCHANGED sv /\ UNCHANGED kv
AAct == /\ apc = "counted"
        /\ IF acnt = 0 THEN /\ apc' = "done" /\ abortUnder' = aSaw
                       ELSE /\ apc' = "idle" /\ UNCHANGED abortUnder
        /\ UNCHANGED <<acnt, aSaw>> /\ UNCHANGED sv /\ UNCHANGED kv

\* another interrupt of the transaction: the server's shutdown raises it for every session and wakes a SLEEP
XIntr == /\ WithAbort
         /\ intr' = TRUE /\ resumed' = (resumed \/ spc = "susp")
         /\ UNCHANGED <<spc, buf, reqs, cur, inreq, took>> /\ UNCHANGED kv /\ UNCHANGED av

Term == /\ kpc = "done" /\ (spc = "gone" \/ (spc = "wire" /\ buf = 0 /\ reqs = MaxReq /\ ~shut))
        /\ (apc = "done" \/ ~WithAbort)
        /\ UNCHANGED vars
\* a session nobody kills
Idle == /\ kpc = "idle" /\ spc = "wire" /\ buf = 0 /\ reqs = MaxReq /\ UNCHANGED vars

Next == \/ Send \/ Read \/ Eof \/ Enter \/ Check \/ Leave \/ Sleep \/ Woken \/ SleepOver \/ Reply
        \/ KShut \/ KIntr \/ KWake \/ KCount \/ KWake2 \/ ACount \/ AAct \/ XIntr \/ Term \/ Idle
Spec == Init /\ [][Next]_vars

TypeOK == /\ spc \in {"wire", "got", "run", "susp", "end", "gone"}
          /\ buf \in 0..1 /\ reqs \in 0..MaxReq /\ cur \in 0..MaxReq
          /\ shut \in BOOLEAN /\ inreq \in BOOLEAN /\ intr \in BOOLEAN /\ resumed \in BOOLEAN
          /\ took \in BOOLEAN
          /\ kpc \in {"idle", "intr", "wake", "count", "wake2", "done"} /\ kcnt \in 0..1
          /\ victim \in 0..MaxReq
          /\ apc \in {"idle", "counted", "done"} /\ acnt \in 0..1
          /\ aSaw \in BOOLEAN /\ abortUnder \in BOOLEAN

\* K has raised the interrupt / has also sent the wake
Raised == kpc \in {"wake", "count", "wake2", "done"}
Sent == kpc \in {"count", "wake2", "done"}
VictimOn == victim # 0 /\ victim = cur /\ InFlight /\ ~took

\* C1: once the kill has returned, the statement it found in the session has the interrupt before it, or is
\* gone; it is not left asleep with no wake
KilledSeesInterrupt == kpc = "done" /\ VictimOn => intr
KilledNotAsleep == kpc = "done" /\ VictimOn /\ spc = "susp" => resumed
\* C2: the shutdown starts no abort on a count taken while the session thread was inside a request
NoAbortUnderRequest == ~abortUnder

Wf == /\ (inreq <=> spc \in {"run", "susp", "end"})
      /\ (spc = "end" => took)
      /\ cur <= reqs /\ buf <= reqs
      /\ (spc \in {"got", "run", "susp", "end"} => cur > 0)
      /\ (buf = 1 => cur < reqs)
      /\ (kpc = "idle" => ~shut /\ victim = 0)
      /\ (kpc # "idle" => shut)
      /\ victim <= cur
RaisedKept == Raised /\ VictimOn => intr
WakeKept == Sent /\ VictimOn /\ spc = "susp" => resumed
CountKept == apc = "counted" /\ acnt = 0 => ~aSaw

IndInv ==
  /\ TypeOK
  /\ Wf
  /\ RaisedKept
  /\ WakeKept
  /\ CountKept
  /\ KilledSeesInterrupt
  /\ KilledNotAsleep
  /\ NoAbortUnderRequest

\* constants for Apalache
CInit == MaxReq \in 1..4 /\ WithAbort \in BOOLEAN /\ Mutant = "none"

\* witnesses
NotInterrupted == ~(kpc = "done" /\ victim # 0 /\ victim = cur /\ spc = "got" /\ took)
NotWokenSleeper == ~(Sent /\ VictimOn /\ spc = "susp" /\ resumed)
NotWindow == ~(kpc = "done" /\ VictimOn /\ spc = "got")
NotEof == ~(spc = "gone")
NotAbortWaited == ~(apc = "idle" /\ acnt = 1)
NotServedAfterShut == ~(shut /\ victim = 0 /\ spc = "run")
=============================================================================
