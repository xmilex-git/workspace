---------------------------- MODULE UnloadFetchTrace ----------------------------
(* Trace validation: is an unload that the instrumented build recorded a behavior of UnloadFetch? The session's
   thread and every fetcher log each action with its outcome, inside the lock section of the action; the extractors
   are not logged: their steps (EDrain, EFail and the failing extractor's drain and exit) and the session's end after
   the pool (SEnd, SLeave) are hidden steps the spec takes between two events. *)
EXTENDS UnloadFetch, UnloadFetchTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "SExport" /\ SExport /\ ((Ev.out = "ok") <=> (spc' = "create"))
     \/ Ev.a = "SCreate" /\ SCreate /\ created' = created + 1
     \/ Ev.a = "SStartWait" /\ SStartWait
        /\ ((Ev.out = "plan") <=> (spc' = "plan")) /\ ((Ev.out = "fallback") <=> (snext' = "classes" /\ spc' = "stop"))
     \/ Ev.a = "SPlan" /\ SPlan /\ ((Ev.n = 1) <=> (spc' = "self")) /\ (Ev.n > 1 => nactive' = Ev.n)
     \/ Ev.a = "SSelf" /\ SSelf /\ ((Ev.err = 1) <=> err')
     \/ Ev.a = "SBusyWait" /\ SBusyWait /\ ((Ev.kept = 1) <=> (ferrOf # NoSlot))
     \/ Ev.a = "SClassEnd" /\ SClassEnd
     \/ Ev.a = "SStop" /\ SStop
     \/ Ev.a = "SJoin" /\ SJoin
     \/ Ev.a = "FAssign" /\ FAssign(Ev.f) /\ ((Ev.out = "ok") <=> (fpc'[Ev.f] = "import"))
     \/ Ev.a = "FImport" /\ FImport(Ev.f) /\ ((Ev.out = "ok") <=> ~ierr'[Ev.f])
     \/ Ev.a = "FStarted" /\ FStarted(Ev.f)
     \/ Ev.a = "FWait" /\ FWait(Ev.f)
        /\ ((Ev.out = "quit") <=> (fpc'[Ev.f] = "exit")) /\ ((Ev.out = "job") <=> (fpc'[Ev.f] = "fetch"))
        /\ ((Ev.out = "skip") <=> (fpc'[Ev.f] = "wait"))
     \/ Ev.a = "FTest" /\ FTest(Ev.f) /\ ((Ev.out = "go") <=> (fpc'[Ev.f] = "fetching"))
     \/ Ev.a = "FFetch" /\ FFetch(Ev.f)
        /\ ((Ev.out = "add") <=> (fpc'[Ev.f] = "add")) /\ ((Ev.out = "err") <=> (ferr'[Ev.f] /\ ~ferr[Ev.f]))
     \/ Ev.a = "FAdd" /\ FAdd(Ev.f)
        /\ ((Ev.out = "link") <=> (used' = used + 1)) /\ ((Ev.out = "full") <=> (fpc'[Ev.f] = "addwait"))
     \/ Ev.a = "FAddCheck" /\ FAddCheck(Ev.f)
        /\ ((Ev.out = "link") <=> (used' = used + 1)) /\ ((Ev.out = "sleep") <=> (fpc'[Ev.f] = "addsleep"))
     \/ Ev.a = "FAddWake" /\ FAddWake(Ev.f)
     \/ Ev.a = "FReport" /\ FReport(Ev.f)
     \/ Ev.a = "FExit" /\ FExit(Ev.f)

Hidden == (EDrain \/ EFail \/ ExtFail \/ SEnd \/ SLeave) /\ UNCHANGED i

TNext == Logged \/ Hidden
TSpec == TInit /\ [][TNext]_TVars

\* violated when the whole run was consumed: the witness of an accepted run
TraceNotDone == i < Len(TraceLog)
=================================================================================
