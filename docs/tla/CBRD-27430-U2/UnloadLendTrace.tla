---------------------------- MODULE UnloadLendTrace ----------------------------
(* Trace validation: is the unload of one class that the instrumented build recorded a behavior of UnloadLend?
   Every action is logged with its outcome. The log does not name the area a step moves and the model does not
   tell areas apart, so a step that takes one area of several takes the lowest: any other choice reaches the same
   state with the areas renamed, and following all of them costs a subset of the areas per state. *)
EXTENDS UnloadLend, UnloadLendTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Same == UNCHANGED <<hold, mid, shold, smid>>
SameE == UNCHANGED <<shold, smid>>
SameS == UNCHANGED <<hold, mid>>
\* a block's areas likewise: the lowest k areas of the queue, for every k
TraceBlockSets == {{a \in At("q") : a <= k} : k \in At("q")} \cup {{}}
Lowest(S) == \A a \in S : loc'[a] # loc[a] => \A b \in S : a <= b
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "SCreate" /\ SCreate(Ev.e) /\ Same
     \/ Ev.a = "SCreateFail" /\ SCreateFail /\ Same
     \/ Ev.a = "SCreated" /\ SCreated /\ Same
     \/ Ev.a = "SCreateWriter" /\ SCreateWriter /\ ((Ev.ok = 1) <=> (wpc' = "loop")) /\ Same
     \/ Ev.a = "SFetchTest" /\ SFetchTest /\ ((Ev.out = "go") <=> (spc' = "fetching")) /\ Same
     \/ Ev.a = "SFetchTest" /\ Ev.out = "term" /\ SAddFail /\ Same
     \/ Ev.a = "SFetch" /\ SFetch /\ Same
        /\ ((Ev.out = "add") <=> (spc' = "add")) /\ ((Ev.out = "err") <=> (err' /\ ~(spc' = "add") /\ faulted'))
        /\ (Ev.out = "none" => (err' = err /\ faulted' = faulted))
     \/ Ev.a = "SAdd" /\ SAdd /\ Lowest(At("none")) /\ SameS
     \/ Ev.a = "SSelf" /\ SSelf /\ Lowest(At("none")) /\ SameS
     \/ Ev.a = "SSelfPrint" /\ SSelfPrint /\ ((Ev.ok = 1) <=> (spc' = "senq")) /\ SameS
     \/ Ev.a = "SSelfFail" /\ SSelfFail /\ SameS
     \/ Ev.a = "SSelfFlushMid" /\ SSelfFlushMid /\ ((Ev.out = "enq") <=> (qb' = qb + 1)) /\ SameS
     \/ Ev.a = "SSelfEnq" /\ SSelfEnq /\ SameS
        /\ ((Ev.out = "enq") <=> (qb' = qb + 1)) /\ ((Ev.out = "keep") <=> (qb' = qb /\ loc' = loc))
     \/ Ev.a = "SSelfRest" /\ SSelfRest /\ ((Ev.out = "enq") <=> (qb' = qb + 1)) /\ Same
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
     \/ Ev.a = "EGet" /\ EGet(Ev.p) /\ ((Ev.out = "got") <=> (loc' # loc)) /\ Lowest(At("list")) /\ SameE
     \/ Ev.a = "ERecheck" /\ ERecheck(Ev.p) /\ ((Ev.out = "wait") <=> (epc'[Ev.p] = "wait")) /\ Same
     \/ Ev.a = "EWake" /\ EWake(Ev.p) /\ Same
     \/ Ev.a = "EPrint" /\ EPrint(Ev.p) /\ ((Ev.ok = 1) <=> (epc'[Ev.p] \in {"enq", "denq"})) /\ SameE
     \/ Ev.a = "EFlushMid" /\ EFlushMid(Ev.p) /\ ((Ev.out = "enq") <=> (qb' = qb + 1)) /\ SameE
     \/ Ev.a = "EEnq" /\ EEnq(Ev.p) /\ Same
        /\ ((Ev.out = "enq") <=> (qb' = qb + 1)) /\ ((Ev.out = "keep") <=> (qb' = qb /\ loc' = loc))
     \/ Ev.a = "EExit" /\ EExit(Ev.p) /\ ((Ev.err = 1) <=> eerr[Ev.p]) /\ Same
     \/ Ev.a = "WLoop" /\ WLoop /\ ((Ev.out = "flush") <=> (wpc' = "flush")) /\ Same
     \/ Ev.a = "WFlush" /\ WFlush /\ Same
        /\ ((Ev.out = "empty") <=> (qb = 0)) /\ ((Ev.out = "err") <=> (werr' /\ ~werr))
     \/ Ev.a = "WWait" /\ WWait /\ Same
     \/ Ev.a = "WExit" /\ WExit /\ ((Ev.err = 1) <=> werr) /\ Same
TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
===============================================================================
