--------------------------- MODULE AdmissionPush ---------------------------
(* CBRD-27430, map ticket #650: a broker turns a driver away where the driver waits for the ack of its header
   when no server of its host would take a session of its type.

   A driver goes to its next altHost only on a refusal in the place of that ack (JDBC ends its connect on any
   error after it). The broker reads the database name after the ack, so it must know before: every server
   tells every broker channel which broker types it refuses in its HA state (ADMISSION) - once after HELLO_ACK
   and again whenever the HA state or the replication delay changes. The broker keeps the last one per channel.
   The session's own admission check (HaGate's Admit) stays: the broker's copy may be older than the state.

   Roles: per server its state changers (the heartbeat thread, an unregistering session, the log thread that
   sees the replication delay) and the channel thread of the broker's channel; the broker's channel reader and
   its receiver thread (Park); clients.

   st[s] = TRUE: server s refuses the broker's type now (admission_check over the HA state, HaGate's table).
   The wire of a channel is two slots (qa the head, qb behind it, qn used): a full wire blocks the sender.

   Mutant: "none" | "no_push" | "no_mutex" | "no_hello_push" | "hello_no_mutex" | "no_backstop"
           | "any_refuse" | "no_dial" *)
EXTENDS Naturals, FiniteSets

CONSTANTS Servers, Changers, Clients, MaxW, MaxGen, Mutant

\* apalache-type: Servers Set(Str)
\* apalache-type: Changers Set(Str)
\* apalache-type: Clients Set(Str)
\* apalache-type: MaxW Int
\* apalache-type: MaxGen Int
\* apalache-type: Mutant Str
\* apalache-type: up Str -> Bool
\* apalache-type: st Str -> Bool
\* apalache-type: wl Int
\* apalache-type: pc Str -> (Str -> Str)
\* apalache-type: val Str -> (Str -> Bool)
\* apalache-type: tg Str -> (Str -> Bool)
\* apalache-type: mx Str -> Str
\* apalache-type: gen Str -> Int
\* apalache-type: ch Str -> Str
\* apalache-type: hv Str -> Bool
\* apalache-type: qa Str -> Bool
\* apalache-type: qb Str -> Bool
\* apalache-type: qn Str -> Int
\* apalache-type: cache Str -> Bool
\* apalache-type: cl Str -> Str
\* apalache-type: cd Str -> Str
\* apalache-type: badAdmit Bool
\* apalache-type: falseRef Bool
\* apalache-type: falseNoSrv Bool

VARIABLES up, st, wl, pc, val, tg, mx, gen, ch, hv, qa, qb, qn, cache, cl, cd, badAdmit, falseRef, falseNoSrv

vars == <<up, st, wl, pc, val, tg, mx, gen, ch, hv, qa, qb, qn, cache, cl, cd, badAdmit, falseRef, falseNoSrv>>
srvVars == <<up, st, wl, pc, val, tg, mx>>
chanVars == <<gen, ch, hv, qa, qb, qn, cache>>
cliVars == <<cl, cd, badAdmit, falseRef, falseNoSrv>>

ChStates == {"none", "dialed", "acked", "hsend", "ready", "pub"}
(* the channel thread set hello_done: the changers' broadcasts reach the channel *)
Hd(s) == ch[s] \in {"acked", "hsend", "ready", "pub"}
(* nothing of server s is on its way to the broker's copy *)
Quiet(s) == up[s] /\ ch[s] = "pub" /\ qn[s] = 0 /\ \A t \in Changers : pc[s][t] = "idle"

Init ==
  /\ up \in [Servers -> BOOLEAN]
  /\ st \in [Servers -> BOOLEAN]
  /\ wl = MaxW
  /\ pc = [s \in Servers |-> [t \in Changers |-> "idle"]]
  /\ val = [s \in Servers |-> [t \in Changers |-> FALSE]]
  /\ tg = [s \in Servers |-> [t \in Changers |-> FALSE]]
  /\ mx = [s \in Servers |-> "free"]
  /\ gen = [s \in Servers |-> 0]
  /\ ch = [s \in Servers |-> "none"]
  /\ hv = [s \in Servers |-> FALSE]
  /\ qa = [s \in Servers |-> FALSE]
  /\ qb = [s \in Servers |-> FALSE]
  /\ qn = [s \in Servers |-> 0]
  /\ cache = [s \in Servers |-> FALSE]
  /\ cl = [c \in Clients |-> "new"]
  /\ cd \in [Clients -> Servers]
  /\ badAdmit = FALSE /\ falseRef = FALSE /\ falseNoSrv = FALSE

(* ---- the server: a state change, then its push ---- *)

(* css_transit_ha_server_state / css_change_ha_server_state (force) / css_set|unset_ha_repl_delayed: the write.
   One call may write more than once before its push, and a write may leave the verdict as it was. *)
Write(s, t) ==
  /\ up[s] /\ pc[s][t] \in {"idle", "push"} /\ wl > 0
  /\ \E b \in BOOLEAN : st' = [st EXCEPT ![s] = b]
  /\ wl' = wl - 1
  /\ pc' = [pc EXCEPT ![s][t] = IF Mutant = "no_push" THEN "idle" ELSE "push"]
  /\ UNCHANGED <<up, val, tg, mx>> /\ UNCHANGED chanVars /\ UNCHANGED cliVars

(* admission_changed: admission_mutex taken, the channels with hello_done listed, the state read *)
LockRead(s, t) ==
  /\ pc[s][t] = "push"
  /\ mx[s] = "free" \/ Mutant = "no_mutex"
  /\ val' = [val EXCEPT ![s][t] = st[s]]
  /\ tg' = [tg EXCEPT ![s][t] = Hd(s)]
  /\ pc' = [pc EXCEPT ![s][t] = "send"]
  /\ mx' = IF Mutant = "no_mutex" THEN mx ELSE [mx EXCEPT ![s] = t]
  /\ UNCHANGED <<up, st, wl>> /\ UNCHANGED chanVars /\ UNCHANGED cliVars

Enq(s, v) ==
  /\ qn[s] < 2
  /\ qn' = [qn EXCEPT ![s] = qn[s] + 1]
  /\ qa' = IF qn[s] = 0 THEN [qa EXCEPT ![s] = v] ELSE qa
  /\ qb' = IF qn[s] = 1 THEN [qb EXCEPT ![s] = v] ELSE qb

(* admission_changed: the ADMISSION sent to the listed channels (a dead one takes nothing), the mutex released *)
Send(s, t) ==
  /\ pc[s][t] = "send"
  /\ IF tg[s][t]
       THEN Enq(s, val[s][t])
       ELSE UNCHANGED <<qa, qb, qn>>
  /\ pc' = [pc EXCEPT ![s][t] = "idle"]
  /\ tg' = [tg EXCEPT ![s][t] = FALSE]
  /\ mx' = IF mx[s] = t THEN [mx EXCEPT ![s] = "free"] ELSE mx
  /\ UNCHANGED <<up, st, wl, val, gen, ch, hv, cache>> /\ UNCHANGED cliVars

(* ---- a channel: dial, HELLO, the first ADMISSION, publication ---- *)

(* channel_get_or_dial: connect and HELLO *)
Dial(s) ==
  /\ up[s] /\ ch[s] = "none"
  /\ ch' = [ch EXCEPT ![s] = "dialed"]
  /\ UNCHANGED <<gen, hv, qa, qb, qn, cache>> /\ UNCHANGED srvVars /\ UNCHANGED cliVars

(* channel_thread_run HELLO: HELLO_ACK sent, hello_done set *)
HelloAck(s) ==
  /\ ch[s] = "dialed"
  /\ ch' = [ch EXCEPT ![s] = IF Mutant = "no_hello_push" THEN "ready" ELSE "acked"]
  /\ UNCHANGED <<gen, hv, qa, qb, qn, cache>> /\ UNCHANGED srvVars /\ UNCHANGED cliVars

(* channel_thread_run HELLO: admission_mutex taken, the state read *)
HLockRead(s) ==
  /\ ch[s] = "acked"
  /\ mx[s] = "free" \/ Mutant = "hello_no_mutex"
  /\ hv' = [hv EXCEPT ![s] = st[s]]
  /\ ch' = [ch EXCEPT ![s] = "hsend"]
  /\ mx' = IF Mutant = "hello_no_mutex" THEN mx ELSE [mx EXCEPT ![s] = "hello"]
  /\ UNCHANGED <<up, st, wl, pc, val, tg, gen, qa, qb, qn, cache>> /\ UNCHANGED cliVars

(* channel_thread_run HELLO: the ADMISSION sent, the mutex released *)
HSend(s) ==
  /\ ch[s] = "hsend"
  /\ Enq(s, hv[s])
  /\ ch' = [ch EXCEPT ![s] = "ready"]
  /\ mx' = IF mx[s] = "hello" THEN [mx EXCEPT ![s] = "free"] ELSE mx
  /\ UNCHANGED <<up, st, wl, pc, val, tg, gen, hv, cache>> /\ UNCHANGED cliVars

(* channel_get_or_dial: the RESYNC_REPLY came, so the reader has taken all the server sent before it; the channel
   goes into the broker's table *)
Publish(s) ==
  /\ ch[s] = "ready" /\ qn[s] = 0
  /\ ch' = [ch EXCEPT ![s] = "pub"]
  /\ UNCHANGED <<gen, hv, qa, qb, qn, cache>> /\ UNCHANGED srvVars /\ UNCHANGED cliVars

(* channel_reader_run: one ADMISSION into the channel's refused_types *)
Deliver(s) ==
  /\ Hd(s) /\ qn[s] > 0
  /\ cache' = [cache EXCEPT ![s] = qa[s]]
  /\ qa' = [qa EXCEPT ![s] = IF qn[s] = 2 THEN qb[s] ELSE FALSE]
  /\ qb' = [qb EXCEPT ![s] = FALSE]
  /\ qn' = [qn EXCEPT ![s] = qn[s] - 1]
  /\ UNCHANGED <<gen, ch, hv>> /\ UNCHANGED srvVars /\ UNCHANGED cliVars

DropChan(s) ==
  /\ ch' = [ch EXCEPT ![s] = "none"]
  /\ gen' = [gen EXCEPT ![s] = gen[s] + 1]
  /\ hv' = [hv EXCEPT ![s] = FALSE]
  /\ qa' = [qa EXCEPT ![s] = FALSE] /\ qb' = [qb EXCEPT ![s] = FALSE] /\ qn' = [qn EXCEPT ![s] = 0]
  /\ cache' = [cache EXCEPT ![s] = FALSE]

(* the channel dies (the broker restarts, a protocol violation): its channel thread ends, and a changer that
   listed it sends into a closed descriptor *)
ChanDie(s) ==
  /\ ch[s] # "none" /\ gen[s] < MaxGen
  /\ DropChan(s)
  /\ mx' = IF mx[s] = "hello" THEN [mx EXCEPT ![s] = "free"] ELSE mx
  /\ tg' = [tg EXCEPT ![s] = [t \in Changers |-> FALSE]]
  /\ UNCHANGED <<up, st, wl, pc, val>> /\ UNCHANGED cliVars

(* the server stops: its threads go. A channel the broker has in its table stays there, with what is on its
   wire, until the broker's reader sees the end (Notice). *)
Stop(s) ==
  /\ up[s] /\ gen[s] < MaxGen
  /\ up' = [up EXCEPT ![s] = FALSE]
  /\ IF ch[s] = "pub"
       THEN gen' = [gen EXCEPT ![s] = gen[s] + 1] /\ UNCHANGED <<ch, hv, qa, qb, qn, cache>>
       ELSE DropChan(s)
  /\ pc' = [pc EXCEPT ![s] = [t \in Changers |-> "idle"]]
  /\ val' = [val EXCEPT ![s] = [t \in Changers |-> FALSE]]
  /\ tg' = [tg EXCEPT ![s] = [t \in Changers |-> FALSE]]
  /\ mx' = [mx EXCEPT ![s] = "free"]
  /\ UNCHANGED <<st, wl>> /\ UNCHANGED cliVars

(* channel_reader_run's end: the channel of a stopped server leaves the broker's table *)
Notice(s) ==
  /\ ~up[s] /\ ch[s] = "pub"
  /\ ch' = [ch EXCEPT ![s] = "none"]
  /\ hv' = [hv EXCEPT ![s] = FALSE]
  /\ qa' = [qa EXCEPT ![s] = FALSE] /\ qb' = [qb EXCEPT ![s] = FALSE] /\ qn' = [qn EXCEPT ![s] = 0]
  /\ cache' = [cache EXCEPT ![s] = FALSE]
  /\ gen' = gen
  /\ UNCHANGED srvVars /\ UNCHANGED cliVars

(* it starts again, in whatever state its boot gives it *)
Start(s) ==
  /\ ~up[s] /\ ch[s] = "none"
  /\ up' = [up EXCEPT ![s] = TRUE]
  /\ \E b \in BOOLEAN : st' = [st EXCEPT ![s] = b]
  /\ UNCHANGED <<wl, pc, val, tg, mx>> /\ UNCHANGED chanVars /\ UNCHANGED cliVars

(* ---- the broker's receiver thread and the session ---- *)

Live == {s \in Servers : ch[s] = "pub"}

(* brd_park_client / no_server_admits with a channel: the ack, or the refusal in its place *)
Park(c) ==
  /\ cl[c] = "new" /\ Live # {}
  /\ LET refuse == IF Mutant = "any_refuse" THEN \E s \in Live : cache[s] ELSE \A s \in Live : cache[s]
     IN IF refuse
          THEN /\ cl' = [cl EXCEPT ![c] = "ackref"]
               /\ falseRef' = (falseRef \/ \E s \in Live : Quiet(s) /\ ~st[s])
               /\ cd' = cd
          ELSE /\ cl' = [cl EXCEPT ![c] = "acked"]
               /\ \E d \in Servers : cd' = [cd EXCEPT ![c] = d]
               /\ falseRef' = falseRef
  /\ UNCHANGED <<badAdmit, falseNoSrv>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars

(* no_server_admits without a channel: the listening servers were dialed (Dial .. Publish) and none answered *)
ParkNoChan(c) ==
  /\ cl[c] = "new" /\ Live = {}
  /\ (\A s \in Servers : ~up[s]) \/ Mutant = "no_dial"
  /\ cl' = [cl EXCEPT ![c] = "ackref0"]
  /\ falseNoSrv' = (falseNoSrv \/ \E s \in Servers : up[s])
  /\ UNCHANGED <<cd, badAdmit, falseRef>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars

(* brd_dispatch_job, then driver_session's admission_check on the state of now; no server: -677 after the ack *)
Admit(c) ==
  /\ cl[c] = "acked"
  /\ LET d == cd[c]
     IN \/ /\ ~up[d]
           /\ cl' = [cl EXCEPT ![c] = "nosrv"]
           /\ badAdmit' = badAdmit
        \/ /\ ch[d] = "pub"
           /\ IF st[d] /\ Mutant # "no_backstop"
                THEN cl' = [cl EXCEPT ![c] = "postref"] /\ badAdmit' = badAdmit
                ELSE cl' = [cl EXCEPT ![c] = "in"] /\ badAdmit' = (badAdmit \/ st[d])
  /\ UNCHANGED <<cd, falseRef, falseNoSrv>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars

(* the driver connects again *)
Retry(c) ==
  /\ cl[c] \in {"ackref", "ackref0", "postref", "nosrv", "in"}
  /\ cl' = [cl EXCEPT ![c] = "new"]
  /\ UNCHANGED <<cd, badAdmit, falseRef, falseNoSrv>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars

Sys ==
  \/ \E s \in Servers, t \in Changers : LockRead(s, t) \/ Send(s, t)
  \/ \E s \in Servers : HLockRead(s) \/ HSend(s) \/ Deliver(s)

Next ==
  \/ Sys
  \/ \E s \in Servers, t \in Changers : Write(s, t)
  \/ \E s \in Servers : Dial(s) \/ HelloAck(s) \/ Publish(s) \/ ChanDie(s) \/ Stop(s) \/ Notice(s) \/ Start(s)
  \/ \E c \in Clients : Park(c) \/ ParkNoChan(c) \/ Admit(c) \/ Retry(c)

Spec == Init /\ [][Next]_vars
FairSpec == Spec /\ WF_vars(Sys)

(* ---- properties ---- *)

TypeOK ==
  /\ up \in [Servers -> BOOLEAN] /\ st \in [Servers -> BOOLEAN]
  /\ wl \in 0..MaxW
  /\ pc \in [Servers -> [Changers -> {"idle", "push", "send"}]]
  /\ val \in [Servers -> [Changers -> BOOLEAN]] /\ tg \in [Servers -> [Changers -> BOOLEAN]]
  /\ gen \in [Servers -> Nat] /\ \A s \in Servers : gen[s] <= MaxGen
  /\ mx \in [Servers -> Changers \cup {"free", "hello"}]
  /\ ch \in [Servers -> ChStates]
  /\ hv \in [Servers -> BOOLEAN] /\ qa \in [Servers -> BOOLEAN] /\ qb \in [Servers -> BOOLEAN]
  /\ qn \in [Servers -> {0, 1, 2}]
  /\ cache \in [Servers -> BOOLEAN]
  /\ cl \in [Clients -> {"new", "ackref", "ackref0", "acked", "postref", "nosrv", "in"}]
  /\ cd \in [Clients -> Servers]
  /\ badAdmit \in BOOLEAN /\ falseRef \in BOOLEAN /\ falseNoSrv \in BOOLEAN

(* C1: with nothing on its way, the broker's copy is the server's verdict *)
QuietAgree == \A s \in Servers : Quiet(s) => cache[s] = st[s]
(* C2: no session is set up on a server that refuses its type *)
NoBadAdmit == ~badAdmit
(* C3: no refusal at the ack while a server whose copy is settled takes the type, or while a server is up and
   the broker has no channel *)
NoFalseRefusal == ~falseRef /\ ~falseNoSrv
(* C4: the copies settle on the verdicts *)
Converges == <>[](\A s \in Servers : up[s] /\ ch[s] = "pub" => cache[s] = st[s])

(* the value the broker's copy ends on once what was read and sent is delivered *)
Eff(s) ==
  IF \E t \in Changers : pc[s][t] = "send" /\ tg[s][t]
    THEN \E t \in Changers : pc[s][t] = "send" /\ tg[s][t] /\ val[s][t]
    ELSE IF qn[s] = 2 THEN qb[s] ELSE IF qn[s] = 1 THEN qa[s] ELSE cache[s]

InvMutex ==
  \A s \in Servers :
    /\ \A t \in Changers : pc[s][t] = "send" <=> mx[s] = t
    /\ ch[s] = "hsend" <=> mx[s] = "hello"
InvDown ==
  \A s \in Servers : ~up[s] => ch[s] \in {"none", "pub"} /\ mx[s] = "free" /\ \A t \in Changers : pc[s][t] = "idle"
InvWire ==
  \A s \in Servers :
    /\ ch[s] \in {"none", "dialed"} => qn[s] = 0 /\ ~cache[s]
    /\ qn[s] < 2 => ~qb[s]
    /\ qn[s] = 0 => ~qa[s]
(* a changer that listed the channels holds the mutex, so the channel's first ADMISSION is not past it *)
InvListed ==
  \A s \in Servers : \A t \in Changers :
    /\ pc[s][t] = "send" /\ ch[s] \in {"hsend", "ready", "pub"} => tg[s][t]
    /\ tg[s][t] => pc[s][t] = "send" /\ Hd(s)
(* a value read and not the state means the state's writer has its push ahead (a stopped server has no state) *)
InvFresh ==
  \A s \in Servers :
    /\ up[s] /\ ch[s] \in {"ready", "pub"} /\ Eff(s) # st[s] => \E t \in Changers : pc[s][t] = "push"
    /\ ch[s] = "hsend" /\ hv[s] # st[s] => \E t \in Changers : pc[s][t] = "push"

IndInv ==
  /\ TypeOK
  /\ QuietAgree
  /\ NoBadAdmit
  /\ NoFalseRefusal
  /\ InvMutex
  /\ InvDown
  /\ InvWire
  /\ InvListed
  /\ InvFresh

(* witnesses *)
NotAckRefused == \A c \in Clients : cl[c] # "ackref"
NotNoServerRefused == \A c \in Clients : cl[c] # "ackref0"
NotPostAckRefused == \A c \in Clients : cl[c] # "postref"
NotAdmitted == \A c \in Clients : cl[c] # "in"
NotAckedThenNoServer == \A c \in Clients : cl[c] # "nosrv"
(* a broker with two servers acks while one of them refuses: the refusal of that database comes after the ack *)
NotOneOfTwoRefuses == ~(\E c \in Clients : cl[c] = "postref" /\ \E s \in Live : ~cache[s] /\ Quiet(s) /\ Quiet(cd[c]))

(* the run of AdmissionPush.liveness to its end: every write pushed and delivered, the copies equal to the states *)
Finished ==
  /\ wl = 0
  /\ \A s \in Servers : up[s] /\ ch[s] = "pub" /\ qn[s] = 0 /\ (\A t \in Changers : pc[s][t] = "idle") /\ cache[s] = st[s]
NotFinished == ~Finished

CInit == Servers = {"s1", "s2"} /\ Changers = {"t1", "t2"} /\ Clients = {"c1"} /\ MaxW \in Nat /\ MaxGen \in Nat
         /\ Mutant = "none"
=============================================================================
