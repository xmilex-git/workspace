--------------------------- MODULE RecvStopTrace ---------------------------
(* Trace validation of RecvStop against an instrumented server (tools/fold-v2/harness/r702/tla/instrument.py):
   the stop request of a connected receiver's group, the receiver's connect, its header writes, how it takes a
   broken exchange and how it ends, and the applier's sleep on a dead source. What the server cannot log is
   hidden: the peer's death and return, the master's commits, the request and the recv that returns (RecvAsks, RecvGot, RecvFails) and
   the rows the applier applies. A run starts before the receiver's first connect. *)
EXTENDS RecvStop, RecvStopTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit ==
    /\ stop = FALSE /\ sock = "open" /\ rpc = "ended" /\ peerAlive = TRUE /\ hdr = "active" /\ apc = "working"
    /\ stops = 0 /\ sent = 0 /\ copied = 0 /\ applied = 0 /\ halfStop = FALSE
    /\ falseDead = FALSE /\ falseSleep = FALSE /\ hold = FALSE
    /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
    /\ i < Len(TraceLog)
    /\ i' = i + 1
    /\ \/ Ev.a = "StopRequest" /\ StopRequest
       \/ Ev.a = "RecvStarts" /\ RecvStarts
       \/ Ev.a = "RecvWrites" /\ RecvWrites
       \/ Ev.a = "RecvSeesStop" /\ RecvSeesStop
       \/ Ev.a = "RecvErrors" /\ RecvErrors
       \/ Ev.a = "RecvClassifies" /\ RecvClassifies /\ stop = (Ev.dead = 0)
       \/ Ev.a = "ApplierSeesDead" /\ ApplierSeesDead
       \/ Ev.a = "ApplierWakes" /\ ApplierWakes

Hidden ==
    /\ UNCHANGED i
    /\ PeerDies \/ PeerRevives \/ MasterCommits \/ RecvAsks \/ RecvGot \/ RecvFails \/ ApplierApplies

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
