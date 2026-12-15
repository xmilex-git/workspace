---------------------------- MODULE StreamOwnership ----------------------------
(* CBRD-27430 stream (#646): multi-session ownership of client-half stream state,
   download handles, deferred auto-commit/status restoration, and B1b AutoSession
   yield/resume across connections.

   Relationship to B1b AutoSession (docs/tla/CBRD-27430-B1b/AutoSession.tla):
   AutoSession claim C6 permits a KEEP_CONNECTION=AUTO session to yield only when
   nothing of the connection outlives a detach (out of transaction, no holdable
   cursor, no XA prepare, no method/SP callback state). This model strengthens C6's
   clean predicate with "no open upload, no open download handle, no result set tied
   to the transaction" (driver_session.cpp) and verifies that a resumed connection
   on a fresh client_id and trid finds a clean server stream slot and open handle
   table, while two concurrent folded sessions isolate their client stream state in
   client_session_context (never process globals) and free heap buffers in
   csc_teardown (stream_from_final).

   Constants:
     NS       session slots (1..NS)
     NH       download handle ids (1..NH)
     MaxConn  max connection generations per session slot (unbounded Nat in Apalache)
     MaxTr    max transactions per session slot (unbounded Nat in Apalache)
     Mutant   "none" | "shared_cl_state" | "yield_with_upload" | "yield_with_download"
              | "yield_with_tied_res" | "no_end_client_on_yield" | "no_end_tran_handles"
              | "no_teardown_free" | "restore_with_dl"
              | "no_status_restore" *)
EXTENDS Integers, FiniteSets

CONSTANTS NS, NH, MaxConn, MaxTr, Mutant

\* apalache-type: NS Int
\* apalache-type: NH Int
\* apalache-type: MaxConn Int
\* apalache-type: MaxTr Int
\* apalache-type: Mutant Str
\* apalache-type: st Int -> Str
\* apalache-type: cid Int -> Int
\* apalache-type: cgen Int -> Int
\* apalache-type: trid Int -> Int
\* apalache-type: inTran Int -> Bool
\* apalache-type: tiedRes Int -> Bool
\* apalache-type: srvUp Int -> Bool
\* apalache-type: srvUpCid Int -> Int
\* apalache-type: srvUpTrid Int -> Int
\* apalache-type: srvUow Int -> Bool
\* apalache-type: clUp Int -> Bool
\* apalache-type: clDl Int -> Set(Int)
\* apalache-type: clDlBuf Int -> Bool
\* apalache-type: casDefAC Int -> Bool
\* apalache-type: casRelAC Int -> Bool
\* apalache-type: casBeforeUp Int -> Str
\* apalache-type: hSess Int -> Int
\* apalache-type: hCid Int -> Int
\* apalache-type: hTrid Int -> Int
\* apalache-type: hTblClosed Int -> Bool
\* apalache-type: badYield Bool
\* apalache-type: badResume Bool
\* apalache-type: badHandle Bool
\* apalache-type: badCommit Bool
\* apalache-type: badLeak Bool
\* apalache-type: badStranded Bool
\* apalache-type: badCross Bool
\* apalache-type: wResumedStream Bool
\* apalache-type: wExpiredFreed Bool
\* apalache-type: wRelDeferred Bool
\* apalache-type: wGaveUpOut Bool

VARIABLES st, cid, cgen, trid, inTran, tiedRes,
          srvUp, srvUpCid, srvUpTrid, srvUow,
          clUp, clDl, clDlBuf,
          casDefAC, casRelAC, casBeforeUp,
          hSess, hCid, hTrid, hTblClosed,
          badYield, badResume, badHandle, badCommit, badLeak, badStranded, badCross,
          wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut

vars == <<st, cid, cgen, trid, inTran, tiedRes,
          srvUp, srvUpCid, srvUpTrid, srvUow,
          clUp, clDl, clDlBuf,
          casDefAC, casRelAC, casBeforeUp,
          hSess, hCid, hTrid, hTblClosed,
          badYield, badResume, badHandle, badCommit, badLeak, badStranded, badCross,
          wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

S == 1..NS
H == 1..NH

\* Which client_session_context slot session s reads/writes for client stream state.
\* Mutant shared_cl_state: static CUB_THREAD_LOCAL (empty under SERVER_MODE) = one global for all sessions.
C(s) == IF Mutant = "shared_cl_state" THEN 1 ELSE s

\* Handles in server stream_handle_table belonging to session s
SrvHandlesOf(s) == {h \in H : hSess[h] = s}

\* Handles in server stream_handle_table belonging to (s, trid[s])
SrvTranHandles(s) == {h \in H : hSess[h] = s /\ hTrid[h] = trid[s]}

\* Handles closed by session_end_tran_streams for (s, t)
CloseTranH(s, t) ==
  IF Mutant = "no_end_tran_handles"
    THEN [h \in H |-> hSess[h]]
    ELSE [h \in H |-> IF hSess[h] = s /\ hTrid[h] = t THEN 0 ELSE hSess[h]]

CloseTranCid(s, t) ==
  IF Mutant = "no_end_tran_handles"
    THEN [h \in H |-> hCid[h]]
    ELSE [h \in H |-> IF hSess[h] = s /\ hTrid[h] = t THEN 0 ELSE hCid[h]]

CloseTranTrid(s, t) ==
  IF Mutant = "no_end_tran_handles"
    THEN [h \in H |-> hTrid[h]]
    ELSE [h \in H |-> IF hSess[h] = s /\ hTrid[h] = t THEN 0 ELSE hTrid[h]]

\* Handles closed by session_destroy_attached_sessions(ALL) at session_state_uninit
CloseSessH(s) == [h \in H |-> IF hSess[h] = s THEN 0 ELSE hSess[h]]
CloseSessCid(s) == [h \in H |-> IF hSess[h] = s THEN 0 ELSE hCid[h]]
CloseSessTrid(s) == [h \in H |-> IF hSess[h] = s THEN 0 ELSE hTrid[h]]

\* Handles closed by session_destroy_attached_sessions(client_id) on connection close
CloseClientH(s, c) == [h \in H |-> IF hSess[h] = s /\ hCid[h] = c THEN 0 ELSE hSess[h]]
CloseClientCid(s, c) == [h \in H |-> IF hSess[h] = s /\ hCid[h] = c THEN 0 ELSE hCid[h]]
CloseClientTrid(s, c) == [h \in H |-> IF hSess[h] = s /\ hCid[h] = c THEN 0 ELSE hTrid[h]]

Init ==
  /\ st = [s \in S |-> "free"]
  /\ cid = [s \in S |-> 0]
  /\ cgen = [s \in S |-> 0]
  /\ trid = [s \in S |-> 0]
  /\ inTran = [s \in S |-> FALSE]
  /\ tiedRes = [s \in S |-> FALSE]
  /\ srvUp = [s \in S |-> FALSE]
  /\ srvUpCid = [s \in S |-> 0]
  /\ srvUpTrid = [s \in S |-> 0]
  /\ srvUow = [s \in S |-> FALSE]
  /\ clUp = [s \in S |-> FALSE]
  /\ clDl = [s \in S |-> {}]
  /\ clDlBuf = [s \in S |-> FALSE]
  /\ casDefAC = [s \in S |-> FALSE]
  /\ casRelAC = [s \in S |-> FALSE]
  /\ casBeforeUp = [s \in S |-> "none"]
  /\ hSess = [h \in H |-> 0]
  /\ hCid = [h \in H |-> 0]
  /\ hTrid = [h \in H |-> 0]
  /\ hTblClosed = [s \in S |-> FALSE]
  /\ badYield = FALSE
  /\ badResume = FALSE
  /\ badHandle = FALSE
  /\ badCommit = FALSE
  /\ badLeak = FALSE
  /\ badStranded = FALSE
  /\ badCross = FALSE
  /\ wResumedStream = FALSE
  /\ wExpiredFreed = FALSE
  /\ wRelDeferred = FALSE
  /\ wGaveUpOut = FALSE

\* driver_session_run: new folded connection boots a new session + fresh client_id + session_state_init (reopen)
\* Sessions are symmetric before first start, so start the least unused slot first.
Begin(s) ==
  /\ st[s] = "free"
  /\ cgen[s] < MaxConn
  /\ trid[s] < MaxTr
  /\ (cgen[s] = 0 => \A t \in S : t < s => cgen[t] > 0)
  /\ st' = [st EXCEPT ![s] = "run"]
  /\ cgen' = [cgen EXCEPT ![s] = cgen[s] + 1]
  /\ cid' = [cid EXCEPT ![s] = cgen[s] + 1]
  /\ trid' = [trid EXCEPT ![s] = trid[s] + 1]
  /\ inTran' = [inTran EXCEPT ![s] = FALSE]
  /\ tiedRes' = [tiedRes EXCEPT ![s] = FALSE]
  /\ hTblClosed' = [hTblClosed EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<srvUp, srvUpCid, srvUpTrid, srvUow, clUp, clDl, clDlBuf,
                 casDefAC, casRelAC, casBeforeUp, hSess, hCid, hTrid,
                 badYield, badResume, badHandle, badCommit, badLeak, badStranded, badCross,
                 wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* ux_stream_init -> stream_from_init -> xstream_from_init (non-FINAL upload open)
UploadOpen(s, uow, ac) ==
  /\ st[s] = "run"
  /\ ~clUp[C(s)]
  /\ IF srvUp[s]
       THEN \* session_refuse_taken_stream_slot: another connection's upload slot survived into this connection
         \* dead-ok: `badResume'` in `UploadOpen` (`IF srvUp[s]`); mutant-only branch (`no_end_client_on_yield` / `shared_cl_state`): unde...
         /\ badResume' = (badResume \/ (srvUpCid[s] # cid[s]))
         /\ UNCHANGED <<st, cid, cgen, trid, inTran, tiedRes,
                        srvUp, srvUpCid, srvUpTrid, srvUow, clUp, clDl, clDlBuf,
                        casDefAC, casRelAC, casBeforeUp, hSess, hCid, hTrid, hTblClosed,
                        badYield, badHandle, badCommit, badLeak, badStranded, badCross,
                        wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>
       ELSE
         /\ srvUp' = [srvUp EXCEPT ![s] = TRUE]
         /\ srvUpCid' = [srvUpCid EXCEPT ![s] = cid[s]]
         /\ srvUpTrid' = [srvUpTrid EXCEPT ![s] = trid[s]]
         /\ srvUow' = [srvUow EXCEPT ![s] = uow]
         /\ clUp' = [clUp EXCEPT ![C(s)] = TRUE]
         /\ inTran' = [inTran EXCEPT ![s] = TRUE]
         /\ casDefAC' = [casDefAC EXCEPT ![s] = (uow /\ ac)]
         /\ casBeforeUp' = [casBeforeUp EXCEPT ![s] =
              IF uow THEN "none" ELSE (IF inTran[s] THEN "in" ELSE "out")]
         /\ badCross' = (badCross \/ (C(s) # s))
         /\ UNCHANGED <<st, cid, cgen, trid, tiedRes, clDl, clDlBuf, casRelAC,
                        hSess, hCid, hTrid, hTblClosed,
                        badYield, badResume, badHandle, badCommit, badLeak, badStranded,
                        wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* ux_stream_end (ok=TRUE) or ux_stream_abort / failed send_data (ok=FALSE)
UploadEnd(s, ok) ==
  /\ st[s] = "run"
  /\ clUp[C(s)]
  /\ LET hasTie == (clDl[C(s)] # {} \/ tiedRes[s])
         autoEnd == IF ok
                      THEN casDefAC[s]
                      ELSE (casDefAC[s] \/ (casRelAC[s] /\ ~hasTie))
         canRestore == (~ok /\ casBeforeUp[s] = "out")
         doRestore == IF Mutant = "no_status_restore" THEN FALSE
                      ELSE IF Mutant = "restore_with_dl" THEN canRestore
                      ELSE (canRestore /\ ~hasTie)
         nextInTran == IF autoEnd THEN FALSE ELSE ~doRestore
     IN /\ (autoEnd => trid[s] < MaxTr)
        /\ badCross' = (badCross \/ (C(s) # s))
        /\ srvUp' = [srvUp EXCEPT ![s] = FALSE]
        /\ srvUpCid' = [srvUpCid EXCEPT ![s] = 0]
        /\ srvUpTrid' = [srvUpTrid EXCEPT ![s] = 0]
        /\ srvUow' = [srvUow EXCEPT ![s] = FALSE]
        /\ clUp' = [clUp EXCEPT ![C(s)] = FALSE]
        /\ casDefAC' = [casDefAC EXCEPT ![s] = FALSE]
        /\ casRelAC' = [casRelAC EXCEPT ![s] = FALSE]
        /\ casBeforeUp' = [casBeforeUp EXCEPT ![s] = "none"]
        /\ inTran' = [inTran EXCEPT ![s] = nextInTran]
        /\ IF autoEnd
             THEN /\ trid' = [trid EXCEPT ![s] = trid[s] + 1]
                  /\ tiedRes' = [tiedRes EXCEPT ![s] = FALSE]
                  /\ clDl' = [clDl EXCEPT ![C(s)] = {}]
                  /\ hSess' = CloseTranH(s, trid[s])
                  /\ hCid' = CloseTranCid(s, trid[s])
                  /\ hTrid' = CloseTranTrid(s, trid[s])
             ELSE UNCHANGED <<trid, tiedRes, clDl, hSess, hCid, hTrid>>
        /\ badStranded' = (badStranded
                           \/ (~ok /\ ~autoEnd /\ casBeforeUp[s] = "out" /\ ~hasTie /\ nextInTran)
                           \/ (~autoEnd /\ hasTie /\ ~nextInTran))
        /\ wResumedStream' = (wResumedStream \/ (ok /\ cid[s] > 1))
        /\ wRelDeferred' = (wRelDeferred \/ (~ok /\ casRelAC[s] /\ ~hasTie))
        /\ wGaveUpOut' = (wGaveUpOut \/ (~ok /\ ~autoEnd /\ casBeforeUp[s] = "out" /\ ~hasTie /\ ~nextInTran))
        /\ UNCHANGED <<st, cid, cgen, clDlBuf, hTblClosed,
                       badYield, badResume, badHandle, badCommit, badLeak, wExpiredFreed>>

\* ux_stream_read_open -> stream_from_read_open -> xstream_read_open (issues handle h)
\* Handle ids are interchangeable, so pick the least free id.
DownloadOpen(s, h) ==
  /\ st[s] = "run"
  /\ hSess[h] = 0
  /\ \A h2 \in H : h2 < h => hSess[h2] # 0
  /\ ~hTblClosed[s]
  /\ hSess' = [hSess EXCEPT ![h] = s]
  /\ hCid' = [hCid EXCEPT ![h] = cid[s]]
  /\ hTrid' = [hTrid EXCEPT ![h] = trid[s]]
  /\ clDl' = [clDl EXCEPT ![C(s)] = clDl[C(s)] \cup {h}]
  /\ clDlBuf' = [clDlBuf EXCEPT ![C(s)] = TRUE]
  /\ inTran' = [inTran EXCEPT ![s] = TRUE]
  \* ux_stream_read_open (cas_execute.c:11657): a download opened beside an upload keeps the connection
  \* IN_TRAN even on give-up. Mutant restore_with_dl removes both this protection and ux_stream_status_to_restore's
  \* download check (cas_execute.c:11279; P74).
  /\ casBeforeUp' = [casBeforeUp EXCEPT ![s] =
       IF casBeforeUp[s] # "none" /\ Mutant # "restore_with_dl" THEN "in" ELSE casBeforeUp[s]]
  /\ badCross' = (badCross \/ (C(s) # s))
  /\ UNCHANGED <<st, cid, cgen, trid, tiedRes, srvUp, srvUpCid, srvUpTrid, srvUow,
                 clUp, casDefAC, casRelAC, hTblClosed,
                 badYield, badResume, badHandle, badCommit, badLeak, badStranded,
                 wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* ux_stream_read (with rel=FALSE: keep handle; rel=TRUE: EOF+RELEASE_AT_EOF or read error)
\* or ux_stream_release (rel=TRUE).
DownloadReadOrRelease(s, h, ac, rel) ==
  /\ st[s] = "run"
  /\ h \in clDl[C(s)]
  /\ LET resolved == (hSess[h] = s /\ hTrid[h] = trid[s])
         badRes == (hSess[h] # s \/ hTrid[h] # trid[s])
         remDl == (clDl[C(s)] \ {h}) # {}
         canCommit == (rel /\ ac /\ ~remDl /\ ~tiedRes[s] /\ ~clUp[C(s)])
         deferRel == (rel /\ ac /\ ~remDl /\ ~tiedRes[s] /\ clUp[C(s)])
     IN /\ (canCommit => trid[s] < MaxTr)
        /\ badCross' = (badCross \/ (C(s) # s))
        /\ badHandle' = (badHandle \/ (resolved /\ badRes))
        /\ IF rel
             THEN /\ clDl' = [clDl EXCEPT ![C(s)] = IF canCommit THEN {} ELSE clDl[C(s)] \ {h}]
                  /\ IF canCommit
                       THEN /\ trid' = [trid EXCEPT ![s] = trid[s] + 1]
                            /\ inTran' = [inTran EXCEPT ![s] = FALSE]
                            /\ tiedRes' = [tiedRes EXCEPT ![s] = FALSE]
                            \* the release closes its own handle (xstream_release) before the commit closes
                            \* what else the transaction holds
                            /\ hSess' = [CloseTranH(s, trid[s]) EXCEPT ![h] = IF resolved THEN 0 ELSE @]
                            /\ hCid' = [CloseTranCid(s, trid[s]) EXCEPT ![h] = IF resolved THEN 0 ELSE @]
                            /\ hTrid' = [CloseTranTrid(s, trid[s]) EXCEPT ![h] = IF resolved THEN 0 ELSE @]
                            /\ UNCHANGED casRelAC
                       ELSE /\ IF resolved
                                 THEN /\ hSess' = [hSess EXCEPT ![h] = 0]
                                      /\ hCid' = [hCid EXCEPT ![h] = 0]
                                      /\ hTrid' = [hTrid EXCEPT ![h] = 0]
                                 \* dead-ok: `UNCHANGED <<hSess, hCid, hTrid>>` in `DownloadReadOrRelease` (`~resolved`); mutant-only branch (`shared_cl_state`):...
                                 ELSE UNCHANGED <<hSess, hCid, hTrid>>
                            /\ casRelAC' = [casRelAC EXCEPT ![s] = IF deferRel THEN TRUE ELSE casRelAC[s]]
                            /\ UNCHANGED <<trid, inTran, tiedRes>>
             ELSE UNCHANGED <<trid, inTran, tiedRes, clDl, casRelAC, hSess, hCid, hTrid>>
        /\ wResumedStream' = (wResumedStream \/ (rel /\ cid[s] > 1))
        /\ UNCHANGED <<st, cid, cgen, srvUp, srvUpCid, srvUpTrid, srvUow,
                       clUp, clDlBuf, casDefAC, casBeforeUp, hTblClosed,
                       badYield, badResume, badCommit, badLeak, badStranded,
                       wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* Non-holdable result set opened or closed on connection s (hm_has_result_tied_to_tran)
TiedResult(s, on) ==
  /\ st[s] = "run"
  /\ ~clUp[C(s)]
  /\ tiedRes[s] # on
  /\ tiedRes' = [tiedRes EXCEPT ![s] = on]
  /\ inTran' = [inTran EXCEPT ![s] = IF on THEN TRUE ELSE inTran[s]]
  /\ UNCHANGED <<st, cid, cgen, trid, srvUp, srvUpCid, srvUpTrid, srvUow,
                 clUp, clDl, clDlBuf, casDefAC, casRelAC, casBeforeUp,
                 hSess, hCid, hTrid, hTblClosed,
                 badYield, badResume, badHandle, badCommit, badLeak, badStranded, badCross,
                 wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* Explicit COMMIT: refused if an upload is open; otherwise ends tran and releases its download handles
Commit(s) ==
  /\ st[s] = "run"
  /\ inTran[s]
  /\ trid[s] < MaxTr
  /\ ~clUp[C(s)]
  /\ badCommit' = (badCommit \/ clUp[C(s)] \/ srvUp[s])
  /\ trid' = [trid EXCEPT ![s] = trid[s] + 1]
  /\ inTran' = [inTran EXCEPT ![s] = FALSE]
  /\ tiedRes' = [tiedRes EXCEPT ![s] = FALSE]
  /\ clDl' = [clDl EXCEPT ![C(s)] = {}]
  /\ hSess' = CloseTranH(s, trid[s])
  /\ hCid' = CloseTranCid(s, trid[s])
  /\ hTrid' = CloseTranTrid(s, trid[s])
  /\ UNCHANGED <<st, cid, cgen, srvUp, srvUpCid, srvUpTrid, srvUow,
                 clUp, clDlBuf, casDefAC, casRelAC, casBeforeUp, hTblClosed,
                 badYield, badResume, badHandle, badLeak, badStranded, badCross,
                 wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* Explicit ROLLBACK (or COMMIT inside an upload converted to rollback by ux_end_tran):
\* ends upload, ends tran, closes server handles, runs ux_stream_reset ()
Rollback(s) ==
  /\ st[s] = "run"
  /\ (inTran[s] \/ clUp[C(s)] \/ clDl[C(s)] # {})
  /\ trid[s] < MaxTr
  /\ trid' = [trid EXCEPT ![s] = trid[s] + 1]
  /\ inTran' = [inTran EXCEPT ![s] = FALSE]
  /\ tiedRes' = [tiedRes EXCEPT ![s] = FALSE]
  /\ srvUp' = [srvUp EXCEPT ![s] = FALSE]
  /\ srvUpCid' = [srvUpCid EXCEPT ![s] = 0]
  /\ srvUpTrid' = [srvUpTrid EXCEPT ![s] = 0]
  /\ srvUow' = [srvUow EXCEPT ![s] = FALSE]
  /\ clUp' = [clUp EXCEPT ![C(s)] = FALSE]
  /\ clDl' = [clDl EXCEPT ![C(s)] = {}]
  /\ casDefAC' = [casDefAC EXCEPT ![s] = FALSE]
  /\ casRelAC' = [casRelAC EXCEPT ![s] = FALSE]
  /\ casBeforeUp' = [casBeforeUp EXCEPT ![s] = "none"]
  /\ hSess' = CloseTranH(s, trid[s])
  /\ hCid' = CloseTranCid(s, trid[s])
  /\ hTrid' = CloseTranTrid(s, trid[s])
  /\ UNCHANGED <<st, cid, cgen, clDlBuf, hTblClosed,
                 badYield, badResume, badHandle, badCommit, badLeak, badStranded, badCross,
                 wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* B1b AutoSession yield: driver_session.cpp:480 clean check + keep_session(true) + end_client cleanup
Yield(s) ==
  /\ st[s] = "run"
  /\ IF Mutant = "yield_with_upload"
       THEN clDl[C(s)] = {} /\ ~tiedRes[s]
     ELSE IF Mutant = "yield_with_download"
       THEN ~clUp[C(s)] /\ ~tiedRes[s]
     ELSE IF Mutant = "yield_with_tied_res"
       THEN ~clUp[C(s)] /\ clDl[C(s)] = {}
     ELSE IF Mutant = "no_end_client_on_yield"
       THEN clDl[C(s)] = {} /\ ~tiedRes[s]
     ELSE (~inTran[s] /\ ~clUp[C(s)] /\ clDl[C(s)] = {} /\ ~tiedRes[s])
  /\ LET dirty == (inTran[s] \/ clUp[C(s)] \/ clDl[C(s)] # {} \/ tiedRes[s]
                   \/ srvUp[s] \/ SrvHandlesOf(s) # {})
         dropClient == (Mutant # "no_end_client_on_yield")
     IN /\ badYield' = (badYield \/ dirty)
        /\ st' = [st EXCEPT ![s] = "kept"]
        /\ cid' = [cid EXCEPT ![s] = 0]
        /\ inTran' = [inTran EXCEPT ![s] = FALSE]
        /\ tiedRes' = [tiedRes EXCEPT ![s] = FALSE]
        /\ casDefAC' = [casDefAC EXCEPT ![s] = FALSE]
        /\ casRelAC' = [casRelAC EXCEPT ![s] = FALSE]
        /\ casBeforeUp' = [casBeforeUp EXCEPT ![s] = "none"]
        \* on yield with mutant no_end_client_on_yield, client flag was cleared by disconnect/new thread
        \* while server slot still holds old client_id
        /\ IF dropClient
             THEN /\ srvUp' = [srvUp EXCEPT ![s] = FALSE]
                  /\ srvUpCid' = [srvUpCid EXCEPT ![s] = 0]
                  /\ srvUpTrid' = [srvUpTrid EXCEPT ![s] = 0]
                  /\ srvUow' = [srvUow EXCEPT ![s] = FALSE]
                  /\ hSess' = CloseClientH(s, cid[s])
                  /\ hCid' = CloseClientCid(s, cid[s])
                  /\ hTrid' = CloseClientTrid(s, cid[s])
                  /\ clUp' = [clUp EXCEPT ![C(s)] = FALSE]
                  /\ clDl' = [clDl EXCEPT ![C(s)] = {}]
             \* dead-ok: `clUp'` in `Yield` (`~dropClient`); mutant-only branch (`no_end_client_on_yield`); `mutant-no-end-client-yield` fires it
             ELSE /\ clUp' = [clUp EXCEPT ![C(s)] = FALSE]
                  /\ clDl' = [clDl EXCEPT ![C(s)] = {}]
                  /\ UNCHANGED <<srvUp, srvUpCid, srvUpTrid, srvUow, hSess, hCid, hTrid>>
        /\ UNCHANGED <<cgen, trid, clDlBuf, hTblClosed,
                       badResume, badHandle, badCommit, badLeak, badStranded, badCross,
                       wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* B1b AutoSession resume: new connection with fresh client_id and trid claims kept session
Resume(s) ==
  /\ st[s] = "kept"
  /\ cgen[s] < MaxConn
  /\ trid[s] < MaxTr
  /\ st' = [st EXCEPT ![s] = "run"]
  /\ cgen' = [cgen EXCEPT ![s] = cgen[s] + 1]
  /\ cid' = [cid EXCEPT ![s] = cgen[s] + 1]
  /\ trid' = [trid EXCEPT ![s] = trid[s] + 1]
  /\ inTran' = [inTran EXCEPT ![s] = FALSE]
  /\ tiedRes' = [tiedRes EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<srvUp, srvUpCid, srvUpTrid, srvUow, clUp, clDl, clDlBuf,
                 casDefAC, casRelAC, casBeforeUp, hSess, hCid, hTrid, hTblClosed,
                 badYield, badResume, badHandle, badCommit, badLeak, badStranded, badCross,
                 wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* Non-yield disconnect: driver_session_run retire (!yielded) -> rollback + session_state_uninit + csc_teardown
Disconnect(s) ==
  /\ st[s] = "run"
  /\ LET nextBuf == IF Mutant = "no_teardown_free" THEN clDlBuf[C(s)] ELSE FALSE
         nextHSess == CloseSessH(s)
     IN /\ st' = [st EXCEPT ![s] = "free"]
        /\ cid' = [cid EXCEPT ![s] = 0]
        /\ inTran' = [inTran EXCEPT ![s] = FALSE]
        /\ tiedRes' = [tiedRes EXCEPT ![s] = FALSE]
        /\ srvUp' = [srvUp EXCEPT ![s] = FALSE]
        /\ srvUpCid' = [srvUpCid EXCEPT ![s] = 0]
        /\ srvUpTrid' = [srvUpTrid EXCEPT ![s] = 0]
        /\ srvUow' = [srvUow EXCEPT ![s] = FALSE]
        /\ clUp' = [clUp EXCEPT ![C(s)] = FALSE]
        /\ clDl' = [clDl EXCEPT ![C(s)] = {}]
        /\ clDlBuf' = [clDlBuf EXCEPT ![C(s)] = nextBuf]
        /\ casDefAC' = [casDefAC EXCEPT ![s] = FALSE]
        /\ casRelAC' = [casRelAC EXCEPT ![s] = FALSE]
        /\ casBeforeUp' = [casBeforeUp EXCEPT ![s] = "none"]
        /\ hSess' = nextHSess
        /\ hCid' = CloseSessCid(s)
        /\ hTrid' = CloseSessTrid(s)
        /\ hTblClosed' = [hTblClosed EXCEPT ![s] = TRUE]
        /\ badLeak' = (badLeak \/ nextBuf \/ (\E h \in H : nextHSess[h] = s))
        /\ UNCHANGED <<cgen, trid, badYield, badResume, badHandle, badCommit, badStranded, badCross,
                       wResumedStream, wExpiredFreed, wRelDeferred, wGaveUpOut>>

\* Expiry daemon: session_remove_expired_sessions -> session_state_uninit -> csc_teardown (stream_from_final)
Expire(s) ==
  /\ st[s] = "kept"
  /\ LET nextBuf == IF Mutant = "no_teardown_free" THEN clDlBuf[C(s)] ELSE FALSE
         nextHSess == CloseSessH(s)
     IN /\ st' = [st EXCEPT ![s] = "free"]
        /\ srvUp' = [srvUp EXCEPT ![s] = FALSE]
        /\ srvUpCid' = [srvUpCid EXCEPT ![s] = 0]
        /\ srvUpTrid' = [srvUpTrid EXCEPT ![s] = 0]
        /\ srvUow' = [srvUow EXCEPT ![s] = FALSE]
        /\ clUp' = [clUp EXCEPT ![C(s)] = FALSE]
        /\ clDl' = [clDl EXCEPT ![C(s)] = {}]
        /\ clDlBuf' = [clDlBuf EXCEPT ![C(s)] = nextBuf]
        /\ hSess' = nextHSess
        /\ hCid' = CloseSessCid(s)
        /\ hTrid' = CloseSessTrid(s)
        /\ hTblClosed' = [hTblClosed EXCEPT ![s] = TRUE]
        /\ badLeak' = (badLeak \/ nextBuf \/ (\E h \in H : nextHSess[h] = s))
        /\ wExpiredFreed' = (wExpiredFreed \/ (clDlBuf[C(s)] /\ ~nextBuf))
        /\ UNCHANGED <<cid, cgen, trid, inTran, tiedRes, casDefAC, casRelAC, casBeforeUp,
                       badYield, badResume, badHandle, badCommit, badStranded, badCross,
                       wResumedStream, wRelDeferred, wGaveUpOut>>

Next ==
  \E s \in S :
    \/ Begin(s)
    \/ \E uow \in BOOLEAN, ac \in BOOLEAN : UploadOpen(s, uow, ac)
    \/ \E ok \in BOOLEAN : UploadEnd(s, ok)
    \/ \E h \in H : DownloadOpen(s, h)
    \/ \E h \in H, ac \in BOOLEAN, rel \in BOOLEAN : DownloadReadOrRelease(s, h, ac, rel)
    \/ \E on \in BOOLEAN : TiedResult(s, on)
    \/ Commit(s)
    \/ Rollback(s)
    \/ Yield(s)
    \/ Resume(s)
    \/ Disconnect(s)
    \/ Expire(s)

Spec == Init /\ [][Next]_vars

\* ---------------- Safety properties (Claims C1, C2, C3, C4, C8) ----------------

TypeOK ==
  /\ st \in [S -> {"free", "run", "kept"}]
  /\ cid \in [S -> 0..MaxConn]
  /\ cgen \in [S -> 0..MaxConn]
  /\ trid \in [S -> 0..MaxTr]
  /\ inTran \in [S -> BOOLEAN]
  /\ tiedRes \in [S -> BOOLEAN]
  /\ srvUp \in [S -> BOOLEAN]
  /\ srvUpCid \in [S -> 0..MaxConn]
  /\ srvUpTrid \in [S -> 0..MaxTr]
  /\ srvUow \in [S -> BOOLEAN]
  /\ clUp \in [S -> BOOLEAN]
  /\ clDl \in [S -> SUBSET H]
  /\ clDlBuf \in [S -> BOOLEAN]
  /\ casDefAC \in [S -> BOOLEAN]
  /\ casRelAC \in [S -> BOOLEAN]
  /\ casBeforeUp \in [S -> {"none", "out", "in"}]
  /\ hSess \in [H -> 0..NS]
  /\ hCid \in [H -> 0..MaxConn]
  /\ hTrid \in [H -> 0..MaxTr]
  /\ hTblClosed \in [S -> BOOLEAN]
  /\ badYield \in BOOLEAN /\ badResume \in BOOLEAN /\ badHandle \in BOOLEAN
  /\ badCommit \in BOOLEAN /\ badLeak \in BOOLEAN /\ badStranded \in BOOLEAN /\ badCross \in BOOLEAN
  /\ wResumedStream \in BOOLEAN /\ wExpiredFreed \in BOOLEAN
  /\ wRelDeferred \in BOOLEAN /\ wGaveUpOut \in BOOLEAN

\* C1: session isolation and client-server mirror agreement at every request boundary
SessionIsolation == ~badCross
MirrorSync ==
  \A s \in S :
    /\ clUp[s] = srvUp[s]
    /\ clDl[s] = SrvHandlesOf(s)

\* C2: B1b C6/C7 clean yield and kept session holds no open stream/handle/client_id
CleanYield == ~badYield
KeptClean ==
  \A s \in S :
    st[s] = "kept" =>
      /\ cid[s] = 0
      /\ ~inTran[s]
      /\ ~tiedRes[s]
      /\ ~srvUp[s]
      /\ srvUpCid[s] = 0
      /\ srvUpTrid[s] = 0
      /\ ~clUp[s]
      /\ clDl[s] = {}
      /\ SrvHandlesOf(s) = {}
ResumeUsable == ~badResume

\* C3: handle and slot scoped to active session/cid/trid; no leaks after teardown
HandleScoped ==
  /\ ~badHandle
  /\ \A h \in H :
       hSess[h] # 0 =>
         /\ st[hSess[h]] = "run"
         /\ ~hTblClosed[hSess[h]]
         /\ hCid[h] = cid[hSess[h]]
         /\ hTrid[h] = trid[hSess[h]]
SlotScoped ==
  \A s \in S :
    srvUp[s] =>
      /\ st[s] = "run"
      /\ srvUpCid[s] = cid[s]
      /\ srvUpTrid[s] = trid[s]
NoLeak ==
  /\ ~badLeak
  /\ \A s \in S :
       st[s] = "free" =>
         /\ ~srvUp[s]
         /\ ~clUp[s]
         /\ clDl[s] = {}
         /\ ~clDlBuf[s]
         /\ SrvHandlesOf(s) = {}

\* C4: no commit inside an open upload
NoCommitInUpload == ~badCommit

\* C8: status restore safety and no stranded AUTO connection
StatusRestoreSafe == ~badStranded

\* ---------------- Inductive strengthening (Apalache) ----------------

WellFormed ==
  /\ \A s \in S :
       /\ cid[s] <= cgen[s]
       /\ (st[s] = "run" => cid[s] >= 1 /\ trid[s] >= 1 /\ ~hTblClosed[s])
       /\ (st[s] # "run" => cid[s] = 0 /\ ~inTran[s] /\ ~tiedRes[s]
                             /\ ~casDefAC[s] /\ ~casRelAC[s] /\ casBeforeUp[s] = "none")
       /\ (~srvUp[s] => srvUpCid[s] = 0 /\ srvUpTrid[s] = 0 /\ ~srvUow[s]
                        /\ ~casDefAC[s] /\ ~casRelAC[s] /\ casBeforeUp[s] = "none")
       /\ (srvUp[s] => inTran[s] /\ (casDefAC[s] => srvUow[s])
                       /\ (srvUow[s] => casBeforeUp[s] = "none")
                       /\ (~srvUow[s] => casBeforeUp[s] # "none")
                       /\ ((clDl[s] # {} \/ tiedRes[s]) /\ casBeforeUp[s] # "none" => casBeforeUp[s] = "in"))
       /\ ((clDl[s] # {} \/ tiedRes[s]) => inTran[s])
       /\ (clDl[s] # {} => clDlBuf[s])
       /\ (st[s] = "kept" => ~hTblClosed[s])
  /\ \A h \in H :
       hSess[h] = 0 => hCid[h] = 0 /\ hTrid[h] = 0

IndInv ==
  /\ TypeOK
  /\ SessionIsolation
  /\ MirrorSync
  /\ CleanYield
  /\ KeptClean
  /\ ResumeUsable
  /\ HandleScoped
  /\ SlotScoped
  /\ NoLeak
  /\ NoCommitInUpload
  /\ StatusRestoreSafe
  /\ WellFormed

\* Apalache CInit: fixed role sets and function codomain bounds (as in B1b AutoSession)
CInit ==
  /\ NS = 2
  /\ NH = 2
  /\ MaxConn = 2
  /\ MaxTr = 3
  /\ Mutant = "none"

CInit3 ==
  /\ NS = 3
  /\ NH = 3
  /\ MaxConn = 2
  /\ MaxTr = 3
  /\ Mutant = "none"

\* ---------------- Witnesses ----------------
NotResumedStream == ~wResumedStream
NotExpiredFreed == ~wExpiredFreed
NotRelDeferred == ~wRelDeferred
NotGaveUpOut == ~wGaveUpOut
NotBothActive == ~(\E s1, s2 \in S : s1 # s2 /\ srvUp[s1] /\ clDl[s2] # {})
================================================================================
