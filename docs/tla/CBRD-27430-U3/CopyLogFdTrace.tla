------------------------- MODULE CopyLogFdTrace -------------------------
(* Trace validation of CopyLogFd against the volume cache of an instrumented server: the copy-log files a log
   receiver opens (fileio_cache on a thread that keeps its own volumes: one "peer" of the model per descriptor)
   and the server's lookups of its active log by volume number (fileio_get_volume_descriptor), with the file the
   lookup was answered with. A descriptor closed by fileio_close leaves no line: its number opened again is a
   step that changes nothing here. *)
EXTENDS CopyLogFd, CopyLogFdTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
    /\ i < Len(TraceLog)
    /\ i' = i + 1
    /\ \/ Ev.a = "ReceiverOpen" /\ (IF Ev.p \in open THEN UNCHANGED vars ELSE ReceiverOpen(Ev.p))
       \/ Ev.a = "ReceiverClose" /\ (IF Ev.p \in open THEN ReceiverClose(Ev.p) ELSE UNCHANGED vars)
       \/ /\ Ev.a = "ServerLookup"
          /\ \E e \in cached : (e = "own") = (Ev.r = "own") /\ wrong' = (wrong \/ e # "own")
          /\ UNCHANGED <<cached, open>>

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
