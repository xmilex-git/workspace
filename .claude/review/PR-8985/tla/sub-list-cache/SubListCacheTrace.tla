-------------------------- MODULE SubListCacheTrace --------------------------
(* Trace validation: is a run the CI head build 257f19e567 (optdebug) recorded through perf uprobes a
   behavior of SubListCache? Each logged event (traces/*.log, made by tools/perf2tlatrace.py) must be the
   action it names, by that transaction, with the logged outcome; the steps the probes do not show
   (a lookup that misses, the client's phase changes, the commit's empty steps) may happen in between.
   Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS SubListCache, SubListCacheTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

FreedCnt == Cardinality({e \in Ents : st[e] = "live" /\ st'[e] = "freed"})

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ LET p == Ev.p IN
     \/ /\ Ev.a = "SubUpdate"
        /\ SubUpdate(p)
        /\ Ev.e \in lent'[p] /\ kOf'[Ev.e] = Ev.k
        /\ (Ev.new = 1) = (st[Ev.e] = "fresh")
        /\ (Ev.reg = 1) = (p \notin users[Ev.e] /\ p \in users'[Ev.e])
     \/ /\ Ev.a = "SubHit"
        /\ SubLookup(p, Ev.k)
        /\ Ev.e \in lent'[p] \ lent[p]
     \/ /\ Ev.a = "MainLookup"
        /\ \E w \in Thr : MainLookup(p, w, Ev.k)
        /\ Ev.e \in reading'[p]
        /\ (Ev.reg = 1) = (\E x \in TT : x[1] = p /\ pend'[x] = Ev.e)
     \/ /\ Ev.a = "MainAdd"
        /\ \E w \in Thr : MainAdd(p, w)
        /\ Ev.e \in rec'[p] \ rec[p]
     \/ /\ Ev.a = "EndLents"
        /\ Flush(p) \/ EndSubs(p)
        /\ Cardinality(lent[p]) = Ev.n /\ FreedCnt = Ev.freed
        /\ (uafLent' # uafLent) = (Ev.uaf = 1)
     \/ /\ Ev.a = "EndQ"
        /\ EndQ(p)
        /\ Cardinality(rec[p]) = Ev.n /\ FreedCnt = Ev.freed
        /\ (uafRec' # uafRec) = (Ev.uaf = 1)
     \/ /\ Ev.a = "CommitInv"
        /\ CommitInv(p)
        /\ Cardinality(Rel(p)) = Ev.n /\ FreedCnt = Ev.freed

\* Steps the probes do not show: each leaves no probe event in the build.
Hidden ==
  /\ UNCHANGED i
  /\ \E t \in Trans :
       \/ Begin(t) \/ DmlOnly(t) \/ MainStart(t) \/ MainDone(t) \/ KeepOpen(t) \/ CommitStart(t)
       \/ Abort(t) \/ CommitPost(t)
       \/ EndSubs(t) /\ lent[t] = {}
       \/ EndQ(t) /\ rec[t] = {}
       \/ CommitInv(t) /\ Rel(t) = {}
       \/ \E k \in Keys : Write(t, k) \/ (SubLookup(t, k) /\ subp'[t] # NoKey)

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
