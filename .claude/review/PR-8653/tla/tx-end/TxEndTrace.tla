----------------------------- MODULE TxEndTrace -----------------------------
(* Trace validation: is a run of the instrumented build (802149e07 + TLATRACE lines in transaction_exec_token.cpp,
   transaction_sr.c, lock_manager.c and lock_group.cpp) a behavior of TxEnd? R1 is the request thread that opens
   the section; every other request thread of the transaction inside R1's request is R2. Logged: the token taken
   and given back (XBegin, XEnd with the request's transaction-end outcome), R1's yield and resume around a
   reply wait, and the section's open and close. Not logged: the callbacks R1 sends, the client's sending and
   reply, the work of an R2 request between its token steps, and the workers' end. *)
EXTENDS TxEnd, TxEndTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

(* the outcome an R2 request's end reports, against the state its reply leaves *)
R2OutOK(e) ==
  CASE e.out = "read" -> outcome = "read"
    [] e.out = "commit_ok" -> outcome = "commit" /\ committed
    [] e.out = "commit_refused" -> outcome = "commit" /\ ~committed /\ replyErr /\ aborted = 0
    [] e.out = "commit_aborted" -> outcome = "commit" /\ aborted = 1
    [] e.out = "rollback_deferred" -> outcome = "rollback" /\ deferred
    [] e.out = "rollback_now" -> outcome = "rollback" /\ aborted = 1
    [] e.out = "victim" -> outcome = "victim" /\ victim
    [] OTHER -> FALSE

TInit == Init /\ i = 0
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ LET e == TraceLog[i + 1] IN
     \/ e.a = "XBegin" /\ e.p = "R1" /\ R1Begin
     \/ e.a = "SectionBegin" /\ R1Open(TRUE)
     \/ e.a = "XYield" /\ (R1Yield \/ R1DataYield)
     \/ e.a = "XResume" /\ (R1Resume \/ R1DataResume)
     \/ e.a = "SectionEnd" /\ R1Close
     \/ e.a = "XEnd" /\ e.p = "R1" /\ R1End /\ ((aborted' = aborted + 1) <=> (e.ab = 1))
     \/ e.a = "XBegin" /\ e.p = "R2" /\ \E o \in Outcomes : R2Begin(o)
     \/ e.a = "XEnd" /\ e.p = "R2" /\ R2Reply /\ R2OutOK(e)
        /\ ((deferred' /\ ~deferred) <=> (e.dtc = 1 /\ e.out = "victim"))

Hidden ==
  /\ UNCHANGED i
  /\ \/ \E k \in CallbackKinds : R1Call(k)
     \/ R1Reply \/ R2Send \/ ClientDone \/ R2Run \/ R2Rollback \/ WEnd

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
