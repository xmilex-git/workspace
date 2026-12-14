--------------------------- MODULE CdcSessionTrace ---------------------------
(* Trace validation: is a run of the instrumented build a behavior of CdcSession? The build logs, for the sessions of
   the CDC API (tools/fold-v2/harness/r719/instrument.py):
     Open       the session's login, with its transaction slot and whether its user is in the DBA group
     Send       a CDC request arriving (k = start | op | end)
     Claim      log_extract_owner_claim inside the owner lock, with the owner it replaced (c-1: none), or the
                refusal of a START of a user outside the DBA group (refused)
     Admit      the owner check at the head of FIND_LSA, GET_LOGINFO_METADATA and GET_LOGINFO, inside the owner lock
     Reply      the owner check before the reply of one of those (cdc_request)
     StartReply the owner check before the reply of a START (not a model step: the model's START replies at the claim)
     EndReq     the owner check of END_SESSION
     Gone       the session's end, before its transaction index is given back
   A session the server ended itself (its request did not own CDC) is closed by the model at that request, so its
   Gone is a stutter. The events name the session, so nothing is chosen. *)
EXTENDS CdcSession, CdcSessionTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Who == Ev.p
Own == Ev.own = 1

OpenEv == Open (Who) /\ slot'[Who] = Ev.slot

ClaimEv ==
  IF "refused" \in DOMAIN Ev
    THEN Who \in NonDba /\ StartClaim (Who)
    ELSE /\ Who \in CdcS
         /\ (IF Ev.prev = "c-1" THEN owner = NoS ELSE owner = Ev.prev)
         /\ StartClaim (Who)

Logged ==
  /\ i < Len (TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Open" /\ OpenEv
     \/ Ev.a = "Send" /\ Send (Who, Ev.k)
     \/ Ev.a = "Claim" /\ ClaimEv
     \/ Ev.a = "Admit" /\ (owner = Who) = Own /\ OpAdmit (Who)
     \/ Ev.a = "Reply" /\ (owner = Who) = Own /\ OpReply (Who)
     \/ Ev.a = "StartReply" /\ Own /\ owner = Who /\ UNCHANGED vars
     \/ Ev.a = "EndReq" /\ (owner = Who) = Own /\ EndReq (Who)
     \/ Ev.a = "Gone" /\ IF st[Who] = "open" THEN ClientGone (Who) ELSE (st[Who] = "closed" /\ UNCHANGED vars)

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len (TraceLog)
=============================================================================
