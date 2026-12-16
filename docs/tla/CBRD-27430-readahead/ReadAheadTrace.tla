---------------------------- MODULE ReadAheadTrace ----------------------------
(* Trace validation: is a run of the instrumented build a behavior of ReadAhead? The session thread and the
   server's channel thread append TLATRACE lines to one file; traces/convert.py keeps the session thread that served
   the run's first connection (and the channel thread's yields), orders the events by seq and turns byte counts into
   units of 4 bytes. Events, with what the code logged:
     Top idle=<1 the session marked itself idle, 0 not>       request_loop, after registry_auto_ready
     Serve k=<units handed out>                              read_buffer, the read-ahead's branch
     EnterPoll                                               read_buffer, before the poll
     PollWake y=<1 yielded: CHANGE CLIENT, 0 retry>          read_buffer, the wake descriptor's branch
     PollData n=<units read> k=<units handed out>            read_buffer, after the read (n > 0)
     PollEof                                                 read_buffer, the read returned 0
     Fail                                                    read_buffer, a poll timeout or error
     Begin ok=<1 taken, 0 refused>                           net_read_int_keep_con_auto, registry_auto_begin_request
     Exec                                                    request_loop, cas_process_request returned FN_KEEP_CONN
     Reset                                                   net_session_reset
     Yield                                                   handle_reset, the compare-and-swap idle -> yielded
   The driver's sends and close are not logged (hidden). Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS ReadAhead, ReadAheadTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
B(x) == IF x THEN 1 ELSE 0

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Top" /\ Top /\ B(st' = "idle") = Ev.idle
     \/ Ev.a = "Serve" /\ Serve /\ got' - got = Ev.k
     \/ Ev.a = "EnterPoll" /\ EnterPoll
     \/ Ev.a = "PollWake" /\ PollWake /\ B(pc' = "end") = Ev.y
     \/ Ev.a = "PollData" /\ PollData /\ rd' - rd = Ev.n /\ got' - got = Ev.k
     \/ Ev.a = "PollEof" /\ PollEof
     \/ Ev.a = "Fail" /\ Fail
     \/ Ev.a = "Begin" /\ Begin /\ B(pc' # "end") = Ev.ok
     \/ Ev.a = "Exec" /\ Exec
     \/ Ev.a = "Reset" /\ Reset
     \/ Ev.a = "Yield" /\ Yield

Hidden ==
  /\ UNCHANGED i
  /\ (SendReq \/ SendAns \/ ClientClose)

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
