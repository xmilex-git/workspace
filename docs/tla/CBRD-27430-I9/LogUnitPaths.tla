-------------------------- MODULE LogUnitPaths --------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"). LogUnit lets a session start at a
   server while the control thread waits for that server's reply: the claims need no more than that. The code is
   narrower: the HANDOFF that starts a session goes on the broker's channel to the server, which carries one request
   and its reply at a time (channel_request's request_mutex), so it waits until the reply came or the channel was
   given up. And the engine's path tests boot one server in their process (one adoption manager per process): the
   mutants whose cfgs put the sessions in two servers (no_number_check, count_before_match) are reached with every
   session in the one server as well, their defect being in one server's handling of one message. The cfgs whose
   paths the engine's path tests follow run this module (LogUnitPaths.<cfg>), the checked model stays LogUnit. The
   restriction is in the next-state relation, not an ACTION_CONSTRAINT (an invariant is checked on a successor an
   action constraint refuses). *)
EXTENDS LogUnit

\* SStart, not while the control thread waits for the reply of the session's server; tla2path names the step SStartP
SStartP(s) == SStart(s) /\ ~(cpc = "wait" /\ cw = DbOf(s))

\* LogUnit's Next with SStartP for SStart, written out so that TLC names each step by its action
NextP ==
  \/ Finished
  \/ AChangeSql \/ AChangeOther \/ BRestart
  \/ \E id \in S : ATarget(id)
  \/ CStartPush \/ CSnap \/ CDone
  \/ \E r \in treq : CStartTarget(r)
  \/ \E d \in D : CSend(d) \/ CReply(d) \/ CTimeout(d) \/ HEnd(d)
  \/ \E m \in net : HBegin(m)
  \/ \E s \in S : SStartP(s) \/ SLogin(s) \/ SFinish(s) \/ HWrite(s) \/ HFlagFirst(s) \/ HFlag(s) \/ TClear(s)
                  \/ TRead(s)

SpecP == Init /\ [][NextP]_vars

\* LogUnit.live's run to its end: every change sent and handled, and every session ended with what it must write
\* (its own SQL_LOG mode, taken at a request) in effect; LogUnitPaths.witness-finished-live is the path test of that cfg
NotFinished ==
  ~(/\ \A s \in S : st[s] = "done" /\ eff[s] = Must(s) /\ Must(s) >= 100
    /\ cpc = "idle" /\ breq = 0 /\ treq = {} /\ net = {} /\ seq = MaxSeq)
=============================================================================
