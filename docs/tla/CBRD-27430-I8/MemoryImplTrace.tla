---------------------------- MODULE MemoryImplTrace ----------------------------
(* Trace validation: is a run of the instrumented build (MAP.md "Trace validation") a behavior of MemoryImpl? The
   server appends a TLATRACE line per model step to one file, numbered by one counter under one mutex inside the
   step's own section; traces/events.py renames the session ids into 1, 2, ... in their order of first appearance
   (the cfg's S). Growth of the session memory is the step the build does not log (Hidden): the logged decisions
   (a hit, a reclaim, a yield's drop, a successful reply) say where it stands. Accepted iff TLC reaches
   i = Len(TraceLog). *)
EXTENDS MemoryImpl, MemoryImplTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Bit(x) == IF x THEN 1 ELSE 0

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Connect" /\ Connect(Ev.p)
     \/ Ev.a = "Claim" /\ Bit(cscp[Ev.p] # 0) = Ev.warm /\ Claim(Ev.p)
     \/ Ev.a = "Act" /\ Act(Ev.p)
     \/ Ev.a = "BeginStmt" /\ BeginStmt(Ev.p)
     \/ Ev.a = "Hit" /\ Hit(Ev.p)
     \/ Ev.a = "ReplyStmt" /\ Bit(hit[Ev.p]) = Ev.hit /\ ReplyStmt(Ev.p)
     \/ Ev.a = "BeginRel" /\ BeginRel(Ev.p)
     \/ Ev.a = "ReplyRel" /\ ReplyRel(Ev.p)
     \/ Ev.a = "Reclaim" /\ Reclaim(Ev.p)
     \/ Ev.a = "Yield" /\ Yield(Ev.p) /\ Bit(drop'[Ev.p]) = Ev.drop
     \/ Ev.a = "DropBegin" /\ DropBegin(Ev.p)
     \/ Ev.a = "KeepPub" /\ KeepPub(Ev.p) /\ Bit(kept'[Ev.p]) = Ev.kept
     \/ Ev.a = "FreeConn" /\ FreeConn(Ev.p)
     \/ Ev.a = "Deact" /\ Deact(Ev.p)
     \/ Ev.a = "DropEnd" /\ DropEnd(Ev.p) /\ Bit(cscp[Ev.p] # 0 /\ cscp'[Ev.p] = 0) = Ev.owned
     \/ Ev.a = "Disconnect" /\ Disconnect(Ev.p)
     \/ Ev.a = "Expire" /\ Expire(Ev.p)
     \/ Ev.a = "Sample" /\ Sample /\ Bit(over') = Ev.over

Hidden == i' = i /\ \E s \in S : Grow(s)

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
