--------------------------- MODULE XcachePlanTrace ---------------------------
(* Runs of an instrumented build against XcachePlan: every logged step of one statement must be a step of the model with
   the same outcome. The build numbers each step under one lock, so the log is the order of the steps. What the build
   does not log has one place where it can happen, and is taken there: the class locks and the end of a transaction, the
   reading of the plan's meta, the run itself. The check is deterministic. *)
EXTENDS XcachePlan, XcachePlanTraceData, Sequences

VARIABLE i
Log == TraceLog
TraceInit == Init /\ st = [e \in Entries |-> "free"] /\ i = 0

(* taken as soon as they can be: nothing in the log waits for them *)
Eager == {p \in Procs : pc[p] \in {"finish", "meta"} \/ (pc[p] = "ierase" /\ dels[p] = {})}
Settle == LET p == CHOOSE q \in Eager : TRUE IN End(p) \/ PMeta(p) \/ ICommit(p)

(* a recompiler turns to its new entry only with its next event: what it retired may be reclaimed until then *)
Turns(e) == e.p \in Recs /\ pc[e.p] = "second"
Starts(e) == e.a \in {"Find", "Build", "IBegin"} /\ e.p \in Builders \cup Ddls \cup Drops /\ pc[e.p] = "idle"
Runs(e) == e.a = "Retire" /\ pc[e.p] = "run"
(* the entries the iteration passed that somebody had marked before it saw them *)
Passes(e) == e.a = "IEnd" /\ todo[e.p] # {}

Same(p) == pc'[p] = pc[p]
Match(e) ==
  LET p == e.p IN
  CASE e.a = "Find" -> IF p \in Execs THEN XFind(p) /\ cur'[p] = e.e
                       ELSE PFind(p) /\ (IF e.e = 0 THEN pc'[p] = "build" ELSE cur'[p] = e.e)
    [] e.a = "Build" -> PBuild(p) /\ pc'[p] = "claim"
    [] e.a = "Abandon" -> PBuild(p) /\ pc'[p] = "finish"
    [] e.a = "Claim" -> PClaim(p) /\ cur'[p] = e.e
    [] e.a = "Insert" -> PInsert(p) /\ cur'[p] = e.e /\ (pc'[p] = "own") = (e.ok = 1)
    [] e.a = "Own" -> POwn(p) /\ cur[p] = e.e
    [] e.a = "Lose" -> PLose(p)
    [] e.a = "ToBe" -> PToBe(p) /\ cur[p] = e.e /\ (pc'[p] = "claim") = (e.ok = 1)
    [] e.a = "Was" -> PWas(p) /\ old[p] = e.e
    [] e.a = "Unfix" -> Unfix(p) /\ cur[p] = e.e /\ (pc'[p] = "drain") = (e.ok = 1)
    [] e.a = "Drain" -> Drain(p) /\ cur[p] = e.e
    [] e.a = "SFree" -> SFree(p) /\ cur[p] = e.e
    [] e.a = "Erase" -> Erase(p) /\ cur[p] = e.e
    [] e.a = "Lock" -> XLock(p) /\ cur[p] = e.e /\ (pc'[p] = "check") = (e.ok = 1)
    [] e.a = "Check" -> XCheck(p) /\ cur[p] = e.e /\ (pc'[p] = "unfix") = (e.ok = 1)
    [] e.a = "Take" -> /\ XTake(p) /\ cur[p] = e.e /\ ctx'[p] = e.c
                       /\ (e.ok = 1) = (pool' # pool) /\ (e.ok = 2) = (nalloc' # nalloc)
    [] e.a = "Join" -> XJoin(p, e.x) /\ cur'[p] = e.e
    [] e.a = "Retire" -> XRetire(p) /\ cur[p] = e.e /\ ctx[p] = e.c /\ (pool' # pool) = (e.ok = 1)
    [] e.a = "Reclaim" -> Reclaim(e.e) /\ own[e.e] = (e.ok = 1)
    [] e.a = "IBegin" -> IBegin(p)
    [] e.a = "IMark" -> /\ IMark(p) /\ todo'[p] = todo[p] \ {e.e}
                        /\ IF e.ok = 1 THEN cur'[p] = e.e /\ (mark'[e.e] = "mine") = (e.c = 1)
                           ELSE Same(p) /\ (mark[e.e] # "no" \/ rec[e.e] = "tobe")
    [] e.a = "IDrain" -> IDrain(p) /\ cur[p] = e.e
    [] e.a = "IEnd" -> IEnd(p)
    [] e.a = "IErase" -> IErase(p) /\ dels'[p] = dels[p] \ {e.e}
    [] e.a = "Collect" -> CCollect(p)
    [] e.a = "Evict" -> CEvict(p) /\ (IF e.e = 0 THEN pc'[p] = "finish" ELSE cur'[p] = e.e)
    [] e.a = "RBegin" -> RBegin(p) /\ cur'[p] = e.e
    [] e.a = "RRead" -> RRead(p) /\ cur[p] = e.e
    [] OTHER -> FALSE

TraceNext ==
  /\ i < Len (Log)
  /\ LET e == Log[i + 1] IN
     IF Eager # {} THEN Settle /\ UNCHANGED i
     ELSE IF Turns(e) THEN PSecond(e.p) /\ UNCHANGED i
     ELSE IF Starts(e) THEN (PStart(e.p) \/ IStart(e.p)) /\ UNCHANGED i
     ELSE IF Runs(e) THEN XRun(e.p) /\ UNCHANGED i
     ELSE IF Passes(e) THEN IMark(e.p) /\ Same(e.p) /\ todo' # todo /\ UNCHANGED i
     ELSE Match(e) /\ i' = i + 1

TraceSpec == TraceInit /\ [][TraceNext]_<<vars, i>>
TraceNotDone == i < Len (Log)
=============================================================================
