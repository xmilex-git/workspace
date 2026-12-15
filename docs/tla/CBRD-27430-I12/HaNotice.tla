------------------------------ MODULE HaNotice ------------------------------
(* CBRD-27430, map ticket #680 (I12): HA idle close - the server ends the idle sessions whose broker type its HA
   state refuses, so their drivers reconnect through their altHosts at the next use.

   The design's server-sent notice is the close of the connection (user 2026-12-15, Q1 B): an old JDBC pings
   (check_cas) before a request out of a transaction and reconnects through its altHosts when the ping fails; an
   old CCI resends an out-of-transaction request after reset_connect. A session in a transaction is not touched:
   the reset at its transaction boundary ends it as before (Q3). Only the sessions of a broker type that
   admission_check refuses now (Q4). The server closes a broker's sessions only after that broker acknowledged the
   ADMISSION carrying the verdict (ADMISSION_ACK, Q5 (a)); the sessions of a broker with no channel at once.

   Roles: the HA state changer (admission_changed), the broker's channel reader (Take, Ack), the server's channel
   thread (RecvAck, ChanDown), each session's thread, each driver. Setting a broker's notice and the walk of its
   idle sessions are one step (ha_close_set holds registry_mutex over both; a session's own steps meet the walk's
   per-session CAS in an order that ends as the walk before or after them).
   One broker, one server, one broker type: st = TRUE means the server's admission_check refuses that type now.
   A verdict travels as <<seq, refuses>>; sq numbers the writes.

   Mutant: "none" | "no_ack" (Q5 option (b), not taken: the notice right after the send, no ack waited for)
   | "no_notice" (the code before this change) | "lost_wake" (the session reads the notice before
   it publishes idle) | "close_busy" (the notice closes every session's connection itself) | "no_idle_check"
   (only the wake pass closes: a session registered after it is missed) | "down_waits" (a broker with no channel
   leaves its sessions waiting for an ack) | "close_any" (every notice wakes and ends the idle sessions, an
   admitting one too) | "ack_first" (the broker acks before it stores the verdict) *)
EXTENDS Integers, FiniteSets

CONSTANTS Clients, MaxW, MaxGen, Mutant

\* apalache-type: Clients Set(Str)
\* apalache-type: MaxW Int
\* apalache-type: MaxGen Int
\* apalache-type: Mutant Str
\* apalache-type: st Bool
\* apalache-type: sq Int
\* apalache-type: wl Int
\* apalache-type: hp Str
\* apalache-type: hv Bool
\* apalache-type: hs Int
\* apalache-type: wp Set(<<Int, Bool>>)
\* apalache-type: rp Str
\* apalache-type: rs Int
\* apalache-type: rv Bool
\* apalache-type: cs Int
\* apalache-type: cv Bool
\* apalache-type: ap Set(<<Int, Bool>>)
\* apalache-type: bu Bool
\* apalache-type: gen Int
\* apalache-type: nv Bool
\* apalache-type: ns Int
\* apalache-type: bs Str -> Str
\* apalache-type: dr Str -> Str
\* apalache-type: cq Str -> Int
\* apalache-type: cr Str -> Bool
\* apalache-type: rd Str -> Bool
\* apalache-type: badClose Bool
\* apalache-type: staleAck Bool

VARIABLES st, sq, wl, hp, hv, hs, wp, rp, rs, rv, cs, cv, ap, bu, gen, nv, ns, bs, dr, cq, cr, rd,
          badClose, staleAck

vars == <<st, sq, wl, hp, hv, hs, wp, rp, rs, rv, cs, cv, ap, bu, gen, nv, ns, bs, dr, cq, cr, rd,
          badClose, staleAck>>
srvVars == <<st, sq, wl, hp, hv, hs>>
chanVars == <<wp, rp, rs, rv, cs, cv, ap, bu, gen>>
noticeVars == <<nv, ns>>
cliVars == <<bs, dr, cq, cr, rd, badClose, staleAck>>

(* a driver: busy (a request or a transaction), done (its transaction ended, the thread back at the loop's top),
   pubidle (registry_auto_ready between its idle store and its
   read of the notice), idle (waiting for a request), closed (by the notice), check (reconnected and acked, in the
   session's admission_check), away (refused at the ack, or the broker is not there: its next altHost), postref
   (refused after the ack: JDBC ends its connect with an error) *)
DrStates == {"busy", "done", "pubidle", "idle", "closed", "check", "away", "postref"}
Live(c) == dr[c] \in {"busy", "done", "pubidle", "idle"}
\* @type: (Int, Bool) => <<Int, Bool>>;
Msg(k, v) == <<k, v>>
\* @type: (<<Int, Bool>>, Set(<<Int, Bool>>)) => Bool;
IsFirst(m, set) == \A y \in set : m[1] <= y[1]

Init ==
  \* the sessions were admitted: the server took their type when they came
  /\ st = FALSE /\ sq = 0 /\ wl = MaxW
  /\ hp = "idle" /\ hv = FALSE /\ hs = 0
  \* the channel's HELLO pushed verdict 0, the broker took it and acknowledged it before the sessions came
  /\ wp = {} /\ rp = "idle" /\ rs = 0 /\ rv = FALSE /\ cs = 0 /\ cv = FALSE /\ ap = {}
  /\ bu = TRUE /\ gen = 0
  /\ nv = FALSE /\ ns = 0
  /\ bs = [c \in Clients |-> "busy"]
  \* each session ran a request out of a transaction and its thread is back at the loop's top
  /\ dr = [c \in Clients |-> "done"]
  /\ cq = [c \in Clients |-> 0]
  /\ cr = [c \in Clients |-> TRUE]
  /\ rd = [c \in Clients |-> FALSE]
  /\ badClose = FALSE /\ staleAck = FALSE

(* ---- the notice: ha_close_set ---- *)

(* the broker's notice set to <<k, v>>, then its idle sessions of the type walked under registry_mutex: each is
   CASed idle -> yielded and woken (close_busy: every live session's connection closed by this thread; close_any:
   the walk yields whatever the verdict). The pinned ghosts record the notice a session was ended on. *)
SetNotice(k, v) ==
  /\ nv' = v /\ ns' = k
  /\ IF Mutant = "close_busy" /\ v
       \* dead-ok: `SetNotice`'s `close_busy` branch (mutant `close_busy`).
       THEN /\ dr' = [c \in Clients |-> IF Live(c) THEN "closed" ELSE dr[c]]
            /\ cq' = [c \in Clients |-> IF Live(c) THEN k ELSE cq[c]]
            /\ cr' = [c \in Clients |-> IF Live(c) THEN v ELSE cr[c]]
            /\ badClose' = (badClose \/ \E c \in Clients : dr[c] = "busy")
            /\ bs' = bs
       ELSE IF v \/ Mutant = "close_any"
       THEN /\ bs' = [c \in Clients |-> IF Live(c) /\ bs[c] = "idle" THEN "yielded" ELSE bs[c]]
            /\ cq' = [c \in Clients |-> IF Live(c) /\ bs[c] = "idle" THEN k ELSE cq[c]]
            /\ cr' = [c \in Clients |-> IF Live(c) /\ bs[c] = "idle" THEN v ELSE cr[c]]
            /\ UNCHANGED <<dr, badClose>>
       ELSE UNCHANGED <<bs, dr, cq, cr, badClose>>
  /\ UNCHANGED <<rd, staleAck>>

(* ---- the server's HA state and its push ---- *)

(* css_change_ha_server_state, css_set|unset_ha_repl_delayed, css_notify_ha_log_applier_state,
   css_check_ha_server_state_for_client: the write; one call may write more than once before its push *)
Write ==
  /\ wl > 0
  /\ \E b \in BOOLEAN : st' = b
  /\ sq' = sq + 1
  /\ wl' = wl - 1
  /\ hp' = "push"
  /\ UNCHANGED <<hv, hs>> /\ UNCHANGED chanVars /\ UNCHANGED noticeVars /\ UNCHANGED cliVars

(* admission_changed: under admission_mutex the verdict read and the ADMISSION <<seq, refused>> sent to a live
   channel (AdmissionPush splits read and send and verifies their order for several changers); a broker with no
   channel gets no ADMISSION and sends no ack, and none of its copies can be older: its notice is set in the same
   hold (no_ack: every broker's notice, right after the send) *)
Push ==
  /\ hp = "push"
  /\ hv' = st /\ hs' = sq
  /\ wp' = IF bu THEN wp \cup {Msg(sq, st)} ELSE wp	\* a dead channel takes nothing
  /\ hp' = "idle"
  /\ IF (~bu /\ Mutant \notin {"no_notice", "down_waits"}) \/ Mutant = "no_ack"
       THEN SetNotice(sq, st)
       ELSE UNCHANGED noticeVars /\ UNCHANGED cliVars
  /\ UNCHANGED <<st, sq, wl>> /\ UNCHANGED <<rp, rs, rv, cs, cv, ap, bu, gen>>

(* ---- the broker and the channel ---- *)

(* channel_reader_run: the next ADMISSION read and stored into refused_types (ack_first: acked first) *)
Take ==
  /\ rp = "idle" /\ wp # {}
  /\ \E m \in wp :
       /\ IsFirst(m, wp)
       /\ wp' = wp \ {m}
       /\ rs' = m[1] /\ rv' = m[2]
       /\ IF Mutant = "ack_first"
            \* dead-ok: `Take`'s `ack_first` branch (mutant `ack_first`).
            THEN /\ ap' = IF Mutant = "no_ack" THEN ap ELSE ap \cup {m}
                 /\ UNCHANGED <<cs, cv>>
            ELSE /\ cs' = m[1] /\ cv' = m[2]
                 /\ UNCHANGED ap
  /\ rp' = "ack"
  /\ UNCHANGED <<bu, gen>> /\ UNCHANGED srvVars /\ UNCHANGED noticeVars /\ UNCHANGED cliVars

(* channel_reader_run: the ADMISSION_ACK <<seq>> sent back (ack_first: the store now) *)
Ack ==
  /\ rp = "ack"
  /\ IF Mutant = "ack_first"
       \* dead-ok: `Ack`'s `ack_first` branch (mutant `ack_first`).
       THEN cs' = rs /\ cv' = rv /\ UNCHANGED ap
       ELSE /\ ap' = IF Mutant = "no_ack" THEN ap ELSE ap \cup {Msg(rs, rv)}
            /\ UNCHANGED <<cs, cv>>
  /\ rp' = "idle"
  /\ UNCHANGED <<wp, rs, rv, bu, gen>> /\ UNCHANGED srvVars /\ UNCHANGED noticeVars /\ UNCHANGED cliVars

(* the server's channel thread takes the ADMISSION_ACK: ha_close_set with that verdict *)
RecvAck ==
  /\ ap # {}
  /\ \E m \in ap :
       /\ IsFirst(m, ap)
       /\ ap' = ap \ {m}
       /\ IF Mutant = "no_notice"
            \* dead-ok: `RecvAck`'s `no_notice` branch (mutant `no_notice`).
            THEN UNCHANGED noticeVars /\ UNCHANGED cliVars
            ELSE SetNotice(m[1], m[2])
  /\ UNCHANGED <<wp, rp, rs, rv, cs, cv, bu, gen>> /\ UNCHANGED srvVars

(* the broker stops (or its channel dies): the server's channel thread ends. A driver cannot come back through
   this broker until it runs again, so the channel's end sets the notice to the verdict of now (under
   admission_mutex, when the broker has no other live channel). The server's channel thread reads to the end of the
   stream: an ADMISSION_ACK the broker sent before it died is taken (RecvAck) before the end. *)
ChanDown ==
  /\ bu /\ gen < MaxGen /\ ap = {}
  /\ bu' = FALSE
  /\ gen' = gen + 1
  /\ wp' = {} /\ rp' = "idle"
  /\ UNCHANGED ap
  /\ IF Mutant \notin {"no_notice", "down_waits"}
       THEN SetNotice(sq, st)
       \* dead-ok: `ChanDown`'s branch without a verdict (mutants `no_notice`, `down_waits`).
       ELSE UNCHANGED noticeVars /\ UNCHANGED cliVars
  /\ UNCHANGED <<rs, rv, cs, cv>> /\ UNCHANGED srvVars

(* the broker runs again: its new channel's HELLO pushes the verdict of now and the broker publishes the channel
   only after it took it (AdmissionPush C1); that ADMISSION is acknowledged as any other *)
ChanUp ==
  /\ ~bu
  /\ bu' = TRUE
  /\ cs' = sq /\ cv' = st
  /\ ap' = IF Mutant = "no_ack" THEN {} ELSE {Msg(sq, st)}
  /\ UNCHANGED <<wp, rp, rs, rv, gen>> /\ UNCHANGED srvVars /\ UNCHANGED noticeVars /\ UNCHANGED cliVars

(* ---- a session's thread and its driver ---- *)

(* the request ends: a commit or a rollback on a server that refuses the session's type has the boundary reset
   (xtran_should_connection_reset, the HA state read there) end the connection, as before this change (Q3): not the
   notice's close, so no ghost of it. A request with no transaction boundary (check_cas), or one on a server that takes
   the type, brings the thread back to the loop's top. *)
EndTran(c) ==
  /\ dr[c] = "busy"
  /\ \/ /\ st
        /\ dr' = [dr EXCEPT ![c] = "closed"]
        /\ cq' = [cq EXCEPT ![c] = 0] /\ cr' = [cr EXCEPT ![c] = TRUE]
     \/ dr' = [dr EXCEPT ![c] = "done"] /\ UNCHANGED <<cq, cr>>
  /\ UNCHANGED <<bs, rd, badClose, staleAck>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars
  /\ UNCHANGED noticeVars

(* at the loop's top with nothing tied to the connection (connection_is_detachable): registry_auto_ready publishes
   idle. Mutant lost_wake reads the notice here, before the idle store of IdleCheck. *)
EndReq(c) ==
  /\ dr[c] = "done"
  /\ dr' = [dr EXCEPT ![c] = "pubidle"]
  /\ IF Mutant = "lost_wake"
       \* dead-ok: `EndReq`'s `lost_wake` read (mutant `lost_wake`).
       THEN bs' = bs /\ rd' = [rd EXCEPT ![c] = nv]
       ELSE bs' = [bs EXCEPT ![c] = "idle"] /\ rd' = rd
  /\ UNCHANGED <<cq, cr, badClose, staleAck>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars
  /\ UNCHANGED noticeVars

(* registry_auto_ready: the broker's notice read after the idle store; a refusing one yields the session *)
IdleCheck(c) ==
  /\ dr[c] = "pubidle"
  /\ IF Mutant = "lost_wake"
       THEN IF rd[c]
              \* dead-ok: `IdleCheck`'s `lost_wake` branch (mutant `lost_wake`).
              THEN /\ bs' = [bs EXCEPT ![c] = "yielded"]
                   /\ cq' = [cq EXCEPT ![c] = ns] /\ cr' = [cr EXCEPT ![c] = nv]
              ELSE bs' = [bs EXCEPT ![c] = "idle"] /\ UNCHANGED <<cq, cr>>
       ELSE IF nv /\ bs[c] = "idle" /\ Mutant # "no_idle_check"
              THEN /\ bs' = [bs EXCEPT ![c] = "yielded"]
                   /\ cq' = [cq EXCEPT ![c] = ns] /\ cr' = [cr EXCEPT ![c] = nv]
              ELSE UNCHANGED <<bs, cq, cr>>
  /\ dr' = [dr EXCEPT ![c] = "idle"]
  /\ UNCHANGED <<rd, badClose, staleAck>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars /\ UNCHANGED noticeVars

(* the driver's next request: registry_auto_begin_request CASes idle -> busy; a yielded session drops the unread
   request and closes (cas_network.c registry_auto_is_yielded) *)
BeginReq(c) ==
  /\ dr[c] = "idle" /\ bs[c] \in {"idle", "yielded"}
  /\ IF bs[c] = "idle"
       THEN bs' = [bs EXCEPT ![c] = "busy"] /\ dr' = [dr EXCEPT ![c] = "busy"]
       ELSE bs' = bs /\ dr' = [dr EXCEPT ![c] = "closed"]
  /\ UNCHANGED <<cq, cr, rd, badClose, staleAck>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars
  /\ UNCHANGED noticeVars

(* the woken session thread sees yielded and closes the connection *)
Close(c) ==
  /\ dr[c] = "idle" /\ bs[c] = "yielded"
  /\ dr' = [dr EXCEPT ![c] = "closed"]
  /\ UNCHANGED <<bs, cq, cr, rd, badClose, staleAck>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars
  /\ UNCHANGED noticeVars

(* the driver's next use: check_cas fails (JDBC) or the request fails (CCI); it connects again to this host's
   broker, which acks or refuses on its copy (brd_park_client / no_server_admits); no broker: the next altHost *)
Park(c) ==
  /\ dr[c] = "closed"
  /\ IF ~bu \/ cv
       THEN dr' = [dr EXCEPT ![c] = "away"] /\ staleAck' = staleAck
       ELSE dr' = [dr EXCEPT ![c] = "check"] /\ staleAck' = (staleAck \/ cs < cq[c])
  /\ UNCHANGED <<bs, cq, cr, rd, badClose>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars /\ UNCHANGED noticeVars

(* driver_session's admission_check on the verdict of now, then the session registers. The HANDOFF travels on the
   channel behind the acks the broker sent before it, so the server's channel thread takes those first; an ack sent
   after it ends the same way before or after the admission (a busy session is not walked). *)
Admit(c) ==
  /\ dr[c] = "check" /\ ap = {}
  /\ IF st
       THEN dr' = [dr EXCEPT ![c] = "postref"] /\ UNCHANGED <<bs, cq, cr>>
       ELSE /\ dr' = [dr EXCEPT ![c] = "done"]	\* its first request out of a transaction done
            /\ bs' = [bs EXCEPT ![c] = "busy"]
            /\ cq' = [cq EXCEPT ![c] = 0] /\ cr' = [cr EXCEPT ![c] = TRUE]
  /\ UNCHANGED <<rd, badClose, staleAck>> /\ UNCHANGED srvVars /\ UNCHANGED chanVars /\ UNCHANGED noticeVars

(* every driver gone to another host or refused, nothing left to do: stutter (P8) *)
Done ==
  /\ \A c \in Clients : dr[c] \in {"away", "postref"}
  /\ UNCHANGED vars

Next ==
  \/ Push \/ Take \/ Ack \/ RecvAck
  \/ \E c \in Clients : EndReq(c) \/ IdleCheck(c) \/ Close(c) \/ Park(c) \/ Admit(c)
  \/ Write \/ ChanDown \/ ChanUp
  \/ \E c \in Clients : EndTran(c) \/ BeginReq(c)
  \/ Done

Spec == Init /\ [][Next]_vars
(* each system step on its own: one thread's steady progress (a session's IdleCheck) does not excuse another's.
   The environment - HA writes, the broker's stop and start, the drivers' requests and their transactions' ends -
   gets no fairness. *)
FairSpec ==
  /\ Spec
  /\ WF_vars(Push) /\ WF_vars(Take) /\ WF_vars(Ack) /\ WF_vars(RecvAck)
  /\ \A c \in Clients : WF_vars(EndReq(c)) /\ WF_vars(IdleCheck(c)) /\ WF_vars(Close(c)) /\ WF_vars(Park(c))
                       /\ WF_vars(Admit(c))

(* ---- properties ---- *)

TypeOK ==
  /\ st \in BOOLEAN /\ sq \in Int /\ wl \in Int /\ sq >= 0 /\ sq <= MaxW /\ wl >= 0 /\ wl <= MaxW
  /\ hp \in {"idle", "push"} /\ hv \in BOOLEAN /\ hs \in Int /\ hs >= 0 /\ hs <= MaxW
  /\ wp \in SUBSET ((0..MaxW) \X BOOLEAN)
  /\ rp \in {"idle", "ack"} /\ rs \in Int /\ rs >= 0 /\ rs <= MaxW /\ rv \in BOOLEAN
  /\ cs \in Int /\ cs >= 0 /\ cs <= MaxW /\ cv \in BOOLEAN
  /\ ap \in SUBSET ((0..MaxW) \X BOOLEAN)
  /\ bu \in BOOLEAN /\ gen \in Int /\ gen >= 0 /\ gen <= MaxGen
  /\ nv \in BOOLEAN /\ ns \in Int /\ ns >= 0 /\ ns <= MaxW
  /\ bs \in [Clients -> {"busy", "idle", "yielded"}]
  /\ dr \in [Clients -> DrStates]
  /\ cq \in [Clients -> Int] /\ \A c \in Clients : cq[c] >= 0 /\ cq[c] <= MaxW
  /\ cr \in [Clients -> BOOLEAN] /\ rd \in [Clients -> BOOLEAN]
  /\ badClose \in BOOLEAN /\ staleAck \in BOOLEAN

(* C1: the notice ends only an idle session: no request read and left unanswered, no transaction lost *)
NoBusyClose == ~badClose
(* C2: a session the notice ends was ended on a verdict that refuses its type *)
CloseOnRefusal == \A c \in Clients : bs[c] = "yielded" \/ dr[c] = "closed" => cr[c]
(* C4: a driver the notice ended is not acked by its broker on a copy older than the verdict that ended it *)
NoStaleAck == ~staleAck

(* C3: once the state settles on a refusal, every idle session of the type ends *)
Settled == wl = 0 /\ hp = "idle" /\ wp = {} /\ rp = "idle" /\ ap = {}
IdleEnds == \A c \in Clients : (Settled /\ st /\ dr[c] \in {"pubidle", "idle"}) ~> dr[c] \notin {"pubidle", "idle"}

(* ---- the inductive invariant (Mutant "none") ---- *)

InvCount == sq + wl = MaxW /\ hs <= sq /\ ns <= sq /\ cs <= sq /\ rs <= sq
InvWire ==
  /\ \A m \in wp : m[1] >= cs /\ m[1] <= sq
  /\ \A m \in ap : m[1] <= cs
  /\ ~bu => wp = {} /\ ap = {} /\ rp = "idle"
  /\ rp = "ack" => rs = cs /\ rv = cv
  /\ \A m \in wp \cup ap : m[1] = sq => m[2] = st
  /\ cs = sq => cv = st
(* the notice is never ahead of the broker's copy while the broker runs *)
InvNotice ==
  /\ bu => ns <= cs
  /\ \A m \in ap : m[1] >= ns
(* a session the notice ended carries a verdict no newer than the notice *)
InvSession ==
  \A c \in Clients :
    /\ dr[c] \in {"busy", "done"} => bs[c] = "busy"
    /\ dr[c] \in {"pubidle", "idle"} => bs[c] \in {"idle", "yielded"}
    /\ bs[c] = "yielded" \/ dr[c] \in {"closed", "check", "away", "postref"} => cq[c] <= ns

IndInv ==
  /\ TypeOK
  /\ NoBusyClose
  /\ CloseOnRefusal
  /\ NoStaleAck
  /\ InvCount
  /\ InvWire
  /\ InvNotice
  /\ InvSession

(* witnesses *)
NotClosed == \A c \in Clients : dr[c] # "closed"
NotAway == \A c \in Clients : ~(dr[c] = "away" /\ cq[c] > 0)
NotPostRefused == \A c \in Clients : dr[c] # "postref"
NotClosedWhileDown == \A c \in Clients : ~(dr[c] = "closed" /\ ~bu)
(* the run of HaNotice.liveness to its end: the state settled on a refusal and no session of the type idle *)
Finished == Settled /\ st /\ \A c \in Clients : dr[c] \notin {"pubidle", "idle"}
NotFinished == ~Finished

(* Apalache: the verdict numbers range over 0..MaxW, a finite set only for a fixed MaxW (P59); MaxGen is free *)
CInit == Clients = {"c1", "c2"} /\ MaxW = 4 /\ MaxGen \in Nat /\ Mutant = "none"
=============================================================================
