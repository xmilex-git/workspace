------------------------------ MODULE LimitKill ------------------------------
(* The kill for runtime_memory_limit (session_kill_for_rtmem_limit, css_shutdown_conn_for_rtmem_limit) against a
   fold session, beside an innocent session that takes the transaction index the killed one gives back.

   The session thread V reads its driver's socket itself, so no connection worker closes its connection: the killer K
   shuts the read side of the socket, raises the interrupt and wakes a suspended thread. At its end V first lets go of
   its session, then gives its transaction index back, and then its connection leaves the active list. The innocent
   session I takes a free index. D frees a session marked force_destroy when no connection holds it: its account is
   back at 0 then.

   KILL TRANSACTION (css_shutdown_conn_by_tran_index) takes the same steps from KLock on, without the mark. *)
EXTENDS Naturals

CONSTANTS MaxReq, Mutant
Mutants == {"none", "no_session_branch", "raise_after_unlock", "count_raise", "end_keeps_open", "no_wake"}
ASSUME Assm == MaxReq \in Nat /\ Mutant \in Mutants
\* apalache-type: MaxReq Int
\* apalache-type: Mutant Str
\* apalache-type: idx Str
\* apalache-type: intr Bool
\* apalache-type: vpc Str
\* apalache-type: reqs Int
\* apalache-type: took Bool
\* apalache-type: resumed Bool
\* apalache-type: conn Str
\* apalache-type: shut Bool
\* apalache-type: anchor Str
\* apalache-type: kpc Str
\* apalache-type: saw Bool
\* apalache-type: victim Int
\* apalache-type: cnt Bool
\* apalache-type: force Bool
\* apalache-type: freed Bool
\* apalache-type: hit Bool

(* idx: who holds the transaction index; intr: tdes->interrupt of that index
   vpc: V "wire" reads the socket, "run" inside a request, "susp" suspended in it, "end" its statement took the
        interrupt, "close" the request loop ended, "detached" the session is unreferenced, "marked" the connection is out of the killers' reach, "released" the
        index is given back, "gone" the connection is out of the active list
   conn: status of V's connection entry; shut: the read side of the socket is shut
   anchor: the lock of the active connection list; kpc, cnt: K
   saw (ghost): K found the connection open; victim (ghost): the request V served when K found it, or 0
   took (ghost): that request took the interrupt; hit (ghost): I's transaction was interrupted *)
VARIABLES idx, intr, vpc, reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit
vars == <<idx, intr, vpc, reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>

Init == /\ idx = "v" /\ intr = FALSE /\ vpc = "wire" /\ reqs = 0 /\ took = FALSE /\ resumed = FALSE
        /\ conn = "open" /\ shut = FALSE /\ anchor = "none" /\ kpc = "idle" /\ saw = FALSE /\ victim = 0
        /\ cnt = FALSE /\ force = FALSE /\ freed = FALSE /\ hit = FALSE

InReq == vpc \in {"run", "susp"}
Unreferenced == {"detached", "marked", "released", "gone"}

(* --- V --- *)
\* the kernel gives a request that was sent, also after the shutdown of the read side
Read == /\ vpc = "wire" /\ reqs < MaxReq
        /\ vpc' = "run" /\ reqs' = reqs + 1 /\ took' = FALSE
        /\ UNCHANGED <<idx, intr, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
\* under the entry lock: no interrupt, so suspend
Suspend == /\ vpc = "run" /\ ~intr
           /\ vpc' = "susp" /\ resumed' = FALSE
           /\ UNCHANGED <<idx, intr, reqs, took, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
Woken == /\ vpc = "susp" /\ resumed
         /\ vpc' = "run" /\ resumed' = FALSE
         /\ UNCHANGED <<idx, intr, reqs, took, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
\* what it waits for came
WaitOver == /\ vpc = "susp" /\ ~resumed
            /\ vpc' = "run"
            /\ UNCHANGED <<idx, intr, reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
Take == /\ vpc = "run" /\ intr
        /\ vpc' = "end" /\ intr' = FALSE /\ took' = TRUE
        /\ UNCHANGED <<idx, reqs, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
\* the end of a request clears the session's own cancel only: the interrupt of a kill can stay for the next request
Reply == /\ vpc \in {"run", "end"}
         /\ vpc' = "wire" /\ intr' \in {FALSE, intr}
         /\ UNCHANGED <<idx, reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
Eof == /\ vpc = "wire" /\ shut
       /\ vpc' = "close"
       /\ UNCHANGED <<idx, intr, reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
\* the driver closes its connection by itself
Leave == /\ vpc = "wire"
         /\ vpc' = "close"
         /\ UNCHANGED <<idx, intr, reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
Detach == /\ vpc = "close"
          /\ vpc' = "detached"
          /\ UNCHANGED <<idx, intr, reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
Mark == /\ vpc = "detached" /\ anchor = "none"
        /\ vpc' = "marked"
        /\ conn' = IF Mutant = "end_keeps_open" THEN conn ELSE "closing"
        /\ UNCHANGED <<idx, intr, reqs, took, resumed, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
Release == /\ vpc = "marked"
           /\ vpc' = "released" /\ idx' = "free" /\ intr' = FALSE
           /\ UNCHANGED <<reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>
FreeConn == /\ vpc = "released" /\ anchor = "none"
            /\ vpc' = "gone" /\ conn' = "gone"
            /\ UNCHANGED <<idx, intr, reqs, took, resumed, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>

(* --- I --- *)
Reuse == /\ idx = "free"
         /\ idx' = "i"
         /\ UNCHANGED <<intr, vpc, reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, freed, hit>>

(* --- K --- *)
Choose == /\ kpc = "idle"
          /\ force' = TRUE
          /\ kpc' = IF vpc \in Unreferenced THEN "done" ELSE "chosen"
          /\ UNCHANGED <<idx, intr, vpc, reqs, took, resumed, conn, shut, anchor, saw, victim, cnt, freed, hit>>
\* the memory limit finds a connection by its session, which a detached one has no more; KILL TRANSACTION by its index
KLock == /\ kpc = "chosen" /\ anchor = "none"
         /\ anchor' = "k"
         /\ \/ /\ conn = "open"
               /\ conn' = "closing" /\ saw' = TRUE /\ victim' = IF InReq THEN reqs ELSE 0
               /\ kpc' = IF Mutant = "no_session_branch" THEN "raise" ELSE "shut"
            \/ /\ conn # "open" \/ vpc = "detached"
               /\ kpc' = "unlock" /\ UNCHANGED <<conn, saw, victim>>
         /\ UNCHANGED <<idx, intr, vpc, reqs, took, resumed, shut, cnt, force, freed, hit>>
KShut == /\ kpc = "shut"
         /\ shut' = TRUE
         /\ kpc' = IF Mutant = "raise_after_unlock" THEN "unlock" ELSE "raise"
         /\ UNCHANGED <<idx, intr, vpc, reqs, took, resumed, conn, anchor, saw, victim, cnt, force, freed, hit>>
\* logtb_set_tran_index_interrupt: on whoever holds the index; it wakes a thread in SLEEP itself, no other wait
KRaise == /\ kpc = "raise"
          /\ intr' = (intr \/ (idx # "free" /\ (anchor = "k" \/ cnt))) \* dead-ok: cnt is read without the lock only
          /\ hit' = (hit \/ (idx = "i" /\ (anchor = "k" \/ cnt))) \* dead-ok: the index is never I's under the lock
          /\ kpc' = IF anchor = "k" THEN "unlock"
                    ELSE "wake" \* dead-ok: only the mutant raise_after_unlock raises without the lock
          /\ resumed' \in {resumed, resumed \/ (idx = "v" /\ vpc = "susp")}
          /\ UNCHANGED <<idx, vpc, reqs, took, conn, shut, anchor, saw, victim, cnt, force, freed>>
\* the wrong orders raise after the lock is gone: whatever the index is then, or only when a thread of the client was
\* counted before (the order of net_server_wakeup_workers)
KUnlock == /\ kpc = "unlock"
           /\ anchor' = "none"
           /\ cnt' = (Mutant = "raise_after_unlock"
                      \/ (Mutant = "count_raise" /\ vpc \in {"run", "susp", "end"})) \* dead-ok: the mutant's own count
           /\ kpc' = IF ~saw \/ Mutant = "no_wake" THEN "done"
                     ELSE IF Mutant \in {"raise_after_unlock", "count_raise"} THEN "raise" \* dead-ok: those mutants only
                     ELSE "wake"
           /\ UNCHANGED <<idx, intr, vpc, reqs, took, resumed, conn, shut, saw, victim, force, freed, hit>>
\* wakes the suspended thread of an interrupted transaction, and raises nothing
KWake == /\ kpc = "wake"
         /\ resumed' = (resumed \/ (idx = "v" /\ intr /\ vpc = "susp"))
         /\ kpc' = "done"
         /\ UNCHANGED <<idx, intr, vpc, reqs, took, conn, shut, anchor, saw, victim, cnt, force, freed, hit>>

(* --- D --- *)
Remove == /\ force /\ vpc \in Unreferenced /\ ~freed
          /\ freed' = TRUE
          /\ UNCHANGED <<idx, intr, vpc, reqs, took, resumed, conn, shut, anchor, kpc, saw, victim, cnt, force, hit>>

\* the driver says nothing more and nobody kills the session
Idle == vpc = "wire" /\ kpc \in {"idle", "done"} /\ UNCHANGED vars
Term == vpc = "gone" /\ kpc \in {"idle", "done"} /\ (force => freed) /\ idx = "i" /\ UNCHANGED vars

VStep == Suspend \/ Woken \/ Take \/ Reply \/ Eof \/ Detach \/ Mark \/ Release \/ FreeConn
KStep == KLock \/ KShut \/ KRaise \/ KUnlock \/ KWake
Next == Read \/ WaitOver \/ Leave \/ VStep \/ Reuse \/ Choose \/ KStep \/ Remove \/ Idle \/ Term
Spec == Init /\ [][Next]_vars
\* a suspended thread is only sure to run again when it is woken: WaitOver has no fairness
LiveSpec == /\ Spec /\ WF_vars(Woken) /\ WF_vars(Take \/ Reply) /\ WF_vars(Eof) /\ WF_vars(Detach) /\ WF_vars(Mark) /\ WF_vars(Release)
            /\ WF_vars(FreeConn) /\ WF_vars(KStep) /\ WF_vars(Remove)

TypeOK == /\ idx \in {"v", "free", "i"} /\ intr \in BOOLEAN
          /\ vpc \in {"wire", "run", "susp", "end", "close", "detached", "marked", "released", "gone"}
          /\ reqs \in 0..MaxReq /\ took \in BOOLEAN /\ resumed \in BOOLEAN
          /\ conn \in {"open", "closing", "gone"} /\ shut \in BOOLEAN /\ anchor \in {"none", "k"}
          /\ kpc \in {"idle", "chosen", "shut", "raise", "unlock", "wake", "done"}
          /\ saw \in BOOLEAN /\ victim \in 0..MaxReq /\ cnt \in BOOLEAN /\ force \in BOOLEAN /\ freed \in BOOLEAN
          /\ hit \in BOOLEAN

VictimOn == victim # 0 /\ victim = reqs /\ InReq /\ ~took

\* C7: a kill that found the connection has shut its socket when it returns
LimitKilledIsShut == kpc = "done" /\ saw => shut
\* C8: no other session's transaction is interrupted
InnocentNotHit == ~hit
\* C9: the statement the kill found has the interrupt before it, took it or ended; asleep, it was woken
LimitKilledSeesInterrupt == kpc = "done" /\ VictimOn => intr
LimitKilledNotAsleep == kpc = "done" /\ VictimOn /\ vpc = "susp" => resumed
\* C10: the chosen session ends and gives its memory back
KilledSessionFreed == (kpc = "chosen") ~> freed

Wf == /\ (idx = "v" <=> vpc \notin {"released", "gone"})
      /\ (conn = "gone" <=> vpc = "gone")
      /\ (vpc \in {"run", "susp", "end"} => reqs > 0)
      /\ (idx # "v" => ~intr)
      /\ victim <= reqs
      /\ (anchor = "k" <=> kpc \in {"shut", "raise", "unlock"})
      /\ (kpc # "idle" => force)
      /\ ~cnt
Closed == vpc \in {"marked", "released"} => conn = "closing"
SawFirst == /\ (kpc \in {"shut", "raise", "wake"} => saw)
            /\ (saw => conn # "open")
            /\ (kpc \in {"idle", "chosen"} => ~saw)
            /\ (~saw => victim = 0)
\* while K holds the lock after it found the connection open, V cannot reach Release
Reach == kpc \in {"shut", "raise"} => idx = "v" /\ vpc \in {"wire", "run", "susp", "end", "close", "detached"}
ShutKept == saw /\ kpc \in {"raise", "unlock", "wake", "done"} => shut
RaisedKept == kpc \in {"unlock", "wake", "done"} /\ VictimOn => intr

IndInv ==
  /\ TypeOK
  /\ Wf
  /\ Closed
  /\ SawFirst
  /\ Reach
  /\ ShutKept
  /\ RaisedKept
  /\ LimitKilledIsShut
  /\ InnocentNotHit
  /\ LimitKilledSeesInterrupt
  /\ LimitKilledNotAsleep

CInit == MaxReq \in 1..4 /\ Mutant = "none"

\* witnesses
NotFreedAfterKill == ~(freed /\ saw)
NotReusedDuringKill == ~(idx = "i" /\ kpc = "wake")
NotWokenVictim == ~(kpc = "done" /\ VictimOn /\ vpc = "susp" /\ resumed)
=============================================================================
