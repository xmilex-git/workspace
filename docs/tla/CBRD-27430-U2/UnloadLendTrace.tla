---------------------------- MODULE UnloadLendTrace ----------------------------
(* Trace validation: is the unload of one class that the instrumented build recorded a behavior of UnloadLend?
   Every action is logged with its outcome; which area a step moves is the model's choice. *)
EXTENDS UnloadLend, UnloadLendTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Same == UNCHANGED <<hold, mid>>
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "SCreate" /\ SCreate(Ev.e) /\ Same
     \/ Ev.a = "SCreateFail" /\ SCreateFail /\ Same
     \/ Ev.a = "SCreated" /\ SCreated /\ Same
     \/ Ev.a = "SCreateWriter" /\ SCreateWriter /\ ((Ev.ok = 1) <=> (wpc' = "loop")) /\ Same
     \/ Ev.a = "SFetchTest" /\ SFetchTest /\ ((Ev.out = "go") <=> (spc' = "fetching")) /\ Same
     \/ Ev.a = "SFetch" /\ SFetch /\ Same
        /\ ((Ev.out = "add") <=> (spc' = "add")) /\ ((Ev.out = "err") <=> (err' /\ ~(spc' = "add") /\ faulted'))
        /\ (Ev.out = "none" => (err' = err /\ faulted' = faulted))
     \/ Ev.a = "SAdd" /\ SAdd /\ Same
     \/ Ev.a = "SSignal" /\ SSignal /\ Same
     \/ Ev.a = "STerm" /\ STerm /\ Same
     \/ Ev.a = "SBroadcast" /\ SBroadcast /\ Same
     \/ Ev.a = "SJoin" /\ SJoin(Ev.e) /\ Same
     \/ Ev.a = "SRest" /\ SRest /\ Same
        /\ ((Ev.out = "none") <=> (spc' = "join")) /\ ((Ev.out = "enq") <=> (qb' = qb + 1))
     \/ Ev.a = "SWriterTerm" /\ SWriterTerm /\ Same
     \/ Ev.a = "SJoinWriter" /\ SJoinWriter /\ Same
     \/ Ev.a = "SLeave" /\ SLeave /\ Same
     \/ Ev.a = "ELoop" /\ ELoop(Ev.p) /\ ((Ev.out = "get") <=> (epc'[Ev.p] = "get")) /\ Same
     \/ Ev.a = "EGet" /\ EGet(Ev.p) /\ ((Ev.out = "got") <=> (loc' # loc))
     \/ Ev.a = "ERecheck" /\ ERecheck(Ev.p) /\ ((Ev.out = "wait") <=> (epc'[Ev.p] = "wait")) /\ Same
     \/ Ev.a = "EWake" /\ EWake(Ev.p) /\ Same
     \/ Ev.a = "EPrint" /\ EPrint(Ev.p) /\ ((Ev.ok = 1) <=> (epc'[Ev.p] \in {"enq", "denq"}))
     \/ Ev.a = "EFlushMid" /\ EFlushMid(Ev.p) /\ ((Ev.out = "enq") <=> (qb' = qb + 1))
     \/ Ev.a = "EEnq" /\ EEnq(Ev.p) /\ Same
        /\ ((Ev.out = "enq") <=> (qb' = qb + 1)) /\ ((Ev.out = "keep") <=> (qb' = qb /\ loc' = loc))
     \/ Ev.a = "EExit" /\ EExit(Ev.p) /\ ((Ev.err = 1) <=> eerr[Ev.p]) /\ Same
     \/ Ev.a = "WLoop" /\ WLoop /\ ((Ev.out = "flush") <=> (wpc' = "flush")) /\ Same
     \/ Ev.a = "WFlush" /\ WFlush /\ Same
        /\ ((Ev.out = "empty") <=> (qb = 0)) /\ ((Ev.out = "err") <=> (werr' /\ ~werr))
     \/ Ev.a = "WExit" /\ WExit /\ ((Ev.err = 1) <=> werr) /\ Same
TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
===============================================================================
