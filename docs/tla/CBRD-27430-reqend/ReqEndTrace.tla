---------------------------- MODULE ReqEndTrace ----------------------------
(* Trace validation: is a run the instrumented build recorded a behavior of ReqEnd? The log is the events of one
   transaction of a fold session, from the first request that runs under its index. The build logs, in the step
   that does it: the two ends of an outermost request (ReqBegin after css_set_thread_info, EndReset after the one
   that ends it), the two ends of a nested one (NestBegin with whether the request below had seen an epoch,
   EndRestore with whether the thread holds one afterwards), an undo's mark (Undo), the CAS of a row write that
   found a wake due (WriteCas with its outcome), the exchange of a request's end (EndX with whether it held an
   epoch), the take of a wake (Send with whether the epoch was still due and whether the request's own thread
   sent it), the clear of a transaction's end (TxnEnd) and a recheck's record (RecWait).

   Not logged: the loads of a row write (WriteRead) and its end when no wake is due, a request's end that holds no
   epoch (lock_deferred_wake_on_request_end returns before the take), and a waiter going to sleep. A recheck
   recorded again in one request leaves the model's record as it is. *)
EXTENDS ReqEnd, ReqEndTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "ReqBegin" /\ ReqBegin
     \/ Ev.a = "NestBegin" /\ NestBegin /\ ((Ev.sv = 1) <=> (svSeen'[depth'] # 0))
     \/ Ev.a = "Undo" /\ Undo
     \/ Ev.a = "RecWait" /\ (RecWait \/ (pc = "run" /\ rec = cur[depth] /\ UNCHANGED vars))
     \/ Ev.a = "WriteCas" /\ pc = "w_cas" /\ loc # 0 /\ ((Ev.ok = 1) <=> (seen = 0)) /\ WriteCas
     \/ Ev.a = "EndX" /\ EndX /\ pc' \in {"e_send"} /\ ((Ev.e = 1) <=> (loc' # 0))
     \/ Ev.a = "Send" /\ Ev.self = 1 /\ pc = "e_send" /\ loc # 0 /\ ((Ev.hit = 1) <=> (due = loc)) /\ EndSend
     \/ Ev.a = "Send" /\ Ev.self = 0 /\ Ev.hit = 1 /\ Deadlock
     \/ Ev.a = "EndRestore" /\ EndRestore /\ ((Ev.seen = 1) <=> (seen' # 0))
     \/ Ev.a = "EndReset" /\ EndReset
     \/ Ev.a = "TxnEnd" /\ TxnEnd

Hidden ==
  /\ i' = i
  /\ \/ WriteRead
     \/ pc = "w_cas" /\ loc = 0 /\ WriteCas
     \/ pc = "e_send" /\ loc = 0 /\ EndSend
     \/ WaiterSleep

TNext == Logged \/ Hidden
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
