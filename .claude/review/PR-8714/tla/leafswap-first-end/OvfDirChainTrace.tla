-------------------------- MODULE OvfDirChainTrace --------------------------
(* PR 8714 review (CBRD-28214, head f1aa700021): trace validation of two recorded
   runs of the instrumented head build against OvfDirChain:
   - Run 1 (Direct): h2_repro (Swap -> CrashAfterSwap -> FindLeftover on page 1 -> KeyDump matches)
   - Run 2 (Split):  Swap -> CrashAfterSwap -> 1,112 AppendOvf (batched between structural steps,
                     each checked for exact directory routing and PageCap) + 4 Splits (3 with
                     keep_last=1, both to_low=TRUE and to_low=FALSE) -> FindLeftover on page 1 ->
                     KeyDump matches all 3,030 overflow objects across 7 pages.
   No step is hidden: every overflow chain modification between the two KeyDumps is logged. *)
EXTENDS OvfDirChain, OvfDirChainTraceData

CONSTANTS TLeafInit, TChainInit, TPagesInit, TDirInit, TChainEnd, TFlatEnd, Log
VARIABLE i
TVars == <<vars, i>>

TObj(r) == <<r, 1>>
TVis == UNION {Range(TPagesInit[k]) : k \in DOMAIN TPagesInit}

(* Fold a contiguous batch of AppendOvf events: verify each routed page and capacity, then InsOrdered *)
RECURSIVE ApplyBatch(_, _, _, _)
ApplyBatch(items, idx, curData, curLive) ==
  IF idx > Len(items) THEN [ok |-> TRUE, data |-> curData, live |-> curLive]
  ELSE LET it == items[idx]
           o == TObj(it.o)
           l == Locate(it.o)
           t == dir[l[1]][l[2]].pg
       IN IF t # it.page \/ Len(curData[t]) >= PageCap \/ o \in curLive \cup stale
          THEN [ok |-> FALSE, data |-> curData, live |-> curLive]
          ELSE ApplyBatch(items, idx + 1,
                          [curData EXCEPT ![t] = InsOrdered(@, o)],
                          curLive \cup {o})

TInit ==
  /\ chain = TChainInit
  /\ data = [p \in Pg |-> IF p <= Len(TPagesInit) THEN TPagesInit[p] ELSE <<>>]
  /\ hdr = [p \in Pg |-> IF p <= Len(TPagesInit) /\ Len(TPagesInit) > 1 THEN "H" ELSE "N"]
  /\ dir = TDirInit
  /\ leaf = TLeafInit
  /\ live = TLeafInit \cup TVis
  /\ stale = {} /\ pend = <<>> /\ bad = {} /\ seen = {}
  /\ i = 0

Ev == Log[i + 1]

Logged ==
  /\ i < Len(Log)
  /\ i' = i + 1
  /\ \/ /\ Ev.a = "Swap"
        /\ TObj(Ev.deleted) \in leaf
        /\ chain[1] = Ev.page
        /\ Last(data[chain[1]]) = TObj(Ev.moved)
        /\ Remove(TObj(Ev.deleted))
     \/ /\ Ev.a = "CrashAfterSwap"
        /\ CrashRecover
     \/ /\ Ev.a = "AppendOvf"
        /\ LET l == Locate(Ev.o)
               t == dir[l[1]][l[2]].pg
           IN /\ t = Ev.page
              /\ Len(data[t]) < PageCap
              /\ Insert(TObj(Ev.o))
     \/ /\ Ev.a = "AppendBatch"
        /\ Idle
        /\ LET res == ApplyBatch(Ev.items, 1, data, live)
           IN /\ res.ok
              /\ data' = res.data
              /\ live' = res.live
              /\ UNCHANGED <<chain, hdr, dir, leaf, stale, pend, bad, seen>>
     \/ /\ Ev.a = "Split"
        /\ LET l == Locate(Ev.ins)
               t == dir[l[1]][l[2]].pg
               s == data[t]
               ns == IF l[1] = 1 /\ l[2] = 1 THEN NextSep(l[1], l[2]) ELSE <<FALSE, 0>>
               kl == l[1] = 1 /\ l[2] = 1 /\ Mutant # "no_keep_last" /\ ns[1] /\ Oid(Last(s)) > ns[2]
           IN /\ t = Ev.target
              /\ NewPg = Ev.new
              /\ Len(s) = PageCap
              /\ kl = Ev.keep_last
              /\ Oid(Last(s)) = Ev.last
              /\ Insert(TObj(Ev.ins))
              /\ dir' # dir
              /\ FlatDir'[IndexOf(chain', Ev.new)].sep = Ev.sep
              /\ (Ev.to_low => TObj(Ev.ins) \in Range(data'[Ev.target]))
              /\ (~Ev.to_low => TObj(Ev.ins) \in Range(data'[Ev.new]))
     \/ /\ Ev.a = "FindLeftover"
        /\ Ev.found = TRUE
        /\ FindRemove(TObj(Ev.o)) = <<Ev.page, TRUE>>
        /\ Ev.page = chain[1]
        /\ Retry(TObj(Ev.o))
        /\ (i' = Len(Log) => (chain' = TChainEnd /\ Flat' = TFlatEnd))

TSpec == TInit /\ [][Logged]_TVars
TraceNotDone == i < Len(Log)
=============================================================================
