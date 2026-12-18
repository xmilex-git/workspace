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
     C3 (NoValidRefused): A cancel that names the session (token, port, session id) is answered
         accepted whether or not the session has work to stop; only a cancel that does not name
         it is refused.
     C4 (NoUploadCancelMissed): A cancel accepted while an upload is open - between the upload's
         requests or too late to stop the request that was running - ends the upload: its next
         data or end request ends interrupted, unless the driver aborts the upload first. A
         session with no request running and no upload open keeps no interrupt of a cancel.
     C5 (KillKept): another transaction's KILL QUERY on the session's transaction is not dropped by
         the session's request boundaries: they clear only the interrupt the session's cancel set
         (tdes->cancel_interrupt), so a KILL QUERY sent while the session waits ends its next
         request that checks the interrupt (ER_INTERRUPTED), as a CAS process clears only the
         interrupt its own cancel signal set. Accepted, as with a CAS process: a boundary that clears
         the session's cancel drops a KILL QUERY pending with it (one flag).

   Another transaction's KILL QUERY (Kill, at most MaxKill) sets the same interrupt at any moment.

   Two clients share the server side (handle_cancel, the request bracket): Client = "thin" is
   the thin csql (one cancel thread, drained before the next request; it opens no upload),
   Client = "driver" is a driver whose second connection sends a cancel at any moment while
   its first runs the requests of an upload (INIT, SEND_DATA, END, ABORT).

   Constants:
     MaxReq     maximum sequential requests the client issues
     MaxKill    KILL QUERYs other transactions send
     MaxFrames  frames per request (1 = final only, 2 = 1 partial + final)
     DrainMode  "drain" (client waits for in-flight cancel EOF before next request)
                | "none" (fire-and-forget cancel, no wait before next request)
     Client     "thin" | "driver"
     Mutant     "none"
                | "no_drain"          (fire-and-forget cancel without drain/seq)
                | "no_sid_check"      (server ignores session id check on CANCEL)
                | "clear_on_partial"  (cdb9da11e csql_wire.c:1003: clears awaiting on partial frame)
                | "exec_only"         (6a06b1e675: a cancel is accepted only while a request executes)
                | "ack_no_upload"     (an idle cancel is accepted but an open upload is not interrupted)
                | "no_keep"           (request end clears the interrupt although the upload stays open)
                | "clear_always"      (the request boundaries clear the interrupt whether or not the
                                       session's cancel set it) *)
EXTENDS Integers, FiniteSets

CONSTANTS MaxReq, MaxFrames, MaxKill, Mutant, Client

\* apalache-type: MaxReq Int
\* apalache-type: MaxFrames Int
\* apalache-type: MaxKill Int
\* apalache-type: Mutant Str
\* apalache-type: Client Str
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
\* apalache-type: upOpen Bool
\* apalache-type: srvKind Str
\* apalache-type: intAtStart Bool
\* apalache-type: owed Bool
\* apalache-type: validRefused Bool
\* apalache-type: upMissed Bool
\* apalache-type: wUpHit Bool
\* apalache-type: wIdleAck Bool
\* apalache-type: wLateKept Bool
\* apalache-type: wAbortClear Bool
\* apalache-type: mark Bool
\* apalache-type: kills Int
\* apalache-type: killPend Bool
\* apalache-type: killIdle Bool
\* apalache-type: killLost Bool
\* apalache-type: wKillHit Bool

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
  intOrigin,      \* 0..MaxReq: request number whose cancel set tranInt (99 = spoof, 98 = a driver's cancel, 97 = a KILL QUERY)
  cancelNet,      \* set of in-flight CANCEL messages [req |-> r, sid |-> 1|2, id |-> cid]
  cancelDone,     \* set of cancel ids processed by server (for AF_UNIX EOF wait)
  nextCid,        \* next cancel id (bounded by MaxCid)
  activeCid,      \* cancel id the cancel thread is currently awaiting EOF for (0 = none)
  staleInt,       \* ghost: SrvStart entered with tranInt already TRUE
  wrongReqInt,    \* ghost: SrvCheckInt aborted srvReq due to a cancel from a different request
  wrongSidInt,    \* ghost: a spoofed sid (sid = 2) set tranInt
  goodCancel,     \* ghost: a legitimate cancel aborted its own request
  partialCancel,  \* ghost: a cancel posted after a partial frame arrived aborted that request
  upOpen,         \* an upload is open on the session (binding->upload_open between requests)
  srvKind,        \* kind of the request the server executes ("none" when idle)
  intAtStart,     \* tranInt as the executing request found it
  owed,           \* ghost: an accepted cancel is pending against the open upload
  validRefused,   \* ghost: a cancel naming the session was refused
  upMissed,       \* ghost: a data or end request of the upload ended normally while owed
  wUpHit,         \* ghost: a data or end request ended interrupted by a cancel pending at its start
  wIdleAck,       \* ghost: an idle session without an upload accepted a cancel
  wLateKept,      \* ghost: a cancel too late for its request stayed pending on the open upload
  wAbortClear,    \* ghost: an abort request ended an upload that owed a cancel
  mark,           \* tdes->cancel_interrupt: the session's cancel set tranInt
  kills,          \* KILL QUERYs sent
  killPend,       \* ghost: a KILL QUERY's interrupt is pending, neither taken nor dropped
  killIdle,       \* ghost: the pending KILL QUERY came while no request ran
  killLost,       \* ghost: a boundary dropped a pending KILL QUERY with no cancel of the session pending
  wKillHit        \* ghost: a request ended interrupted by a KILL QUERY sent while no request ran

vars == <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
          partialSent, partialRecvd, replySent, srvState, srvReq, tranInt,
          intOrigin, cancelNet, cancelDone, nextCid, activeCid,
          staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel,
          upOpen, srvKind, intAtStart, owed, validRefused, upMissed,
          wUpHit, wIdleAck, wLateKept, wAbortClear,
          mark, kills, killPend, killIdle, killLost, wKillHit>>

killVars == <<mark, kills, killPend, killIdle, killLost, wKillHit>>

upVars == <<upOpen, srvKind, intAtStart, owed, validRefused, upMissed,
            wUpHit, wIdleAck, wLateKept, wAbortClear>>

MaxCid == MaxReq + 1
Cids == 1..MaxCid
Reqs == 0..MaxReq
Sids == {1, 2, 3} \* 1 = thin csql's cancel, 2 = spoofed/reused session id, 3 = a driver's cancel
Kinds == {"none", "plain", "init", "data", "end", "abort", "other"}
StreamKinds == {"data", "end"}

\* upload state a normally ending request of the kind may leave
\* @type: (Str) => Set(Bool);
NextUp(k) ==
  IF k = "init" THEN BOOLEAN            \* STREAM_INIT: FINAL bundled or not
  ELSE IF k = "data" THEN {TRUE}        \* STREAM_SEND_DATA, not FINAL
  ELSE IF k = "other" THEN {TRUE}       \* a request the open upload does not admit
  ELSE {FALSE}                          \* plain; end (FINAL, STREAM_END); abort

DrainEnabled == Mutant # "no_drain"

CInit ==
  /\ MaxReq = 2
  /\ MaxFrames = 2
  /\ MaxKill = 1
  /\ Mutant = "none"
  /\ Client = "thin"

CInitDriver ==
  /\ MaxReq = 2
  /\ MaxFrames = 1
  /\ MaxKill = 1
  /\ Mutant = "none"
  /\ Client = "driver"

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
  /\ intOrigin \in (Reqs \union {97, 98, 99})
  /\ cancelNet \in SUBSET [req: Reqs, sid: Sids, id: Cids]
  /\ cancelDone \in SUBSET Cids
  /\ nextCid \in 1..(MaxCid + 1)
  /\ activeCid \in (0..MaxCid)
  /\ staleInt \in BOOLEAN
  /\ wrongReqInt \in BOOLEAN
  /\ wrongSidInt \in BOOLEAN
  /\ goodCancel \in BOOLEAN
  /\ partialCancel \in BOOLEAN
  /\ upOpen \in BOOLEAN
  /\ srvKind \in Kinds
  /\ intAtStart \in BOOLEAN
  /\ owed \in BOOLEAN
  /\ validRefused \in BOOLEAN
  /\ upMissed \in BOOLEAN
  /\ wUpHit \in BOOLEAN
  /\ wIdleAck \in BOOLEAN
  /\ wLateKept \in BOOLEAN
  /\ wAbortClear \in BOOLEAN
  /\ mark \in BOOLEAN
  /\ kills \in 0..MaxKill
  /\ killPend \in BOOLEAN
  /\ killIdle \in BOOLEAN
  /\ killLost \in BOOLEAN
  /\ wKillHit \in BOOLEAN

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
  /\ upOpen = FALSE
  /\ srvKind = "none"
  /\ intAtStart = FALSE
  /\ owed = FALSE
  /\ validRefused = FALSE
  /\ upMissed = FALSE
  /\ wUpHit = FALSE
  /\ wIdleAck = FALSE
  /\ wLateKept = FALSE
  /\ wAbortClear = FALSE
  /\ mark = FALSE
  /\ kills = 0
  /\ killPend = FALSE
  /\ killIdle = FALSE
  /\ killLost = FALSE
  /\ wKillHit = FALSE

(* Client main thread: send next request.
   With DrainEnabled, wire_roundtrip waits until any in-flight cancel thread finishes
   (cancelState = "idle" /\ sem = 0) before setting awaiting and sending the next request. *)
SendReq ==
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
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
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
  /\ cltState = "wait"
  /\ partialRecvd < partialSent
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ partialRecvd' = partialRecvd + 1
  /\ awaiting' = IF Mutant = "clear_on_partial" THEN FALSE ELSE awaiting
  /\ UNCHANGED <<cltState, cltReq, sem, cancelState, cancelReq, reqWire,
                 partialSent, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Client receives final reply frame CAS_CSQL_CHUNK_END after all partial frames. *)
RecvFinal ==
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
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
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
  /\ Client = "thin"
  /\ cltState # "done"
  /\ awaiting = TRUE
  /\ sem = 0
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ sem' = 1
  /\ UNCHANGED <<cltState, cltReq, awaiting, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Cancel thread wakes from sem_wait and checks wire_Awaiting_reply. *)
CancelWakeSend ==
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
  /\ cancelState = "idle"
  /\ sem = 1
  /\ awaiting = TRUE
  /\ nextCid <= MaxCid
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ sem' = 0
  /\ cancelState' = "sending"
  /\ cancelReq' = cltReq
  /\ UNCHANGED <<cltState, cltReq, awaiting, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

CancelWakeDrop ==
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
  /\ cancelState = "idle"
  /\ sem = 1
  /\ awaiting = FALSE
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ sem' = 0
  /\ UNCHANGED <<cltState, cltReq, awaiting, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Cancel thread writes CANCEL to adoption socket (or broker).
   With DrainEnabled, it shuts down write-half and waits for EOF (wait_eof);
   without DrainEnabled (no_drain), it closes immediately (idle). *)
CancelSend ==
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
  /\ cancelState = "sending"
  /\ nextCid <= MaxCid
  /\ LET cid == nextCid IN
     \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
     /\ cancelNet' = cancelNet \union {[req |-> cancelReq, sid |-> 1, id |-> cid]}
     /\ nextCid' = cid + 1
     /\ cancelState' = IF DrainEnabled THEN "wait_eof" ELSE "idle"
     /\ activeCid' = IF DrainEnabled THEN cid ELSE 0
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelDone, staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Cancel thread observes EOF on the AF_UNIX cancel socket after server handled CANCEL and closed. *)
CancelEof ==
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
  /\ cancelState = "wait_eof"
  /\ activeCid \in cancelDone
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ cancelState' = "idle"
  /\ activeCid' = 0
  /\ cancelReq' = 0
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* A spoofed or stale-TID cancel with wrong session id (sid = 2) arrives on the channel. *)
SpoofCancel ==
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
  /\ (srvState = "exec" \/ upOpen)
  /\ nextCid <= MaxCid
  /\ LET cid == nextCid IN
     /\ cancelNet' = cancelNet \union {[req |-> srvReq, sid |-> 2, id |-> cid]}
     /\ nextCid' = cid + 1
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelDone, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* A driver's second connection sends a cancel that names the session (broker "QC" with the
   session id), at any moment: while a request runs, between the requests of an upload, or
   on an idle session. *)
DriverCancel ==
  /\ Client = "driver"
  /\ cltState # "done"
  /\ nextCid <= MaxCid
  /\ LET cid == nextCid IN
     \* dead-ok: DriverCancel`): guarded by `Client = "driver"`, dead in the `Client = "thin"` cfgs only; the driver cfgs fire it.
     /\ cancelNet' = cancelNet \union {[req |-> 0, sid |-> 3, id |-> cid]}
     /\ nextCid' = cid + 1
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelDone, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>
  \* dead-ok: DriverCancel`): guarded by `Client = "driver"`, dead in the `Client = "thin"` cfgs only; the driver cfgs fire it.
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars

(* Server session thread: read request from wire and enter execution (executing = true).
   Before it, a request with no upload open clears the interrupt the session's cancel set
   (cas_process_request: db_set_interrupt (0), logtb_clear_tran_index_cancel in the server); a request of an
   open upload keeps it: the upload's next request takes it. Another transaction's KILL QUERY stays.
   The thin csql sends plain requests only. A driver's request is one of the upload's own
   (data, end, abort) or one the open upload does not admit (other) while an upload is open,
   and a plain request or STREAM_INIT otherwise. *)
\* @type: (Str) => Bool;
SrvStartK(k) ==
  /\ srvState = "idle"
  /\ reqWire > 0
  /\ k # "none"
  /\ (Client = "thin" => k = "plain")
  /\ (upOpen => k \in {"data", "end", "abort", "other"})
  /\ (~upOpen => k \in {"plain", "init"})
  /\ srvState' = "exec"
  /\ srvReq' = reqWire
  /\ reqWire' = 0
  /\ srvKind' = k
  /\ LET clr == ~upOpen /\ (mark \/ Mutant = "clear_always")
         int1 == IF clr THEN FALSE ELSE tranInt IN
     /\ tranInt' = int1
     /\ intOrigin' = IF int1 THEN intOrigin ELSE 0
     /\ intAtStart' = int1
     /\ staleInt' = (staleInt \/ (int1 /\ ~upOpen /\ ~killPend))
     /\ mark' = IF clr THEN FALSE ELSE mark
     /\ killPend' = IF clr THEN FALSE ELSE killPend
     /\ killIdle' = IF clr THEN FALSE ELSE killIdle
     /\ killLost' = (killLost \/ (clr /\ killPend /\ ~mark))
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq,
                 partialSent, partialRecvd, replySent,
                 cancelNet, cancelDone, nextCid, activeCid,
                 wrongReqInt, wrongSidInt, goodCancel, partialCancel>>
  /\ UNCHANGED <<upOpen, owed, validRefused, upMissed, wUpHit, wIdleAck, wLateKept, wAbortClear>>
  /\ UNCHANGED <<kills, wKillHit>>

SrvStart == \E k \in Kinds : SrvStartK(k)

(* Server streams a partial frame CAS_CSQL_CHUNK_MORE while executing and not interrupted. *)
SrvPartial ==
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ UNCHANGED upVars
  /\ UNCHANGED killVars
  /\ srvState = "exec"
  /\ ~tranInt
  /\ partialSent < MaxFrames - 1
  \* dead-ok: RecvPartial`), ``, ``, `` (`Sigint`), ``, ``, ``, ``, `` (`CancelWakeSend`), ``, ``, `` (`CancelWakeDrop`), ``, ``, `...
  /\ partialSent' = partialSent + 1
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialRecvd, replySent, srvState, srvReq, tranInt, intOrigin,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>

(* Server completes execution without an interrupt error and sends the final reply.
   Under binding->mutex: sets srvState = "idle", records whether an upload stays open (u) and
   clears the interrupt the session's cancel set unless it does. A data or end request that found the
   interrupt at its start cannot end this way: the server half of the stream request checks it
   before it takes the data. An abort and a request the upload does not admit do no such work. *)
\* @type: (Bool) => Bool;
SrvFinishNormalU(u) ==
  /\ srvState = "exec"
  /\ ~(intAtStart /\ srvKind \in StreamKinds)
  /\ u \in NextUp(srvKind)
  /\ LET clr == (~u \/ Mutant = "no_keep") /\ (mark \/ Mutant = "clear_always") IN
     /\ tranInt' = IF clr THEN FALSE ELSE tranInt
     /\ intOrigin' = IF clr THEN 0 ELSE intOrigin
     /\ mark' = IF clr THEN FALSE ELSE mark
     /\ killPend' = IF clr THEN FALSE ELSE killPend
     /\ killIdle' = IF clr THEN FALSE ELSE killIdle
     /\ killLost' = (killLost \/ (clr /\ killPend /\ ~mark))
  /\ srvState' = "idle"
  /\ replySent' = srvReq
  /\ srvReq' = 0
  /\ srvKind' = "none"
  /\ intAtStart' = FALSE
  /\ upOpen' = u
  /\ owed' = (u /\ (tranInt \/ owed))
  /\ upMissed' = (upMissed \/ (owed /\ srvKind \in StreamKinds))
  /\ wLateKept' = (wLateKept \/ (u /\ tranInt /\ ~intAtStart))
  /\ wAbortClear' = (wAbortClear \/ (srvKind = "abort" /\ owed))
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>
  /\ UNCHANGED <<validRefused, wUpHit, wIdleAck>>
  /\ UNCHANGED <<kills, wKillHit>>

SrvFinishNormal == \E u \in BOOLEAN : SrvFinishNormalU(u)

(* Server ends the request with the interrupt error: a check took the interrupt, whether a cancel
   or a KILL QUERY set it; the transaction is rolled back and with it an open upload; the request
   end clears the session's cancel. *)
SrvFinishInterrupted ==
  /\ srvState = "exec"
  /\ tranInt = TRUE
  /\ srvKind \in {"plain", "init", "data", "end"}
  /\ srvState' = "idle"
  /\ replySent' = srvReq
  /\ srvReq' = 0
  /\ tranInt' = FALSE
  /\ intOrigin' = 0
  /\ srvKind' = "none"
  /\ intAtStart' = FALSE
  /\ upOpen' = FALSE
  /\ owed' = FALSE
  /\ wrongReqInt' = (wrongReqInt \/ (intOrigin \in 1..MaxReq /\ intOrigin # srvReq))
  /\ goodCancel' = (goodCancel \/ (intOrigin = srvReq))
  /\ partialCancel' = (partialCancel \/ (intOrigin = srvReq /\ partialRecvd > 0))
  /\ wUpHit' = (wUpHit \/ (intAtStart /\ srvKind \in StreamKinds))
  /\ mark' = FALSE
  /\ killPend' = FALSE
  /\ killIdle' = FALSE
  /\ wKillHit' = (wKillHit \/ (killPend /\ killIdle))
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongSidInt>>
  /\ UNCHANGED <<validRefused, upMissed, wIdleAck, wLateKept, wAbortClear>>
  /\ UNCHANGED <<kills, killLost>>

(* Server adoption channel: handle_cancel pops a CANCEL from cancelNet. Under binding->mutex it
   checks that the cancel names the session (CancelAcked: the reply), and interrupts the
   transaction when a request executes or the last request left an upload open (CancelHits). *)
\* @type: ({req: Int, sid: Int, id: Int}) => Bool;
CancelNames(m) == (m.sid # 2) \/ (Mutant = "no_sid_check")
\* @type: ({req: Int, sid: Int, id: Int}) => Bool;
CancelAcked(m) ==
  /\ CancelNames(m)
  /\ (Mutant = "exec_only" => srvState = "exec")
\* @type: ({req: Int, sid: Int, id: Int}) => Bool;
CancelHits(m) ==
  /\ CancelNames(m)
  /\ \/ srvState = "exec"
     \/ (upOpen /\ Mutant \notin {"exec_only", "ack_no_upload"})

\* @type: ({req: Int, sid: Int, id: Int}) => Bool;
SrvHandleCancelM(m) ==
  /\ m \in cancelNet
  /\ cancelNet' = cancelNet \ {m}
  /\ cancelDone' = cancelDone \union {m.id}
  /\ IF CancelHits(m) THEN
       /\ tranInt' = TRUE
       /\ intOrigin' = IF m.sid = 2 THEN 99 ELSE IF m.sid = 3 THEN 98 ELSE m.req
       /\ wrongSidInt' = (wrongSidInt \/ (m.sid = 2))
       /\ mark' = TRUE
     ELSE
       /\ UNCHANGED <<tranInt, intOrigin, wrongSidInt, mark>>
  /\ owed' = (owed \/ (m.sid # 2 /\ CancelAcked(m) /\ srvState = "idle" /\ upOpen))
  /\ validRefused' = (validRefused \/ (m.sid # 2 /\ ~CancelAcked(m)))
  /\ wIdleAck' = (wIdleAck \/ (m.sid # 2 /\ CancelAcked(m) /\ srvState = "idle" /\ ~upOpen))
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq, nextCid, activeCid,
                 staleInt, wrongReqInt, goodCancel, partialCancel>>
  /\ UNCHANGED <<upOpen, srvKind, intAtStart, upMissed, wUpHit, wLateKept, wAbortClear>>
  /\ UNCHANGED <<kills, killPend, killIdle, killLost, wKillHit>>

SrvHandleCancel == \E m \in cancelNet : SrvHandleCancelM(m)

(* Another transaction's KILL QUERY on the session's transaction (xlogtb_kill_or_interrupt_tran:
   logtb_set_tran_index_interrupt), at any moment; it does not mark the session. *)
Kill ==
  /\ kills < MaxKill
  /\ kills' = kills + 1
  /\ tranInt' = TRUE
  /\ intOrigin' = IF tranInt THEN intOrigin ELSE 97
  /\ killPend' = TRUE
  /\ killIdle' = (killIdle \/ srvState = "idle")
  /\ UNCHANGED <<cltState, cltReq, awaiting, sem, cancelState, cancelReq, reqWire,
                 partialSent, partialRecvd, replySent, srvState, srvReq,
                 cancelNet, cancelDone, nextCid, activeCid,
                 staleInt, wrongReqInt, wrongSidInt, goodCancel, partialCancel>>
  /\ UNCHANGED upVars
  /\ UNCHANGED <<mark, killLost, wKillHit>>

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
  \/ DriverCancel
  \/ SrvStart
  \/ SrvPartial
  \/ SrvFinishNormal
  \/ SrvFinishInterrupted
  \/ SrvHandleCancel
  \/ Kill

Spec == Init /\ [][Next]_vars

(* Safety properties *)
NoStaleInterrupt == ~staleInt
NoWrongReqInterrupt == ~wrongReqInt
NoWrongSidInterrupt == ~wrongSidInt
IdleNeverInterrupted == (srvState = "idle" /\ ~upOpen /\ tranInt => killPend)
KillKept == ~killLost
NoValidRefused == ~validRefused
NoUploadCancelMissed == ~upMissed
PartialStillAwaiting == (cltState = "wait" => awaiting)

(* Witness invariants (violated when the outcome is reached) *)
NotGoodCancel == ~goodCancel
NotPartialCancel == ~partialCancel
NotTwoReqsDone == ~(cltState = "done" /\ cltReq = MaxReq)
NotUpHit == ~wUpHit
NotIdleAck == ~wIdleAck
NotLateKept == ~wLateKept
NotAbortClear == ~wAbortClear
NotKillHit == ~wKillHit

(* Inductive invariant *)
IndInv ==
  /\ TypeOK
  /\ NoStaleInterrupt
  /\ NoWrongReqInterrupt
  /\ NoWrongSidInterrupt
  /\ IdleNeverInterrupted
  /\ PartialStillAwaiting
  /\ NoValidRefused
  /\ NoUploadCancelMissed
  /\ KillKept
  /\ (Client \in {"thin", "driver"})
  /\ (Client = "thin" => ~upOpen /\ ~owed /\ srvKind \in {"none", "plain"} /\ (\A m \in cancelNet : m.sid # 3))
  /\ (Client = "driver" => sem = 0 /\ cancelState = "idle" /\ (\A m \in cancelNet : m.sid # 1))
  /\ (srvState = "idle" => srvKind = "none" /\ ~intAtStart)
  /\ (srvState = "exec" => srvKind # "none")
  /\ (srvState = "exec" /\ srvKind \in {"data", "end", "abort", "other"} => upOpen)
  /\ (srvState = "exec" /\ srvKind \in {"plain", "init"} => ~upOpen)
  /\ (intAtStart => tranInt)
  /\ (intAtStart /\ ~upOpen => killPend)
  /\ (mark => tranInt /\ (srvState = "exec" \/ upOpen))
  /\ (killPend => tranInt)
  /\ (killIdle => killPend)
  /\ (tranInt => mark \/ killPend)
  /\ (owed => tranInt /\ upOpen)
  /\ (srvState = "exec" /\ owed => intAtStart)
  /\ (awaiting => cltState = "wait")
  /\ (cltState = "wait" => cltReq >= 1)
  /\ (cltState = "idle" => ~awaiting /\ reqWire = 0 /\ srvState = "idle")
  /\ (cltState = "done" => ~awaiting /\ reqWire = 0 /\ srvState = "idle" /\ cltReq = MaxReq)
  /\ (reqWire > 0 => cltState = "wait" /\ reqWire = cltReq /\ srvState = "idle" /\ replySent = 0)
  /\ (srvState = "exec" => cltState = "wait" /\ srvReq = cltReq /\ reqWire = 0 /\ replySent = 0)
  /\ (srvState = "idle" => srvReq = 0 /\ (intOrigin # 0 => upOpen \/ killPend))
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
  /\ (DrainEnabled /\ Client = "thin" => (tranInt /\ intOrigin # 97 => intOrigin = srvReq))
  /\ (Client = "driver" => (tranInt => intOrigin \in {97, 98}))
  /\ (intOrigin = 97 => killPend)
  /\ (killPend => kills >= 1)
  /\ (killPend /\ ~mark => intOrigin = 97)
  /\ (tranInt => intOrigin # 0)
  /\ (tranInt => intOrigin # 99)
  /\ (~tranInt => intOrigin = 0)
  /\ (DrainEnabled /\ srvState = "exec" /\ cltState = "wait" /\ sem = 1 => cltReq = srvReq)
  /\ (DrainEnabled => (cancelState = "sending" => cltState = "wait" \/ replySent = cltReq))
  /\ (DrainEnabled => (cancelState = "wait_eof" => cltState = "wait" \/ replySent = cltReq))
================================================================================
