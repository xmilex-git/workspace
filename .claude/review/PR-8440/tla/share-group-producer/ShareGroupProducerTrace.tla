---------------------- MODULE ShareGroupProducerTrace ----------------------
EXTENDS ShareGroupProducer, ShareGroupProducerTraceData, Sequences

CONSTANT TraceName

Trace ==
  CASE TraceName = "ok"          -> OkTrace
    [] TraceName = "f1"          -> ObjAnalyticTrace
    [] TraceName = "f2"          -> OrderByTailTrace
    [] TraceName = "bad_order"   -> BadOrderTrace

VARIABLE idx

TraceInit ==
  /\ Init
  /\ idx = 1

TraceDropLists ==
  /\ idx <= Len(Trace)
  /\ LET e == Trace[idx]
     IN /\ e.a = "DropLists"
        /\ e.has_ob = 1
        /\ \/ /\ phase = "init"
              /\ DropListsAndText
              /\ hasOrderBy
              /\ (e.tail_next = 1 => tailLeaked')
           \/ /\ phase = "text_done"
              /\ hasOrderBy
              /\ (e.tail_next = 1 => tailLeaked)
              /\ UNCHANGED vars
        /\ idx' = idx + 1

TraceSilentInit ==
  /\ idx <= Len(Trace)
  /\ Trace[idx].a = "GroupDecide"
  /\ phase = "init"
  /\ ~hasOrderBy
  /\ DropListsAndText
  /\ idx' = idx

TraceGroupDecide ==
  /\ idx <= Len(Trace)
  /\ LET e == Trace[idx]
     IN /\ e.a = "GroupDecide"
        /\ \/ /\ phase = "text_done"
              /\ GroupDecide
              /\ (e.grouped = 1) = hasGroupsFlag'
              /\ (e.grouped = 1 => Cardinality({m \in M : inGroup'[m]}) = e.nm)
           \/ /\ phase = "grouped"
              /\ e.grouped = 0
              /\ ~hasGroupsFlag
              /\ UNCHANGED vars
        /\ idx' = idx + 1

TraceCollectPos ==
  /\ idx <= Len(Trace)
  /\ LET e == Trace[idx]
     IN /\ e.a = "Collect"
        /\ e.mode = "pos"
        /\ AppendShareKey
        /\ idx' = idx + 1

TraceCollectSpec ==
  /\ idx <= Len(Trace)
  /\ LET e == Trace[idx]
     IN /\ e.a = "Collect"
        /\ e.mode = "spec"
        /\ CollectForGen
        /\ Cardinality(collMembers') = e.nc
        /\ idx' = idx + 1

TraceMakeProd ==
  /\ idx <= Len(Trace)
  /\ LET e == Trace[idx]
     IN /\ e.a = "MakeProd"
        /\ MakeOrDissolveProducer
        /\ prodLive'
        /\ Cardinality(collMembers) = e.nm
        /\ (e.bad = 1) = analyticShifted'
        /\ (e.obj0 = 1) = (\E m \in collMembers : objFirst[m])
        /\ (e.an = 1) = (\E m \in collMembers : hasAnalytic[m])
        /\ idx' = idx + 1

TraceSilentRun ==
  /\ idx <= Len(Trace)
  /\ Trace[idx].a = "FreeProds"
  /\ phase = "produced"
  /\ RunAndOpenReaders
  /\ idx' = idx

TraceFreeProds ==
  /\ idx <= Len(Trace)
  /\ LET e == Trace[idx]
     IN /\ e.a = "FreeProds"
        /\ FreeAndRelease
        /\ (e.clean = 1 => ~collHeld' /\ ~prodLive')
        /\ idx' = idx + 1

TraceNext ==
  \/ TraceDropLists
  \/ TraceSilentInit
  \/ TraceGroupDecide
  \/ TraceCollectPos
  \/ TraceCollectSpec
  \/ TraceMakeProd
  \/ TraceSilentRun
  \/ TraceFreeProds

TraceNotDone == idx <= Len(Trace)
=============================================================================
