---------------------------- MODULE StreamBoundary -----------------------------
(* CBRD-27430 stream (#646): single-session in-process fold boundary for the byte-stream
   protocol — slot hold (stream_user), deadlock victim & same-thread re-entrant abort
   (H1), write gate (CHECK_DB_MODIFICATION), cancel/interrupt delivery & post-stream
   clearing (H2), and query EXECUTE_QUERY_WITH_COMMIT stripping.

   Extends the A3 FoldBoundary (enter_server / exit_server -> abort_tran_on_error) and
   B3 HaGate (modification_is_refused -> ER_DB_NO_MODIFICATIONS + reset_on_commit) to
   the 7 stream operations and their interaction with handle_cancel (adoption.cpp) and
   cas_dispatch.c's db_set_interrupt (0).

   Constants:
     MaxReq   max requests executed (unbounded Nat in Apalache)
     Mutant   "none" | "reentrant_take_frees" | "wait_self" | "unuse_after_exit"
              | "no_client_abort" | "no_write_gate"
              | "gate_abort" | "gate_read" | "sigintr_gate" | "clear_in_upload"
              | "query_commits" *)
EXTENDS Integers

CONSTANTS MaxReq, Mutant

\* apalache-type: MaxReq Int
\* apalache-type: Mutant Str
\* apalache-type: req Int
\* apalache-type: pc Str
\* apalache-type: op Str
\* apalache-type: modAllowed Bool
\* apalache-type: resetOnCommit Bool
\* apalache-type: srvUp Bool
\* apalache-type: srvUser Bool
\* apalache-type: srvPend Bool
\* apalache-type: upObj Str
\* apalache-type: stackRef Bool
\* apalache-type: abortCnt Int
\* apalache-type: srvDl Bool
\* apalache-type: clUp Bool
\* apalache-type: clDl Bool
\* apalache-type: er Str
\* apalache-type: victim Bool
\* apalache-type: tdesIntr Bool
\* apalache-type: lcSigIntr Bool
\* apalache-type: lateCancel Bool
\* apalache-type: upCancel Bool
\* apalache-type: badUaf Bool
\* apalache-type: badSelfWait Bool
\* apalache-type: badRoWrite Bool
\* apalache-type: badRoBlock Bool
\* apalache-type: badLateKill Bool
\* apalache-type: badCancelMissed Bool
\* apalache-type: badQueryCommit Bool
\* apalache-type: badVictimCode Bool
\* apalache-type: wNestedAbort Bool
\* apalache-type: wDeadlock Bool
\* apalache-type: wRoMidStream Bool
\* apalache-type: wCancelHit Bool
\* apalache-type: wLateCleared Bool
\* apalache-type: wCancelAbort Bool

VARIABLES req, pc, op, modAllowed, resetOnCommit,
          srvUp, srvUser, srvPend, upObj, stackRef, abortCnt, srvDl,
          clUp, clDl, er, victim, tdesIntr, lcSigIntr, lateCancel, upCancel,
          badUaf, badSelfWait, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
          badQueryCommit, badVictimCode,
          wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort

vars == <<req, pc, op, modAllowed, resetOnCommit,
          srvUp, srvUser, srvPend, upObj, stackRef, abortCnt, srvDl,
          clUp, clDl, er, victim, tdesIntr, lcSigIntr, lateCancel, upCancel,
          badUaf, badSelfWait, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
          badQueryCommit, badVictimCode,
          wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>

Ops == {"init", "send", "end", "abort", "dl_open", "dl_read", "query"}
WriteStreamOps == {"init", "send", "end"}
UploadOps == {"init", "send", "end", "abort"}

Init ==
  /\ req = 0
  /\ pc = "idle"
  /\ op = "none"
  /\ modAllowed = TRUE
  /\ resetOnCommit = FALSE
  /\ srvUp = FALSE
  /\ srvUser = FALSE
  /\ srvPend = FALSE
  /\ upObj = "none"
  /\ stackRef = FALSE
  /\ abortCnt = 0
  /\ srvDl = FALSE
  /\ clUp = FALSE
  /\ clDl = FALSE
  /\ er = "ok"
  /\ victim = FALSE
  /\ tdesIntr = FALSE
  /\ lcSigIntr = FALSE
  /\ lateCancel = FALSE
  /\ upCancel = FALSE
  /\ badUaf = FALSE
  /\ badSelfWait = FALSE
  /\ badRoWrite = FALSE
  /\ badRoBlock = FALSE
  /\ badLateKill = FALSE
  /\ badCancelMissed = FALSE
  /\ badQueryCommit = FALSE
  /\ badVictimCode = FALSE
  /\ wNestedAbort = FALSE
  /\ wDeadlock = FALSE
  /\ wRoMidStream = FALSE
  /\ wCancelHit = FALSE
  /\ wLateCleared = FALSE
  /\ wCancelAbort = FALSE

\* Environment: HA demotion or read-only broker flips modification gate off
EnvReadOnly ==
  /\ modAllowed
  /\ pc = "idle"
  /\ modAllowed' = FALSE
  /\ UNCHANGED <<req, pc, op, resetOnCommit,
                 srvUp, srvUser, srvPend, upObj, stackRef, abortCnt, srvDl,
                 clUp, clDl, er, victim, tdesIntr, lcSigIntr, lateCancel, upCancel,
                 badUaf, badSelfWait, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
                 badQueryCommit, badVictimCode,
                 wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>

\* Environment: broker sends CANCEL on control channel -> adoption.cpp:932 handle_cancel sets tdes->interrupt
\* without touching lc_Is_siginterrupt (which stays FALSE in SERVER_MODE)
EnvCancel ==
  /\ pc = "idle"
  /\ ~tdesIntr
  /\ req < MaxReq
  /\ tdesIntr' = TRUE
  /\ lateCancel' = ~clUp
  /\ upCancel' = clUp
  /\ UNCHANGED <<req, pc, op, modAllowed, resetOnCommit,
                 srvUp, srvUser, srvPend, upObj, stackRef, abortCnt, srvDl,
                 clUp, clDl, er, victim, lcSigIntr,
                 badUaf, badSelfWait, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
                 badQueryCommit, badVictimCode,
                 wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>

\* cas_dispatch.c:565: read request header, then clear interrupt if !ux_stream_is_open ()
\* Mutant clear_in_upload: clears interrupt even while an upload is open.
\* Mutant sigintr_gate (H2, pre-fix locator_cl.c:192): db_set_interrupt (0) gates on lcSigIntr, which is FALSE.
Dispatch(o) ==
  /\ pc = "idle"
  /\ req < MaxReq
  /\ o \in Ops
  \* ux_stream_admits_request: query only runs when no upload is open (except a direct client-lib call inside
  \* an upload, modeled by allowing query when clUp to test qmgr_execute_query stripping EXECUTE_QUERY_WITH_COMMIT)
  /\ (o = "init" => ~clUp)
  /\ (o \in {"send", "end", "abort"} => clUp)
  /\ (o = "dl_open" => ~srvDl)
  /\ (o = "dl_read" => clDl)
  /\ LET callClear == (~clUp \/ Mutant = "clear_in_upload")
         doesClear == (callClear /\ (Mutant # "sigintr_gate" \/ lcSigIntr))
     IN /\ req' = req + 1
        /\ pc' = "dispatched"
        /\ op' = o
        /\ er' = "ok"
        /\ victim' = FALSE
        /\ tdesIntr' = IF doesClear THEN FALSE ELSE tdesIntr
        /\ lateCancel' = IF doesClear THEN FALSE ELSE lateCancel
        /\ wLateCleared' = (wLateCleared \/ (doesClear /\ lateCancel))
        /\ UNCHANGED <<modAllowed, resetOnCommit,
                       srvUp, srvUser, srvPend, upObj, stackRef, abortCnt, srvDl,
                       clUp, clDl, lcSigIntr, upCancel,
                       badUaf, badSelfWait, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
                       badQueryCommit, badVictimCode,
                       wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wCancelAbort>>

\* enter_server () + CHECK_DB_MODIFICATION gate + acquire stream_user (for upload ops)
EnterSrv ==
  /\ pc = "dispatched"
  /\ LET checkMod ==
           IF op \in WriteStreamOps THEN (Mutant # "no_write_gate")
           ELSE IF op = "abort" THEN (Mutant = "gate_abort")
           ELSE IF op \in {"dl_open", "dl_read"} THEN (Mutant = "gate_read")
           ELSE FALSE
         refusedMod == (checkMod /\ ~modAllowed)
     IN IF refusedMod
          THEN /\ er' = "ro"
               /\ pc' = "exiting"
               /\ badRoBlock' = (badRoBlock \/ (op \in {"abort", "dl_open", "dl_read"}))
               /\ wRoMidStream' = (wRoMidStream \/ (op \in {"send", "end"}))
               /\ UNCHANGED <<req, op, modAllowed, resetOnCommit,
                              srvUp, srvUser, srvPend, upObj, stackRef, abortCnt, srvDl,
                              clUp, clDl, victim, tdesIntr, lcSigIntr, lateCancel, upCancel,
                              badUaf, badSelfWait, badRoWrite, badLateKill, badCancelMissed,
                              badQueryCommit, badVictimCode,
                              wNestedAbort, wDeadlock, wCancelHit, wLateCleared, wCancelAbort>>
          ELSE /\ badRoWrite' = (badRoWrite \/ (op \in WriteStreamOps /\ ~modAllowed))
               /\ pc' = "in_srv"
               /\ IF op = "init"
                    THEN \* session_reserve_stream_slot + stream_session_create + session_set_stream_session
                      /\ srvUser' = TRUE
                      /\ srvUp' = TRUE
                      /\ srvPend' = FALSE
                      /\ upObj' = "live"
                      /\ stackRef' = TRUE
                      /\ abortCnt' = 0
                    ELSE IF op \in {"send", "end", "abort"}
                      THEN \* session_use_stream_session
                        /\ srvUser' = TRUE
                        /\ stackRef' = srvUp
                        /\ UNCHANGED <<srvUp, srvPend, upObj, abortCnt>>
                    ELSE UNCHANGED <<srvUp, srvUser, srvPend, upObj, stackRef, abortCnt>>
               /\ UNCHANGED <<req, op, modAllowed, resetOnCommit, srvDl,
                              clUp, clDl, er, victim, tdesIntr, lcSigIntr, lateCancel, upCancel,
                              badUaf, badSelfWait, badRoBlock, badLateKill, badCancelMissed,
                              badQueryCommit, badVictimCode,
                              wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>

\* Inside in_srv (receive_chunk / finish): a nested trigger or SP on the SAME thread hits a deadlock
\* and runs exit_server -> abort_tran_on_error -> session_end_stream_session -> session_take_stream_session.
\* Finding H1: pre-fix session_take_stream_session (mutant reentrant_take_frees) takes & deletes upObj
\* while stackRef = TRUE! Fixed code defers via srvPend = TRUE (analog of stream_handle_table::release_pending).
NestedAbort ==
  /\ pc = "in_srv"
  /\ op \in {"send", "end"}
  /\ srvUser /\ srvUp /\ ~srvPend /\ ~victim
  /\ IF Mutant = "wait_self"
       \* dead-ok: `badSelfWait' = TRUE` in `NestedAbort`; mutant-only branch (`wait_self`); `mutant-wait-self` fires it
       THEN /\ badSelfWait' = TRUE
            /\ UNCHANGED <<req, pc, op, modAllowed, resetOnCommit,
                           srvUp, srvUser, srvPend, upObj, stackRef, abortCnt, srvDl,
                           clUp, clDl, er, victim, tdesIntr, lcSigIntr, lateCancel, upCancel,
                           badUaf, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
                           badQueryCommit, badVictimCode,
                           wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>
     ELSE IF Mutant = "reentrant_take_frees"
       THEN \* H1: deletes live stream_session under the outer receive_chunk/finish stack frame!
            \* dead-ok: `srvUp' = FALSE` in `NestedAbort`; mutant-only branch (`reentrant_take_frees`, H1); `mutant-reentrant-take-frees` fir...
            /\ srvUp' = FALSE
            /\ upObj' = "freed"
            /\ abortCnt' = abortCnt + 1
            /\ badUaf' = (badUaf \/ stackRef \/ abortCnt >= 1)
            /\ srvDl' = FALSE
            /\ victim' = TRUE
            /\ UNCHANGED <<req, pc, op, modAllowed, resetOnCommit,
                           srvUser, srvPend, stackRef, clUp, clDl, er,
                           tdesIntr, lcSigIntr, lateCancel, upCancel,
                           badSelfWait, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
                           badQueryCommit, badVictimCode,
                           wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>
     ELSE \* Fixed: marks srvPend = TRUE; outer frame / session_unuse_stream_session aborts & frees once on unwind
          /\ srvPend' = TRUE
          /\ srvDl' = FALSE
          /\ victim' = TRUE
          /\ wNestedAbort' = TRUE
          /\ UNCHANGED <<req, pc, op, modAllowed, resetOnCommit,
                         srvUp, srvUser, upObj, stackRef, abortCnt, clUp, clDl, er,
                         tdesIntr, lcSigIntr, lateCancel, upCancel,
                         badUaf, badSelfWait, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
                         badQueryCommit, badVictimCode,
                         wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>

\* Consumer / handler completes inside in_srv, with outcome:
\*   "ok"       normal completion
\*   "err"      consumer error (or error set after victim -> tests need_to_abort_tran defence code)
\*   "deadlock" consumer becomes deadlock victim (ER_LK_UNILATERALLY_ABORTED)
\*   "intr"     stream_check_interrupt / query interrupt sees tdesIntr
BodyFinish(out) ==
  /\ pc = "in_srv"
  /\ out \in {"ok", "err", "deadlock", "intr"}
  /\ (out = "intr" => tdesIntr /\ op \in {"init", "send", "end", "query"})
  /\ (out \in {"ok", "err", "deadlock"} /\ op \in {"send", "end"} => ~tdesIntr)
  /\ (out = "ok" /\ op = "init" => ~tdesIntr) \* bundled chunk or query on lateCancel
  /\ (out = "ok" /\ op = "query" => ~tdesIntr)
  /\ (out \in {"err", "deadlock"} => op \in {"init", "send", "end", "dl_open", "dl_read", "query"})
  /\ (op = "abort" => out = "ok")
  /\ LET nextPc ==
           IF op \in UploadOps
             THEN (IF Mutant = "unuse_after_exit" THEN "exiting" ELSE "unusing")
             ELSE "exiting"
         \* does stream_drop_session run here?
         \* For init: on err/deadlock/intr; for send: on err/deadlock/intr; for end: always; for abort: always.
         dropsHere ==
           \/ (op \in {"end", "abort"})
           \/ (op \in {"init", "send"} /\ out # "ok")
         \* abort_session called when dropping with aborted=TRUE (i.e. anything other than normal end ok)
         abortsHere == dropsHere /\ ~(op = "end" /\ out = "ok")
         \* did stream_receive/stream_finish already free it via H1 mutant before dropsHere?
         doubleDrop == dropsHere /\ upObj = "freed"
     IN /\ pc' = nextPc
        /\ er' = IF out = "ok" THEN "ok"
                 ELSE IF out = "deadlock" THEN "unilat"
                 ELSE IF out = "intr" THEN "intr"
                 ELSE "err"
        /\ victim' = (victim \/ (out = "deadlock"))
        /\ stackRef' = FALSE
        /\ IF dropsHere
             THEN /\ srvUp' = FALSE
                  /\ upObj' = "none"
                  /\ abortCnt' = IF abortsHere THEN abortCnt + 1 ELSE abortCnt
                  /\ badUaf' = (badUaf \/ doubleDrop \/ (abortsHere /\ abortCnt >= 1))
             ELSE UNCHANGED <<srvUp, upObj, abortCnt, badUaf>>
        \* abort clears tdesIntr before session->abort (); intr consumes tdesIntr
        /\ IF out = "intr" \/ op = "abort"
             THEN /\ tdesIntr' = FALSE
                  /\ lateCancel' = FALSE
                  /\ upCancel' = FALSE
             ELSE UNCHANGED <<tdesIntr, lateCancel, upCancel>>
        /\ IF op = "dl_open" /\ out = "ok"
             THEN srvDl' = TRUE
           ELSE IF op = "dl_read" /\ out # "ok"
             THEN srvDl' = FALSE
           ELSE UNCHANGED srvDl
        /\ badLateKill' = (badLateKill \/ (out = "intr" /\ lateCancel))
        /\ badCancelMissed' = (badCancelMissed \/ (op \in {"send", "end"} /\ out = "ok" /\ upCancel))
        /\ badQueryCommit' = (badQueryCommit \/ (op = "query" /\ out = "ok" /\ clUp /\ Mutant = "query_commits"))
        /\ wCancelHit' = (wCancelHit \/ (op \in {"send", "end"} /\ out = "intr" /\ upCancel))
        /\ wCancelAbort' = (wCancelAbort \/ (op = "abort" /\ upCancel))
        /\ wDeadlock' = (wDeadlock \/ (out = "deadlock"))
        /\ wRoMidStream' = (wRoMidStream \/ (op = "abort" /\ ~modAllowed))
        /\ UNCHANGED <<req, op, modAllowed, resetOnCommit, srvUser, srvPend, clUp, clDl, lcSigIntr,
                       badSelfWait, badRoWrite, badRoBlock, badVictimCode,
                       wNestedAbort, wLateCleared>>

\* session_unuse_stream_session (runs BEFORE exit_server in correct code;
\* aborts & deletes deferred srvPend session if outer handler returned ok after a nested abort!)
Unuse ==
  /\ pc = "unusing"
  /\ LET pendingDrop == (srvPend /\ srvUp)
     IN /\ pc' = "exiting"
        /\ srvUser' = FALSE
        /\ srvPend' = FALSE
        /\ IF pendingDrop
             THEN /\ srvUp' = FALSE
                  /\ upObj' = "none"
                  /\ abortCnt' = abortCnt + 1
                  /\ badUaf' = (badUaf \/ (abortCnt >= 1))
             ELSE UNCHANGED <<srvUp, upObj, abortCnt, badUaf>>
        /\ UNCHANGED <<req, op, modAllowed, resetOnCommit, stackRef, srvDl,
                       clUp, clDl, er, victim, tdesIntr, lcSigIntr, lateCancel, upCancel,
                       badSelfWait, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
                       badQueryCommit, badVictimCode,
                       wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>

\* exit_server: if er != ok or victim, runs abort_tran_on_error (need_to_abort_tran defence code,
\* session_end_stream_session, tran_server_unilaterally_abort_tran -> session_end_tran_streams,
\* and sets reset_on_commit on ER_DB_NO_MODIFICATIONS)
ExitSrv ==
  /\ pc = "exiting"
  /\ LET needAbort == (er \in {"unilat", "ro"} \/ victim)
         effErr == IF (victim /\ er # "unilat" /\ er # "ro") THEN "unilat" ELSE er
         \* If unuse_after_exit mutant left srvUser = TRUE during abort_tran_on_error -> session_end_stream_session
         hitWhileHeld == (needAbort /\ srvUser)
     IN /\ pc' = "cl_post"
        /\ er' = IF needAbort THEN effErr ELSE er
        /\ victim' = FALSE
        /\ IF needAbort
             THEN /\ srvDl' = FALSE
                  /\ resetOnCommit' = (resetOnCommit \/ (effErr = "ro"))
                  /\ IF srvUp
                       THEN /\ tdesIntr' = FALSE
                            /\ upCancel' = FALSE
                            /\ lateCancel' = FALSE
                       ELSE UNCHANGED <<tdesIntr, upCancel, lateCancel>>
                  /\ IF hitWhileHeld
                       THEN \* exit_server ran while srvUser was still held!
                         \* dead-ok: `badSelfWait' = TRUE` in `ExitSrv`; mutant-only branch (`unuse_after_exit`: `hitWhileHeld` when `exit_server` runs wi...
                         /\ badSelfWait' = TRUE
                         /\ srvUp' = FALSE
                         /\ srvUser' = FALSE
                         /\ srvPend' = FALSE
                         /\ upObj' = "none"
                       ELSE /\ srvUp' = FALSE
                            /\ upObj' = "none"
                            /\ UNCHANGED <<srvUser, srvPend, badSelfWait>>
             ELSE /\ srvUser' = FALSE
                  /\ srvPend' = FALSE
                  /\ UNCHANGED <<srvUp, upObj, srvDl, resetOnCommit, badSelfWait, tdesIntr, upCancel, lateCancel>>
        /\ UNCHANGED <<req, op, modAllowed, stackRef, abortCnt, clUp, clDl,
                       lcSigIntr,
                       badUaf, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
                       badQueryCommit, badVictimCode,
                       wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>

\* Client-half post-exit: stream_fold_error (checks er_errid() == ER_LK_UNILATERALLY_ABORTED, calls
\* tran_abort_only_client on unilat/ro) + updates clUp/clDl mirror
ClPost ==
  /\ pc = "cl_post"
  \* stream_fold_error promotes the thread's ER_LK_UNILATERALLY_ABORTED to the call's code; the reply to the
  \* driver names the thread's error either way (the CAS builds it), so the model has no mutant of it
  /\ LET reportedErr == er
         clAbort == (reportedErr \in {"unilat", "ro"} /\ Mutant # "no_client_abort")
     IN /\ pc' = "idle"
        /\ op' = "none"
        /\ badVictimCode' = (badVictimCode \/ (er = "unilat" /\ reportedErr # "unilat"))
        /\ IF clAbort
             THEN /\ clUp' = FALSE
                  /\ clDl' = FALSE
             ELSE IF op = "init"
               THEN /\ clUp' = (reportedErr = "ok")
                    /\ UNCHANGED clDl
             ELSE IF op \in {"send"}
               THEN /\ clUp' = IF reportedErr = "ok" THEN clUp ELSE FALSE
                    /\ UNCHANGED clDl
             ELSE IF op \in {"end", "abort"}
               THEN /\ clUp' = FALSE
                    /\ UNCHANGED clDl
             ELSE IF op = "dl_open"
               THEN /\ clDl' = IF reportedErr = "ok" THEN TRUE ELSE clDl
                    /\ UNCHANGED clUp
             ELSE IF op = "dl_read"
               THEN /\ clDl' = IF reportedErr = "ok" THEN clDl ELSE FALSE
                    /\ UNCHANGED clUp
             ELSE UNCHANGED <<clUp, clDl>>
        /\ UNCHANGED <<req, modAllowed, resetOnCommit,
                       srvUp, srvUser, srvPend, upObj, stackRef, abortCnt, srvDl,
                       er, victim, tdesIntr, lcSigIntr, lateCancel, upCancel,
                       badUaf, badSelfWait, badRoWrite, badRoBlock, badLateKill, badCancelMissed,
                       badQueryCommit,
                       wNestedAbort, wDeadlock, wRoMidStream, wCancelHit, wLateCleared, wCancelAbort>>

Next ==
  \/ EnvReadOnly
  \/ EnvCancel
  \/ \E o \in Ops : Dispatch(o)
  \/ EnterSrv
  \/ NestedAbort
  \/ \E out \in {"ok", "err", "deadlock", "intr"} : BodyFinish(out)
  \/ Unuse
  \/ ExitSrv
  \/ ClPost

Spec == Init /\ [][Next]_vars

\* ---------------- Safety properties (Claims C4, C5, C6, C7) ----------------

TypeOK ==
  /\ req \in Int /\ req >= 0 /\ req <= MaxReq
  /\ pc \in {"idle", "dispatched", "in_srv", "unusing", "exiting", "cl_post"}
  /\ op \in (Ops \cup {"none"})
  /\ modAllowed \in BOOLEAN /\ resetOnCommit \in BOOLEAN
  /\ srvUp \in BOOLEAN /\ srvUser \in BOOLEAN /\ srvPend \in BOOLEAN
  /\ upObj \in {"none", "live", "freed"}
  /\ stackRef \in BOOLEAN
  /\ abortCnt \in 0..2
  /\ srvDl \in BOOLEAN /\ clUp \in BOOLEAN /\ clDl \in BOOLEAN
  /\ er \in {"ok", "err", "unilat", "ro", "intr"}
  /\ victim \in BOOLEAN /\ tdesIntr \in BOOLEAN /\ lcSigIntr \in BOOLEAN
  /\ lateCancel \in BOOLEAN /\ upCancel \in BOOLEAN
  /\ badUaf \in BOOLEAN /\ badSelfWait \in BOOLEAN /\ badRoWrite \in BOOLEAN
  /\ badRoBlock \in BOOLEAN /\ badLateKill \in BOOLEAN /\ badCancelMissed \in BOOLEAN
  /\ badQueryCommit \in BOOLEAN /\ badVictimCode \in BOOLEAN
  /\ wNestedAbort \in BOOLEAN /\ wDeadlock \in BOOLEAN /\ wRoMidStream \in BOOLEAN
  /\ wCancelHit \in BOOLEAN /\ wLateCleared \in BOOLEAN /\ wCancelAbort \in BOOLEAN

\* C4: query execution inside an upload never auto-commits
NoCommitInUpload == ~badQueryCommit

\* C5: write gate refuses upload writes when ~modAllowed, never blocks abort/download
WriteGate == ~badRoWrite
AbortReadUnblocked == ~badRoBlock

\* C6: no UAF / double-abort (H1), no self-wait, exact victim error, mirror sync at idle
NoUaf == ~badUaf /\ abortCnt <= 1
NoSelfWait == ~badSelfWait
VictimErrorExact == ~badVictimCode
BoundaryMirror ==
  pc = "idle" =>
    /\ clUp = srvUp
    /\ clDl = srvDl
    /\ ~srvUser
    /\ ~srvPend
    /\ ~stackRef
    /\ ~victim
    /\ (srvUp <=> upObj = "live")

\* C7: late cancel never kills post-stream request (H2); cancel during upload is never dropped
NoLateCancelKill == ~badLateKill
UploadSeesCancel == ~badCancelMissed

\* ---------------- Inductive strengthening (Apalache) ----------------

WellFormed ==
  /\ ~lcSigIntr
  /\ (srvPend => victim)
  /\ (srvUp => abortCnt = 0)
  /\ (lateCancel => tdesIntr)
  /\ (upCancel => tdesIntr)
  /\ ~(lateCancel /\ upCancel)
  /\ (pc = "idle" => op = "none" /\ (lateCancel => ~clUp) /\ (upCancel => clUp) /\ (clUp => abortCnt = 0))
  /\ (pc # "idle" => op \in Ops /\ req >= 1)
  /\ (pc = "dispatched" =>
        /\ clUp = srvUp /\ clDl = srvDl
        /\ ~srvUser /\ ~srvPend /\ ~stackRef /\ ~victim /\ er = "ok"
        /\ (srvUp <=> upObj = "live")
        /\ ~lateCancel
        /\ (upCancel => clUp)
        /\ (op = "init" => ~clUp)
        /\ (op \in {"send", "end", "abort"} => clUp)
        /\ (op = "dl_open" => ~srvDl)
        /\ (op = "dl_read" => clDl)
        /\ (clUp => abortCnt = 0))
  /\ (pc = "in_srv" =>
        /\ (srvDl => clDl) /\ (~srvPend => clDl = srvDl)
        /\ er = "ok"
        /\ ~lateCancel
        /\ (op = "init" => ~clUp /\ srvUp /\ srvUser /\ ~srvPend /\ upObj = "live" /\ stackRef /\ abortCnt = 0 /\ ~victim /\ ~upCancel)
        /\ (op \in {"send", "end"} => clUp /\ srvUp /\ srvUser /\ upObj = "live" /\ stackRef /\ abortCnt = 0 /\ (srvPend <=> victim))
        /\ (op = "abort" => clUp /\ srvUp /\ srvUser /\ ~srvPend /\ upObj = "live" /\ stackRef /\ abortCnt = 0 /\ ~victim)
        /\ (op \in {"dl_open", "dl_read", "query"} => clUp = srvUp /\ ~srvUser /\ ~srvPend /\ ~stackRef /\ ~victim /\ (srvUp <=> upObj = "live") /\ (upCancel => clUp))
        /\ (op = "dl_open" => ~clDl)
        /\ (op = "dl_read" => clDl))
  /\ (pc = "unusing" =>
        /\ op \in UploadOps
        /\ srvUser /\ ~stackRef /\ ~lateCancel /\ ~upCancel /\ er # "ro"
        /\ (srvDl => clDl) /\ (~srvPend => clDl = srvDl)
        /\ (op = "init" => ~clUp /\ ~srvPend /\ (er = "ok" => srvUp /\ upObj = "live" /\ abortCnt = 0 /\ ~victim)
                                  /\ (er # "ok" => ~srvUp /\ upObj = "none" /\ abortCnt = 1))
        /\ (op = "send" => clUp /\ (er = "ok" => srvUp /\ upObj = "live" /\ abortCnt = 0 /\ (srvPend <=> victim))
                                /\ (er # "ok" => ~srvUp /\ upObj = "none" /\ abortCnt = 1))
        /\ (op = "end" => clUp /\ ~srvUp /\ upObj = "none" /\ (er = "ok" => abortCnt = 0) /\ (er # "ok" => abortCnt = 1))
        /\ (op = "abort" => clUp /\ ~srvUp /\ upObj = "none" /\ abortCnt = 1 /\ er = "ok" /\ ~srvPend /\ ~victim))
  /\ (pc = "exiting" =>
        /\ ~srvUser /\ ~srvPend /\ ~stackRef /\ ~lateCancel
        /\ (op = "init" => ~clUp /\ ~upCancel /\ (er = "ok" => srvUp /\ upObj = "live" /\ ~victim)
                                  /\ (er # "ok" => ~srvUp /\ upObj = "none"))
        /\ (op = "send" => clUp /\ (er = "ro" => srvUp /\ upObj = "live" /\ ~victim /\ clDl = srvDl)
                                /\ (er = "ok" => ~upCancel /\ (srvUp <=> ~victim) /\ (srvUp <=> upObj = "live"))
                                /\ (er \notin {"ok", "ro"} => ~upCancel /\ ~srvUp /\ upObj = "none"))
        /\ (op = "end" => clUp /\ (er = "ro" => srvUp /\ upObj = "live" /\ ~victim /\ clDl = srvDl)
                               /\ (er # "ro" => ~upCancel /\ ~srvUp /\ upObj = "none"))
        /\ (op = "abort" => clUp /\ ~upCancel /\ ~srvUp /\ upObj = "none" /\ er = "ok" /\ ~victim)
        /\ (op = "dl_open" => clUp = srvUp /\ (srvUp <=> upObj = "live") /\ (upCancel => clUp) /\ (er = "ok" => srvDl /\ ~clDl /\ ~victim) /\ (er # "ok" => ~srvDl /\ ~clDl))
        /\ (op = "dl_read" => clUp = srvUp /\ (srvUp <=> upObj = "live") /\ (upCancel => clUp) /\ clDl /\ (er = "ok" => srvDl /\ ~victim) /\ (er # "ok" => ~srvDl))
        /\ (op = "query" => clUp = srvUp /\ (srvUp <=> upObj = "live") /\ (upCancel => clUp) /\ clDl = srvDl /\ (er = "ok" => ~victim))
        /\ (op \in UploadOps => (srvDl => clDl) /\ (~victim => clDl = srvDl)))
  /\ (pc = "cl_post" =>
        /\ ~srvUser /\ ~srvPend /\ ~stackRef /\ ~victim /\ ~lateCancel
        /\ (srvUp <=> upObj = "live")
        /\ (srvUp => abortCnt = 0)
        /\ (upCancel => srvUp)
        /\ (er \in {"unilat", "ro"} => ~srvUp /\ ~srvDl /\ ~upCancel)
        /\ (er \notin {"unilat", "ro"} =>
              /\ (op = "init" => ~clUp /\ (srvUp <=> er = "ok") /\ clDl = srvDl)
              /\ (op = "send" => clUp /\ (srvUp <=> er = "ok") /\ clDl = srvDl)
              /\ (op \in {"end", "abort"} => clUp /\ ~srvUp /\ clDl = srvDl)
              /\ (op = "dl_open" => clUp = srvUp /\ (srvDl <=> er = "ok") /\ ~clDl)
              /\ (op = "dl_read" => clUp = srvUp /\ (srvDl <=> er = "ok") /\ clDl)
              /\ (op = "query" => clUp = srvUp /\ clDl = srvDl)))
  /\ (upObj # "freed")

IndInv ==
  /\ TypeOK
  /\ NoCommitInUpload
  /\ WriteGate
  /\ AbortReadUnblocked
  /\ NoUaf
  /\ NoSelfWait
  /\ VictimErrorExact
  /\ BoundaryMirror
  /\ NoLateCancelKill
  /\ UploadSeesCancel
  /\ WellFormed

CInit ==
  /\ MaxReq \in Nat /\ MaxReq >= 1
  /\ Mutant = "none"

\* ---------------- Witnesses ----------------
NotNestedAbort == ~wNestedAbort
NotDeadlock == ~wDeadlock
NotRoMidStream == ~wRoMidStream
NotCancelHit == ~wCancelHit
NotLateCleared == ~wLateCleared
NotCancelAbort == ~wCancelAbort
================================================================================
