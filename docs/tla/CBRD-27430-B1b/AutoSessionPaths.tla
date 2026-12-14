--------------------------- MODULE AutoSessionPaths ---------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"): AutoSession narrowed to the
   interleavings the code's threads can produce. The checked model stays AutoSession. *)
EXTENDS AutoSession

\* yield_idle_session passes over the registry in one hold of registry_mutex, in the registry's order: the pass is
\* one run of steps, and it starts when at most one session is idle, so the session it yields does not hang on the
\* order
RefusalScanAtomic ==
  /\ \A d \in D : cpc[d] = "tcas" => rset'[d] # rset[d]
  /\ \A d \in D : (cpc[d] = "idle" /\ cpc'[d] = "tcas") => Cardinality({u \in Reg(d) : st[u] = "idle"}) <= 1

\* handle_reset marks and yields every binding of the broker in one hold of registry_mutex
ResetAtomic == \A d \in D : cpc[d] \in {"rmark", "rcas"} => cpc'[d] # cpc[d]

\* a connection starts inside a transaction (con_status IN_TRAN): its session marks itself idle (registry_auto_ready)
\* only after a request ended outside one
FirstTopDirty == \A t \in T : (pc[t] = "top" /\ pc'[t] # "top" /\ clean'[t]) => reqs[t] > 0

\* the server's channel thread serves the HANDOFF after the control messages queued before it: a job is admitted
\* when its server's queue holds none
AdmitAfterQueue == (\E d \in D : seats'[d] > seats[d]) => qn[db[job]] = 0

\* the end of the stream is read as a request header: registry_auto_begin_request takes the session from idle, and no
\* refusal's scan or reset yields it on its way out
ExitNotYielded == \A t \in T : (pc[t] = "exit" /\ st[t] # "yielded") => st'[t] # "yielded"

\* the code gives a seat back at css_free_conn (FreeConn), the model at the session's end (Send): the code's count
CodeSeats(d) == seats[d] - Cardinality({t \in T : slot[t] /\ db[t] = d /\ pc[t] \in {"deact", "send"}})
\* handle_handoff refuses and scans in the HANDOFF's own message, which the channel thread reads after the control
\* messages queued before it: a refusal comes when the server's thread is free and its queue empty, and its scan is the
\* next step
RefusalInMessage == /\ (bpc = "top" /\ bpc' = "wait")
                         => (cpc[db[job]] = "idle" /\ qn[db[job]] = 0 /\ CodeSeats(db[job]) = MaxSeats)
                    /\ \A d \in D : (qn[d] > 0 /\ q[d][1] = "try") => qn'[d] < qn[d]
\* the deadline's last try is refused again (the code's seats full too) and its scan finds no idle session (the seats stay marked wanted): the
\* driver gets the error
TimeoutRefused == (bpc = "wait" /\ bpc' = "free" /\ seats' = seats)
                    => (CodeSeats(db[job]) = MaxSeats /\ IdleIn(db[job]) = {} /\ wanted[db[job]])
Followable == RefusalScanAtomic /\ ResetAtomic /\ FirstTopDirty /\ AdmitAfterQueue /\ ExitNotYielded
              /\ RefusalInMessage /\ TimeoutRefused
=============================================================================
