------------------------------- MODULE Dispatch -------------------------------
(* One broker in front of two databases (#675, I3: databases do not affect each other's connections).  A server that
   stops answering (SIGSTOP, a long stall) holds up only the connections of its own database.

   The broker's steps that wait for a server — the dial of its channel (connect, HELLO, RESYNC), a HANDOFF's reply —
   are each done by the lane of that server's database: a lane is the broker's dispatch worker of one database
   (#675; before it one dispatch thread served every database: Mutant "one_dispatcher").  The receiver, before it
   acks a driver's header, asks whether any server takes this broker's type (no_server_admits); with no channel yet it
   has every listening server dialed at once and goes on as soon as one that takes the type answers.

   A server's replies are not fair: the server of database A may never answer (a stopped process), and the
   connection_timeout that ends a wait is an environment step with no fairness either.  The server of database B
   answers (weak fairness).  The claims: a connection of B never waits on A's server, and it gets its answer whatever A
   does. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Conns, DbA, Refusing, Slow, QMax, Mutant
ASSUME Assm == /\ DbA \subseteq Conns /\ Refusing \subseteq {"A", "B"} /\ Slow \subseteq {"A", "B"} /\ QMax \in 1..3
               /\ Mutant \in {"none", "one_dispatcher", "global_dial", "resync_all", "recv_serial", "recv_all",
                              "no_bound", "shared_bound"}
\* apalache-type: Conns Set(Str)
\* apalache-type: DbA Set(Str)
\* apalache-type: Refusing Set(Str)
\* apalache-type: Slow Set(Str)
\* apalache-type: QMax Int
\* apalache-type: Mutant Str
\* apalache-type: st Str -> Str
\* apalache-type: ch Str -> Str
\* apalache-type: dialer Str -> Str
\* apalache-type: synced Str -> Bool
\* apalache-type: hreq Str -> Str
\* apalache-type: wk Str -> Str
\* apalache-type: wcur Str -> Str
\* apalache-type: wsrv Str -> Str
\* apalache-type: recv Str
\* apalache-type: recvc Str
\* apalache-type: rtried Set(Str)
\* apalache-type: badReject Bool

VARIABLES st,      \* a connection: new, acked (header acked, not routed yet), q (in its lane), work, handed, rejected, lost
  ch,              \* per database: the broker's channel: none, dialing (HELLO/RESYNC out), live
  dialer,          \* per database: who waits for the dial: a lane, "R" (the receiver itself), "bg" (nobody), "none"
  synced,          \* per database: its channel was dialed since the broker started (RESYNC done)
  hreq,            \* per database: the HANDOFF out on its channel ("none" or the connection), one at a time
  wk,              \* per lane: idle, dial (a dial), handoff (a HANDOFF reply), lock (another lane's dial_mutex)
  wcur,            \* per lane: the connection it holds ("none")
  wsrv,            \* per lane: the database whose server it waits on ("none")
  recv,            \* the receiver: idle, wait (no_server_admits waits for dials)
  recvc,           \* the connection the receiver holds ("none")
  rtried,          \* the databases the receiver had dialed for recvc
  badReject        \* ghost: a connection refused for its lane's bound while its own lane was below the bound

vars == <<st, ch, dialer, synced, hreq, wk, wcur, wsrv, recv, recvc, rtried, badReject>>

DBs == {"A", "B"}
Db(c) == IF c \in DbA THEN "A" ELSE "B"
\* the lane that dispatches database x: one per database, or the one dispatch thread of today
Lane(x) == IF Mutant = "one_dispatcher" THEN "D" ELSE x
Lanes == {Lane(x) : x \in DBs}
Outcomes == {"handed", "rejected", "lost"}
Pending(x) == {c \in Conns : Db(c) = x /\ st[c] \in {"q", "work"}}
AllPending == {c \in Conns : st[c] \in {"q", "work"}}
AdmittingLive == \E x \in DBs : ch[x] = "live" /\ x \notin Refusing
\* a lane's blocking dial holds the global dial_mutex
LockHolder == {y \in DBs : ch[y] = "dialing" /\ dialer[y] \in Lanes}

Init == /\ st = [c \in Conns |-> "new"]
        /\ ch = [x \in DBs |-> "none"] /\ dialer = [x \in DBs |-> "none"] /\ synced = [x \in DBs |-> FALSE]
        /\ hreq = [x \in DBs |-> "none"]
        /\ wk = [w \in Lanes |-> "idle"] /\ wcur = [w \in Lanes |-> "none"] /\ wsrv = [w \in Lanes |-> "none"]
        /\ recv = "idle" /\ recvc = "none" /\ rtried = {}
        /\ badReject = FALSE

(* brd_route_job: the connection goes to its lane's queue, or is refused when its lane holds QMax (shared_bound: when
   all lanes together hold QMax, as the broker's one job queue; no_bound: never) *)
Route(c) ==
  LET n == IF Mutant = "shared_bound" THEN Cardinality(AllPending) ELSE Cardinality(Pending(Db(c))) IN
  IF n >= QMax /\ Mutant # "no_bound"
  \* dead-ok: `Route`'s refusal for the bound: a database holds more connections than `QMax` only in the main cfg (QMax 1, two conn...
  THEN /\ st' = [st EXCEPT ![c] = "rejected"]
       /\ badReject' = (badReject \/ Cardinality(Pending(Db(c))) < QMax)
  ELSE /\ st' = [st EXCEPT ![c] = "q"] /\ UNCHANGED badReject

(* the receiver dials x itself (recv_serial) or has it dialed by nobody in particular (every listening server at
   once) *)
\* dead-ok: `StartDial` at its `recv_serial` and `resync_all` call sites (lines 101, 122, 146): mutant-only; the call in `Take`'s...
StartDial(x, who) == /\ ch' = [ch EXCEPT ![x] = "dialing"] /\ dialer' = [dialer EXCEPT ![x] = who]

(* receiver_thr_f -> brd_park_client -> no_server_admits: a server that takes the type has a live channel: the header
   is acked and the connection goes on; with no channel, the listening servers are dialed *)
Arrive(c) ==
  /\ st[c] = "new" /\ recv = "idle"
  /\ IF AdmittingLive
     THEN /\ st' = [st EXCEPT ![c] = "acked"] /\ UNCHANGED <<ch, dialer, recv, recvc, rtried, badReject>>
     ELSE LET todo == {x \in DBs : ch[x] = "none"} IN
          IF todo = {} /\ \A x \in DBs : ch[x] # "dialing"
          THEN \* every server refuses the type: refused where the driver waits for the ack
               \* dead-ok: every server refuses the type: `Refusing = {}` in the main cfgs; `witness-refused-pre-ack` takes it
               /\ st' = [st EXCEPT ![c] = "rejected"] /\ UNCHANGED <<ch, dialer, recv, recvc, rtried, badReject>>
          ELSE /\ recv' = "wait" /\ recvc' = c /\ UNCHANGED <<st, badReject>>
               /\ IF Mutant = "recv_serial"
                  \* dead-ok: `recv_serial` only
                  THEN IF todo = {} THEN UNCHANGED <<ch, dialer, rtried>>
                       ELSE LET x == IF "A" \in todo THEN "A" ELSE "B" IN
                            \* dead-ok: `recv_serial` only
                            StartDial(x, "R") /\ rtried' = {x}
                  ELSE /\ ch' = [x \in DBs |-> IF x \in todo THEN "dialing" ELSE ch[x]]
                       /\ dialer' = [x \in DBs |-> IF x \in todo THEN "bg" ELSE dialer[x]]
                       /\ rtried' = todo
  /\ UNCHANGED <<synced, hreq, wk, wcur, wsrv>>

(* the receiver goes on: as soon as a server that takes the type is live (recv_all: once no dial is out; recv_serial:
   once its own dial ended, dialing the next server itself) *)
RecvGo ==
  /\ recv = "wait"
  /\ LET c == recvc
         dialing == {x \in DBs : ch[x] = "dialing"}
         mine == {x \in DBs : dialer[x] = "R"} IN
     IF Mutant = "recv_serial"
     THEN /\ mine = {}
          /\ IF AdmittingLive
             \* dead-ok: `recv_serial` only
             THEN /\ st' = [st EXCEPT ![c] = "acked"] /\ recv' = "idle" /\ recvc' = "none" /\ rtried' = {}
                  /\ UNCHANGED <<ch, dialer, badReject>>
             ELSE LET next == {x \in DBs : ch[x] = "none" /\ x \notin rtried} IN
                  IF next # {}
                  THEN LET x == CHOOSE y \in next : TRUE IN
                       \* dead-ok: `recv_serial` only
                       /\ StartDial(x, "R") /\ rtried' = rtried \cup {x} /\ UNCHANGED <<st, recv, recvc, badReject>>
                  ELSE /\ st' = [st EXCEPT ![c] = "rejected"] /\ recv' = "idle" /\ recvc' = "none" /\ rtried' = {}
                       /\ UNCHANGED <<ch, dialer, badReject>>
     ELSE /\ IF Mutant = "recv_all" THEN dialing = {} ELSE (AdmittingLive \/ dialing = {})
          /\ recv' = "idle" /\ recvc' = "none" /\ rtried' = {} /\ UNCHANGED <<ch, dialer>>
          /\ st' = [st EXCEPT ![c] = IF AdmittingLive THEN "acked" ELSE "rejected"] /\ UNCHANGED badReject
  /\ UNCHANGED <<synced, hreq, wk, wcur, wsrv>>

(* the peek thread read the connection's database name, and the dispatch thread routes it (brd_route_job) *)
RouteStep(c) ==
  /\ st[c] = "acked"
  /\ Route(c)
  /\ UNCHANGED <<ch, dialer, synced, hreq, wk, wcur, wsrv, recv, recvc, rtried>>

(* brd_dispatch_job, in the lane of the connection's database: the HANDOFF on a live channel, else the dial (under
   the global dial_mutex: global_dial; after every listening server's RESYNC: resync_all) *)
TakeC(w, c) ==
  /\ wk[w] = "idle"
  /\ /\ st[c] = "q" /\ Lane(Db(c)) = w
     /\ LET x == Db(c)
            unsynced == {y \in DBs : ~synced[y] /\ ch[y] = "none"} IN
        /\ st' = [st EXCEPT ![c] = "work"] /\ wcur' = [wcur EXCEPT ![w] = c]
        /\ IF Mutant = "resync_all" /\ unsynced # {}
           THEN LET y == CHOOSE z \in unsynced : TRUE IN
                \* dead-ok: `resync_all` only
                /\ StartDial(y, w) /\ wk' = [wk EXCEPT ![w] = "dial"] /\ wsrv' = [wsrv EXCEPT ![w] = y]
                /\ UNCHANGED hreq
           ELSE IF ch[x] = "live" /\ hreq[x] = "none"
           THEN /\ hreq' = [hreq EXCEPT ![x] = c] /\ wk' = [wk EXCEPT ![w] = "handoff"]
                /\ wsrv' = [wsrv EXCEPT ![w] = x] /\ UNCHANGED <<ch, dialer>>
           ELSE IF ch[x] = "none" /\ Mutant = "global_dial" /\ LockHolder # {}
           \* dead-ok: `global_dial` only
           THEN /\ wk' = [wk EXCEPT ![w] = "lock"] /\ wsrv' = [wsrv EXCEPT ![w] = CHOOSE y \in LockHolder : TRUE]
                /\ UNCHANGED <<ch, dialer, hreq>>
           ELSE IF ch[x] = "none"
           THEN /\ StartDial(x, w) /\ wk' = [wk EXCEPT ![w] = "dial"] /\ wsrv' = [wsrv EXCEPT ![w] = x]
                /\ UNCHANGED hreq
           ELSE \* a dial of x is out already (the receiver's): the lane waits for it
                /\ wk' = [wk EXCEPT ![w] = "dial"] /\ wsrv' = [wsrv EXCEPT ![w] = x] /\ UNCHANGED <<ch, dialer, hreq>>
  /\ UNCHANGED <<synced, recv, recvc, rtried, badReject>>

Take(w) == \E c \in Conns : TakeC(w, c)

(* the server of x answers the request out on its channel: HELLO_ACK + RESYNC_REPLY, or the HANDOFF's ACK or
   REJECT (ok) *)
Reply(x, ok) ==
  \/ /\ ch[x] = "dialing"
     /\ ch' = [ch EXCEPT ![x] = "live"] /\ dialer' = [dialer EXCEPT ![x] = "none"]
     /\ synced' = [synced EXCEPT ![x] = TRUE]
     /\ UNCHANGED <<st, hreq>>
  \/ /\ ch[x] = "live" /\ hreq[x] # "none"
     /\ st' = [st EXCEPT ![hreq[x]] = IF ok THEN "handed" ELSE "rejected"]
     /\ hreq' = [hreq EXCEPT ![x] = "none"]
     /\ UNCHANGED <<ch, dialer, synced>>

(* connection_timeout ends the wait: the channel is killed (channel_kill); a HANDOFF whose fd went over stays with
   the server, which drops it once it reads the channel's end (the driver sees a closed connection, #696).  Only a
   server of Slow takes longer than connection_timeout (the liveness cfg: the server of B answers in time) *)
Timeout(x) ==
  /\ x \in Slow
  /\ ch[x] = "dialing" \/ hreq[x] # "none"
  /\ ch' = [ch EXCEPT ![x] = "none"] /\ dialer' = [dialer EXCEPT ![x] = "none"]
  /\ hreq' = [hreq EXCEPT ![x] = "none"]
  /\ st' = IF hreq[x] # "none" THEN [st EXCEPT ![hreq[x]] = "lost"] ELSE st
  /\ UNCHANGED synced

ServerStep(x) == \/ Reply(x, TRUE) \/ Reply(x, FALSE)
ServerOps == /\ UNCHANGED <<wk, wcur, wsrv, recv, recvc, rtried, badReject>>
ServerReply(x) == ServerStep(x) /\ ServerOps
ServerTimeout(x) == Timeout(x) /\ ServerOps

(* the lane goes on once what it waited for ended: a HANDOFF answered or lost; a dial done or failed (its own
   database's failed dial refuses the connection: no server, reject_client_no_server); the dial_mutex free *)
Resume(w) ==
  /\ wk[w] # "idle"
  /\ LET c == wcur[w] x == wsrv[w] IN
     \/ /\ wk[w] = "handoff" /\ st[c] \in Outcomes
        /\ UNCHANGED st
     \/ /\ wk[w] = "dial" /\ ch[x] # "dialing"
        /\ st' = [st EXCEPT ![c] = IF ch[x] = "none" /\ x = Db(c) THEN "rejected" ELSE "q"]
     \/ /\ wk[w] = "lock" /\ LockHolder = {}
        \* dead-ok: `Resume` after a `lock` wait: `global_dial` only
        /\ st' = [st EXCEPT ![c] = "q"]
  /\ wk' = [wk EXCEPT ![w] = "idle"] /\ wcur' = [wcur EXCEPT ![w] = "none"] /\ wsrv' = [wsrv EXCEPT ![w] = "none"]
  /\ UNCHANGED <<ch, dialer, synced, hreq, recv, recvc, rtried, badReject>>

Done == /\ \A c \in Conns : st[c] \in Outcomes
        /\ \A x \in DBs : ch[x] # "dialing"
        /\ UNCHANGED vars

Next == \/ Done
        \/ \E c \in Conns : Arrive(c) \/ RouteStep(c)
        \/ RecvGo
        \/ \E w \in Lanes : Take(w) \/ Resume(w)
        \/ \E x \in DBs : ServerReply(x) \/ ServerTimeout(x)

(* fairness: the drivers connect, the broker's threads run, the server of B answers; the server of A and the
   connection_timeout get none *)
Fair == /\ \A c \in Conns : WF_vars(Arrive(c)) /\ WF_vars(RouteStep(c))
        /\ WF_vars(RecvGo)
        /\ \A w \in Lanes : WF_vars(Take(w)) /\ WF_vars(Resume(w))
        /\ WF_vars(ServerReply("B"))
Spec == Init /\ [][Next]_vars
LiveSpec == Spec /\ Fair

-----------------------------------------------------------------------------
TypeOK == /\ st \in [Conns -> {"new", "acked", "q", "work", "handed", "rejected", "lost"}]
          /\ ch \in [DBs -> {"none", "dialing", "live"}]
          /\ dialer \in [DBs -> Lanes \cup {"R", "bg", "none"}]
          /\ synced \in [DBs -> BOOLEAN]
          /\ hreq \in [DBs -> Conns \cup {"none"}]
          /\ wk \in [Lanes -> {"idle", "dial", "handoff", "lock"}]
          /\ wcur \in [Lanes -> Conns \cup {"none"}]
          /\ wsrv \in [Lanes -> DBs \cup {"none"}]
          /\ recv \in {"idle", "wait"} /\ recvc \in Conns \cup {"none"} /\ rtried \in SUBSET DBs
          /\ badReject \in BOOLEAN

(* C1: a lane waits on the server of database x only while every connection it holds or has queued is of x *)
NoCrossWait == \A w \in Lanes : wk[w] # "idle" =>
                 \A c \in Conns : (st[c] \in {"q", "work"} /\ Lane(Db(c)) = w) => Db(c) = wsrv[w]

(* C2 (liveness): every connection of database B gets its answer, whatever the server of A does *)
BAnswered == \A c \in Conns : Db(c) = "B" => <>(st[c] \in Outcomes)

(* well-formedness: a connection is held by one lane until its answer, and a HANDOFF waits on one channel at a time *)
OneAnswer == /\ \A x \in DBs : hreq[x] # "none" => st[hreq[x]] = "work" /\ Db(hreq[x]) = x
             /\ \A w \in Lanes : wcur[w] # "none" => st[wcur[w]] \in {"work"} \cup Outcomes
             /\ \A c \in Conns : st[c] = "work" => \E w \in Lanes : wcur[w] = c

(* C3: a database holds at most QMax connections in the broker, and a connection is refused for the bound only when
   its own database holds QMax *)
Bound == \A x \in DBs : Cardinality(Pending(x)) <= QMax
NoCrossReject == ~badReject

LaneShape == /\ \A w \in Lanes : (wk[w] = "idle") = (wcur[w] = "none")
             /\ \A w \in Lanes : (wk[w] = "idle") = (wsrv[w] = "none")
             /\ \A w \in Lanes : wcur[w] # "none" => Lane(Db(wcur[w])) = w
             /\ \A v \in Lanes, w \in Lanes : v # w /\ wcur[v] # "none" => wcur[v] # wcur[w]
             /\ \A w \in Lanes : wk[w] \in {"dial", "lock"} => st[wcur[w]] = "work"
HandoffShape == /\ \A w \in Lanes : wk[w] = "handoff" => hreq[wsrv[w]] = wcur[w] \/ st[wcur[w]] \in Outcomes
                /\ \A w \in Lanes : wk[w] = "handoff" => wsrv[w] = Db(wcur[w])
                /\ \A x \in DBs : hreq[x] # "none" => ch[x] = "live"
                /\ \A x \in DBs : hreq[x] # "none" =>
                     \E w \in Lanes : wk[w] = "handoff" /\ wcur[w] = hreq[x] /\ wsrv[w] = x
DialShape == \A x \in DBs : (ch[x] = "dialing") = (dialer[x] # "none")
RecvShape == /\ (recv = "idle") = (recvc = "none")
             /\ recv = "wait" => recvc \in Conns /\ st[recvc] = "new"
OwnServer == Mutant = "none" => \A w \in Lanes : wk[w] # "lock" /\ (wk[w] # "idle" => wsrv[w] = w)

IndInv ==
  /\ TypeOK
  /\ NoCrossWait
  /\ OneAnswer
  /\ Bound
  /\ NoCrossReject
  /\ LaneShape
  /\ HandoffShape
  /\ DialShape
  /\ RecvShape
  /\ OwnServer

\* Apalache: the inductive check over every value of QMax and of Refusing and Slow
CInit == /\ Conns = {"a1", "a2", "b1"} /\ DbA = {"a1", "a2"} /\ Mutant = "none"
         /\ Refusing \in SUBSET {"A", "B"} /\ Slow \in SUBSET {"A", "B"} /\ QMax \in 1..3

\* witnesses
NotRefusedPreAck == ~\E c \in Conns : st[c] = "rejected" /\ \A x \in DBs : x \in Refusing
NotBWhileAStuck == ~\E a \in Conns, b \in Conns : Db(a) = "A" /\ Db(b) = "B" /\ st[a] = "work" /\ st[b] = "handed"
NotLost == ~\E c \in Conns : st[c] = "lost"
\* the run the liveness cfg asks for, to its end: every connection answered (its path test, witness-finished-live)
Finished == \A c \in Conns : st[c] \in Outcomes
NotFinished == ~Finished
=============================================================================
