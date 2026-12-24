------------------------- MODULE ShardOwnersTrace -------------------------
(* Is the life of a query context that the instrumented server recorded a behavior of ShardOwners? The server writes each atomic
   (attach, claim, let, detach, destroy) and its line under one lock, so the order of the lines is the order of the steps. The
   begin of a detach has no line: it comes before the first line of the detach. *)
EXTENDS ShardOwners, ShardOwnersTraceData, Sequences
CONSTANT TraceLog
VARIABLE n
Log == TraceLog
Ev == Log[n + 1]
Is(a) == n < Len(Log) /\ Ev.a = a
Take == n' = n + 1
TInit == Init /\ n = 0
TNext == \/ Is("Create") /\ Create /\ Take
         \/ Is("Attach") /\ Attach(Ev.p) /\ users' = Ev.n /\ Take
         \* "adopt": the shard was let go by its last owner; "inline", "new": nobody had it before
         \/ Is("Claim") /\ Claim(Ev.p, Ev.s) /\ owner[Ev.s] = (IF Ev.k = "adopt" THEN "free" ELSE "new") /\ Take
         \/ (Is("Let") \/ Is("Detach")) /\ letting[Ev.p] = "no" /\ StartDetach(Ev.p) /\ UNCHANGED n
         \/ Is("Let") /\ Let(Ev.p, Ev.s) /\ Take
         \/ Is("Detach") /\ Detach(Ev.p) /\ users' = Ev.n /\ Take
         \/ Is("Destroy") /\ Destroy /\ users' = Ev.n /\ Take
TSpec == TInit /\ [][TNext]_<<vars, n>>
TraceNotDone == n < Len(Log)
=============================================================================
