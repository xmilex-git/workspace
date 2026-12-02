------------------------------ MODULE ThinCancel ------------------------------
(* CBRD-27430 B5: thin csql cancellation protocol (csql_wire.c, adoption.cpp, cas_dispatch.c).

   The thin csql main thread sends SQL/session requests one at a time over its connection and waits
   for reply frames (zero or more partial frames CAS_CSQL_CHUNK_MORE, then one final frame
   CAS_CSQL_CHUNK_END). An asynchronous SIGINT handler posts a semaphore only while the client
   awaits a reply; a dedicated cancel thread wakes and sends CANCEL to the server's adoption
   control channel.

   Claims:
     C1a (NoStaleInterrupt): A cancel arriving after a request finishes never leaves a pending
         interrupt on an idle session to abort the next request.
     C1b (NoWrongReqInterrupt): A cancel sent for request r1 never aborts a later request r2
         (r2 # r1).
     C1c (NoWrongSidInterrupt): A cancel carrying a wrong session id never interrupts the session.
     C1d (CanCancelPartial): While streaming partial frames (CAS_CSQL_CHUNK_MORE), the client
         stays awaiting-reply so SIGINT can still cancel the running request.

   Constants:
     MaxReq     maximum sequential requests the client issues
     MaxFrames  frames per request (1 = final only, 2 = 1 partial + final)
     DrainMode  "drain" (client waits for in-flight cancel EOF before next request)
                | "none" (fire-and-forget cancel, no wait before next request)
     Mutant     "none"
                | "old_shortcut"      (cdb9da11e: server interrupts idle session)
                | "no_clear_on_end"   (server checks executing, but forgets to clear interrupt on end)
                | "no_drain"          (fire-and-forget cancel without drain/seq)
                | "no_sid_check"      (server ignores session id check on CANCEL)
                | "clear_on_partial"  (cdb9da11e csql_wire.c:1003: clears awaiting on partial frame) *)
EXTENDS Integers, FiniteSets

CONSTANTS MaxReq, MaxFrames, Mutant

\* apalache-type: MaxReq Int
\* apalache-type: MaxFrames Int
\* apalache-type: Mutant Str
\* apalache-type: cltState Str
\* apalache-type: cltReq Int
\* apalache-type: awaiting Bool
\* apalache-type: sem Int
\* apalache-type: cancelState Str
\* apalache-type: cancelReq Int
\* apalache-type: reqWire Int
\* apalache-type: partialSent Int
\* apalache-type: partialRecvd Int
\* apalache-type: replySent Int
\* apalache-type: srvState Str
\* apalache-type: srvReq Int
\* apalache-type: tranInt Bool
\* apalache-type: intOrigin Int
\* apalache-type: cancelNet Set({req: Int, sid: Int, id: Int})
\* apalache-type: cancelDone Set(Int)
\* apalache-type: nextCid Int
\* apalache-type: activeCid Int
\* apalache-type: staleInt Bool
\* apalache-type: wrongReqInt Bool
\* apalache-type: wrongSidInt Bool
\* apalache-type: goodCancel Bool
\* apalache-type: partialCancel Bool

VARIABLES cltState,       \* "idle" | "wait" | "done"
  cltReq,         \* 0..MaxReq: request currently issued or last completed
  awaiting,       \* wire_Awaiting_reply
  sem,            \* 0..1: bounded semaphore count (SIGINT posts)
  cancelState,    \* "idle" | "sending" | "wait_eof"
  cancelReq,      \* request number captured when cancel thread woke
  reqWire,        \* 0..MaxReq: request in wire waiting for server to read (0 = none)
  partialSent,    \* 0..MaxFrames-1: partial frames server has sent for srvReq
  partialRecvd,   \* 0..MaxFrames-1: partial frames client has read for cltReq
  replySent,      \* 0..MaxReq: final reply sent by server (0 = none for current req)
  srvState,       \* "idle" | "exec"
  srvReq,         \* 0..MaxReq: request server is executing (0 when idle)
  tranInt,        \* session transaction interrupt flag
  intOrigin,      \* 0..MaxReq: request number whose cancel set tranInt (99 = spoof)
  cancelNet,      \* set of in-flight CANCEL messages [req |-> r, sid |-> 1|2, id |-> cid]
  cancelDone,     \* set of cancel ids processed by server (for AF_UNIX EOF wait)
  nextCid,        \* next cancel id (bounded by MaxCid)
  activeCid,      \* cancel id the cancel thread is currently awaiting EOF for (0 = none)
  staleInt,       \* ghost: SrvStart entered with tranInt already TRUE
  wrongReqInt,    \* ghost: SrvCheckInt aborted srvReq due to a cancel from a different request
  wrongSidInt,    \* ghost: a spoofed sid (sid = 2) set tranInt
  goodCancel,     \* ghost: a legitimate cancel aborted its own request
  partialCancel   \* ghost: a cancel posted after a partial frame arrived aborted that request

vars == <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
          partialSent, partialRecvd, replySent, srvState, srvReq, tranInt,
          intOrigin, cancelNet, cancelDone, nextCid, activeCid,
          staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

MaxCid == MaxReq + 1
Cids == 1..MaxCid
Reqs == 0..MaxReq
Sids == {1, 2} \* 1 = real session id, 2 = spoofed/reused session id

DrainEnabled == Mutant # "no_drain"

CInit ==
  /\ MaxReq = 2
  /\ MaxFrames = 2
  /\ Mutant = "none"

TypeOK ==
  /\ cltState \in {"idle", "wait", "done"}
  /\ cltReq \in Reqs
  /\ awaiting \in BOOLEAN
  /\ sem \in 0..1
  /\ cancelState \in {"idle", "sending", "wait_eof"}
  /\ cancelReq \in Reqs
  /\ reqWire \in Reqs
  /\ partialSent \in 0..(MaxFrames - 1)
  /\ partialRecvd \in 0..(MaxFrames - 1)
  /\ replySent \in Reqs
  /\ srvState \in {"idle", "exec"}
  /\ srvReq \in Reqs
  /\ tranInt \in BOOLEAN
  /\ intOrigin \in (Reqs \union {99})
  /\ cancelNet \in SUBSET [req: 1..MaxReq, sid: Sids, id: Cids]
  /\ cancelDone \in SUBSET Cids
  /\ nextCid \in 1..(MaxCid + 1)
  /\ activeCid \in (0..MaxCid)
  /\ staleInt \in BOOLEAN
  /\ wrongReqInt \in BOOLEAN
  /\ wrongSidInt \in BOOLEAN
  /\ goodCancel \in BOOLEAN
  /\ partialCancel \in BOOLEAN

Init ==
  /\ cltState = "idle"
  /\ cltReq = 0
  /\ awaiting = FALSE
  /\ sem = 0
  /\ cancelState = "idle"
  /\ cancelReq = 0
  /\ reqWire = 0
  /\ partialSent = 0
  /\ partialRecvd = 0
  /\ replySent = 0
  /\ srvState = "idle"
  /\ srvReq = 0
  /\ tranInt = FALSE
  /\ intOrigin = 0
  /\ cancelNet = {}
  /\ cancelDone = {}
  /\ nextCid = 1
  /\ activeCid = 0
  /\ staleInt = FALSE
  /\ wrongReqInt = FALSE
  /\ wrongSidInt = FALSE
  /\ goodCancel = FALSE
  /\ partialCancel = FALSE

(* Client main thread: send next request.
   With DrainEnabled, wire_roundtrip waits until any in-flight cancel thread finishes
   (cancelState = "idle" /\ sem = 0) before setting awaiting and sending the next request. *)
SendReq ==
  /\ cltState = "idle"
  /\ cltReq < MaxReq
  /\ reqWire = 0
  /\ srvState = "idle"
  /\ (DrainEnabled => (cancelState = "idle" /\ sem = 0))
  /\ cltState' = "wait"
  /\ cltReq' = cltReq + 1
  /\ awaiting' = TRUE
  /\ reqWire' = cltReq + 1
  /\ partialSent' = 0
  /\ partialRecvd' = 0
  /\ replySent' = 0
  /\ UNCHANGED <<sem, cancelState, cancelReq, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Client receives a partial frame CAS_CSQL_CHUNK_MORE.
   Old cdb9da11e (clear_on_partial) cleared wire_Awaiting_reply on the first reply header and
   did not restore it before looping back to next_frame:. *)
RecvPartial ==
  /\ cltState = "wait"
  /\ partialRecvd < partialSent
  /\ partialRecvd' = partialRecvd + 1
  /\ awaiting' = IF Mutant = "clear_on_partial" THEN FALSE ELSE awaiting
  /\ UNCHANGED <<cltState, cltReq, sem, cancelState, cancelReq, reqWire,
                 partialSent, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Client receives final reply frame CAS_CSQL_CHUNK_END after all partial frames. *)
RecvFinal ==
  /\ cltState = "wait"
  /\ partialRecvd = partialSent
  /\ replySent = cltReq
  /\ awaiting' = FALSE
  /\ cltState' = IF cltReq = MaxReq THEN "done" ELSE "idle"
  /\ UNCHANGED <<cltReq, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* SIGINT handler (csql_wire_cancel): async-signal-safe; posts semaphore only when awaiting. *)
Sigint ==
  /\ cltState # "done"
  /\ awaiting = TRUE
  /\ sem = 0
  /\ sem' = 1
  /\ UNCHANGED <<cltState, cltReq, awaiting, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Cancel thread wakes from sem_wait and checks wire_Awaiting_reply. *)
CancelWakeSend ==
  /\ cancelState = "idle"
  /\ sem = 1
  /\ awaiting = TRUE
  /\ nextCid <= MaxCid
  /\ sem' = 0
  /\ cancelState' = "sending"
  /\ cancelReq' = cltReq
  /\ UNCHANGED <<cltState, cltReq, awaiting, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

CancelWakeDrop ==
  /\ cancelState = "idle"
  /\ sem = 1
  /\ awaiting = FALSE
  /\ sem' = 0
  /\ UNCHANGED <<cltState, cltReq, awaiting, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Cancel thread writes CANCEL to adoption socket (or broker).
   With DrainEnabled, it shuts down write-half and waits for EOF (wait_eof);
   without DrainEnabled (no_drain), it closes immediately (idle). *)
CancelSend ==
  /\ cancelState = "sending"
  /\ nextCid <= MaxCid
  /\ LET cid == nextCid IN
     /\ cancelNet' = cancelNet \union {[req |-> cancelReq, sid |-> 1, id |-> cid]}
     /\ nextCid' = cid + 1
     /\ cancelState' = IF DrainEnabled THEN "wait_eof" ELSE "idle"
     /\ activeCid' = IF DrainEnabled THEN cid ELSE 0
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelDone, staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Cancel thread observes EOF on the AF_UNIX cancel socket after server handled CANCEL and closed. *)
CancelEof ==
  /\ cancelState = "wait_eof"
  /\ activeCid \in cancelDone
  /\ cancelState' = "idle"
  /\ activeCid' = 0
  /\ cancelReq' = 0
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* A spoofed or stale-TID cancel with wrong session id (sid = 2) arrives on the channel. *)
SpoofCancel ==
  /\ srvState = "exec"
  /\ nextCid <= MaxCid
  /\ LET cid == nextCid IN
     /\ cancelNet' = cancelNet \union {[req |-> srvReq, sid |-> 2, id |-> cid]}
     /\ nextCid' = cid + 1
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelDone, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Server session thread: read request from wire and enter execution (executing = true). *)
SrvStart ==
  /\ srvState = "idle"
  /\ reqWire > 0
  /\ srvState' = "exec"
  /\ srvReq' = reqWire
  /\ reqWire' = 0
  /\ staleInt' = (staleInt \/ tranInt)
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq,
                 partialSent, partialRecvd, replySent, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Server streams a partial frame CAS_CSQL_CHUNK_MORE while executing and not interrupted. *)
SrvPartial ==
  /\ srvState = "exec"
  /\ ~tranInt
  /\ partialSent < MaxFrames - 1
  /\ partialSent' = partialSent + 1
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Server completes execution (either interrupted or normal) and sends final reply.
   Under binding->mutex: sets srvState = "idle" and clears tranInt (unless no_clear_on_end). *)
SrvFinishNormal ==
  /\ srvState = "exec"
  /\ srvState' = "idle"
  /\ replySent' = srvReq
  /\ srvReq' = 0
  /\ tranInt' = IF Mutant = "no_clear_on_end" THEN tranInt ELSE FALSE
  /\ intOrigin' = IF Mutant = "no_clear_on_end" THEN intOrigin ELSE 0
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

SrvFinishInterrupted ==
  /\ srvState = "exec"
  /\ tranInt = TRUE
  /\ srvState' = "idle"
  /\ replySent' = srvReq
  /\ srvReq' = 0
  /\ tranInt' = FALSE
  /\ intOrigin' = 0
  /\ wrongReqInt' = (wrongReqInt \/ (intOrigin \in 1..MaxReq /\ intOrigin # srvReq))
  /\ goodCancel' = (goodCancel \/ (intOrigin = srvReq))
  /\ partialCancel' = (partialCancel \/ (intOrigin = srvReq /\ partialRecvd > 0))
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongSidInt>>

(* Server adoption channel: handle_cancel pops a CANCEL from cancelNet.
   Checks session id (binding_is_named_by) and executing flag (srvState = "exec") under binding->mutex. *)
SrvHandleCancel ==
  \E m \in cancelNet :
    /\ cancelNet' = cancelNet \ {m}
    /\ cancelDone' = cancelDone \union {m.id}
    /\ LET sidOk == (m.sid = 1) \/ (Mutant = "no_sid_check")
           execOk == (srvState = "exec") \/ (Mutant = "old_shortcut")
       IN
       IF sidOk /\ execOk THEN
         /\ tranInt' = TRUE
         /\ intOrigin' = IF m.sid = 2 THEN 99 ELSE m.req
         /\ wrongSidInt' = (wrongSidInt \/ (m.sid = 2))
       ELSE
         /\ UNCHANGED <<tranInt, intOrigin, wrongSidInt>>
    /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                   partialSent, partialRecvd, replySent, srvState, srvReq, nextCid, activeCid,
                   staleInt, wrongReqInt, goodCancel, partialCancel>>

Next ==
  \/ SendReq
  \/ RecvPartial
  \/ RecvFinal
  \/ Sigint
  \/ CancelWakeSend
  \/ CancelWakeDrop
  \/ CancelSend
  \/ CancelEof
  \/ SpoofCancel
  \/ SrvStart
  \/ SrvPartial
  \/ SrvFinishNormal
  \/ SrvFinishInterrupted
  \/ SrvHandleCancel

Spec == Init /\ [][Next]_vars

(* Safety properties *)
NoStaleInterrupt == ~staleInt
NoWrongReqInterrupt == ~wrongReqInt
NoWrongSidInterrupt == ~wrongSidInt
IdleNeverInterrupted == (srvState = "idle" => ~tranInt)
PartialStillAwaiting == (cltState = "wait" => awaiting)

(* Witness invariants (violated when the outcome is reached) *)
NotGoodCancel == ~goodCancel
NotPartialCancel == ~partialCancel
NotTwoReqsDone == ~(cltState = "done" /\ cltReq = MaxReq)

(* Inductive invariant *)
IndInv ==
  /\ TypeOK
  /\ NoStaleInterrupt
  /\ NoWrongReqInterrupt
  /\ NoWrongSidInterrupt
  /\ IdleNeverInterrupted
  /\ PartialStillAwaiting
  /\ (awaiting => cltState = "wait")
  /\ (cltState = "wait" => cltReq >= 1)
  /\ (cltState = "idle" => ~awaiting /\ reqWire = 0 /\ srvState = "idle")
  /\ (cltState = "done" => ~awaiting /\ reqWire = 0 /\ srvState = "idle" /\ cltReq = MaxReq)
  /\ (reqWire > 0 => cltState = "wait" /\ reqWire = cltReq /\ srvState = "idle" /\ replySent = 0)
  /\ (srvState = "exec" => cltState = "wait" /\ srvReq = cltReq /\ reqWire = 0 /\ replySent = 0)
  /\ (srvState = "idle" => srvReq = 0 /\ intOrigin = 0)
  /\ (replySent > 0 => cltState \in {"wait", "idle", "done"} /\ replySent = cltReq /\ srvState = "idle" /\ reqWire = 0)
  /\ (partialRecvd <= partialSent)
  /\ (partialSent > 0 => cltReq >= 1)
  /\ (cancelState = "sending" => cancelReq >= 1 /\ cancelReq <= cltReq)
  /\ (cancelState = "wait_eof" => DrainEnabled /\ activeCid \in 1..(nextCid - 1) /\ cancelReq = cltReq)
  /\ (cancelState # "wait_eof" => activeCid = 0)
  /\ (\A m \in cancelNet : m.id < nextCid /\ m.id \notin cancelDone)
  /\ (\A m1, m2 \in cancelNet : m1.id = m2.id => m1 = m2)
  /\ (\A d \in cancelDone : d < nextCid)
  /\ (DrainEnabled => \A m \in cancelNet : m.sid = 1 => (cancelState = "wait_eof" /\ m.id = activeCid /\ m.req = cltReq))
  /\ (DrainEnabled => (cancelState = "sending" => cancelReq = cltReq))
  /\ (DrainEnabled => (tranInt => intOrigin = srvReq))
  /\ (tranInt => intOrigin # 99)
  /\ (~tranInt => intOrigin = 0)
  /\ (DrainEnabled /\ srvState = "exec" /\ cltState = "wait" /\ sem = 1 => cltReq = srvReq)
  /\ (DrainEnabled => (cancelState = "sending" => cltState = "wait" \/ replySent = cltReq))
  /\ (DrainEnabled => (cancelState = "wait_eof" => cltState = "wait" \/ replySent = cltReq))
================================================================================
