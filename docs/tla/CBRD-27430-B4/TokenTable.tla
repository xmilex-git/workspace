------------------------------ MODULE TokenTable ------------------------------
(* CBRD-27430 B4: one broker in front of several databases.

   A session's token is drawn at random by its server until none of its live sessions has it (ADR 0084; ADR 0064's
   thread id before). Servers draw apart, so a session of another server may get a token a live session has, or one
   the broker still holds for an ended session (its SESSION_END unread, or its server gone and the channel's death not
   seen yet), and so may a later session of the same server. The model lets a server give a new session any
   token none of its live sessions has, which makes equal tokens the common case instead of the rare one. The broker keeps one token table and one slot count
   (MAX_NUM_APPL_SERVER) for all databases; an entry belongs to the channel that admitted it. A database's SESSION_END, its channel's death and
   a query cancel must reach that database's entry only, and the slot count must bound the broker's sessions
   over all databases, also after the broker restarted and before a client asked for some database again.

   The wire order of one channel (HANDOFF_ACK, SESSION_END, RESYNC_REPLY as its reader applies them), the
   channel generations of one database and the descriptor lifetimes are the B1a model (Handoff.tla). Here a
   server's message reaches the broker in the step that sends it when the database's channel is in sync, and
   one database has one channel at a time.

   Roles: the broker's dispatch thread (one job at a time), its receiver's cancel helper, ND servers, the
   environment (crash, restart, a server that does not answer, a channel the broker gives up, broker restart).

   Constants:
     ND, NT, NP   databases, token values, client ports
     NSid         session ids a server gives (0 = a driver below PROTOCOL_V13: no id is asked of it)
     Max*         bounds of the environment
     MaxOther     sessions other brokers and DIRECT_CONNECT clients start on the servers
     Mutant       "none" | "no_resync" | "map_overwrite" | "end_any_db" | "drop_all" | "cancel_first"
                  | "no_sid_check" | "no_port_check" | "no_taken_check" *)
EXTENDS Integers, FiniteSets

CONSTANTS ND, NT, NP, NSid, MaxConn, MaxCrash, MaxBR, MaxKill, MaxHang, MaxCancel, MaxOther, Mutant

\* apalache-type: ND Int
\* apalache-type: NT Int
\* apalache-type: NP Int
\* apalache-type: NSid Int
\* apalache-type: MaxConn Int
\* apalache-type: MaxCrash Int
\* apalache-type: MaxBR Int
\* apalache-type: MaxKill Int
\* apalache-type: MaxHang Int
\* apalache-type: MaxCancel Int
\* apalache-type: MaxOther Int
\* apalache-type: Mutant Str
\* apalache-type: sport Int -> (Int -> Int)
\* apalache-type: ssid Int -> (Int -> Int)
\* apalache-type: up Int -> Bool
\* apalache-type: ans Int -> Bool
\* apalache-type: sinc Int -> Int
\* apalache-type: oth Int -> (Int -> Bool)
\* apalache-type: ch Int -> Bool
\* apalache-type: chinc Int -> Int
\* apalache-type: chgen Int -> Int
\* apalache-type: gen Int
\* apalache-type: tb Int -> (Int -> Int)
\* apalache-type: slots Int
\* apalache-type: lost Int -> Bool
\* apalache-type: dpc Str
\* apalache-type: ddb Int
\* apalache-type: dport Int
\* apalache-type: cpc Str
\* apalache-type: ctd Int
\* apalache-type: ctok Int
\* apalache-type: cgen Int
\* apalache-type: cport Int
\* apalache-type: csid Int
\* apalache-type: wrongCancel Bool
\* apalache-type: drawTaken Bool
\* apalache-type: refused Bool
\* apalache-type: hit Bool
\* apalache-type: ambPick Bool
\* apalache-type: taken Bool
\* apalache-type: dupReg Bool
\* apalache-type: nconn Int
\* apalache-type: ncr Int
\* apalache-type: nbr Int
\* apalache-type: nk Int
\* apalache-type: nh Int
\* apalache-type: ncan Int
\* apalache-type: nother Int

\* servers
\*   sport[d][t]  client port of the live session with token t of database d's server, 0 when none
\*   ssid[d][t]   its session id (0: a driver that is asked for none)
\*   up[d]        the server listens on its adoption socket;  ans[d]: it answers a HELLO
\*   sinc[d]      the server's incarnation
\*   oth[d][t]    a session of another broker, or of a DIRECT_CONNECT client, has token t on d's server
\* broker
\*   ch[d]        a channel to database d is in the map (not dead)
\*   chinc[d]     the server incarnation it was dialed to;  chgen[d]: its generation;  gen: the last generation
\*   tb[d][t]     the token table's entry (token t, admitted by d's channel): the client port, 0 when none
\*   slots        slots_used
\*   lost[d]      the broker gave up d's server while it was listening (reply timeout, a dial not answered)
\*   dpc, ddb, dport   the job's database's lane (#675): "idle" | "dial" | "wait" | "send", its job's database, port
\*   cpc ...      the cancel helper: "idle" | "look", and the entry it looked up (database, token, generation)
\*                with the port and session id of the request
\* ghosts: wrongCancel, drawTaken, refused (an ambiguous cancel was refused), hit (a cancel interrupted a session),
\*         ambPick (a cancel was sent on one of several entries its request matched), taken (a server refused a
\*         HANDOFF's token as TOKEN_TAKEN), dupReg (two sessions of one server had one token)
VARIABLES sport, ssid, up, ans, sinc, oth, ch, chinc, chgen, gen, tb, slots, lost, dpc, ddb, dport,
          cpc, ctd, ctok, cgen, cport, csid, wrongCancel, drawTaken, refused, hit, ambPick, taken, dupReg, nconn, ncr,
          nbr, nk, nh, ncan, nother

srv == <<sport, ssid, up, ans, sinc, oth>>
chn == <<ch, chinc, chgen, gen>>
dsp == <<dpc, ddb, dport>>
can == <<cpc, ctd, ctok, cgen, cport, csid>>
\* @type: <<Bool, Bool, Bool, Bool, Bool, Bool, Bool>>;
gho == <<wrongCancel, drawTaken, refused, hit, ambPick, taken, dupReg>>
\* @type: <<Int, Int, Int, Int, Int, Int, Int>>;
cnt == <<nconn, ncr, nbr, nk, nh, ncan, nother>>
vars == <<srv, chn, tb, slots, lost, dsp, can, gho, cnt>>

D == 1..ND
T == 1..NT
P == 1..NP

Zero == [t \in T |-> 0]
\* @type: (Int -> Int) => Int;
Cnt(f) == Cardinality({t \in T : f[t] # 0})
InSync(d) == ch[d] /\ up[d] /\ chinc[d] = sinc[d]
\* the broker's sessions on the servers it has not given up

Init ==
  /\ sport = [d \in D |-> Zero] /\ ssid = [d \in D |-> Zero]
  /\ up = [d \in D |-> TRUE] /\ ans = [d \in D |-> TRUE] /\ sinc = [d \in D |-> 0]
  /\ oth = [d \in D |-> [t \in T |-> FALSE]]
  /\ ch = [d \in D |-> FALSE] /\ chinc = [d \in D |-> 0] /\ chgen = [d \in D |-> 0] /\ gen = 0
  /\ tb = [d \in D |-> Zero] /\ slots = 0 /\ lost = [d \in D |-> FALSE]
  /\ dpc = "idle" /\ ddb = 1 /\ dport = 1
  /\ cpc = "idle" /\ ctd = 1 /\ ctok = 1 /\ cgen = 0 /\ cport = 0 /\ csid = 0
  /\ wrongCancel = FALSE /\ drawTaken = FALSE /\ refused = FALSE /\ hit = FALSE /\ ambPick = FALSE
  /\ taken = FALSE /\ dupReg = FALSE
  /\ nconn = 0 /\ ncr = 0 /\ nbr = 0 /\ nk = 0 /\ nh = 0 /\ ncan = 0 /\ nother = 0

\* tokens_admit of every entry of a RESYNC_REPLY (e's table is empty: its last channel's death dropped it).
\* mutant map_overwrite: a map keyed by the token alone, an equal token of another database is replaced
AdmitAll(e) ==
  [d \in D |-> [t \in T |-> IF d = e THEN sport[e][t]
                            ELSE IF Mutant = "map_overwrite" /\ sport[e][t] # 0 THEN 0 ELSE tb[d][t]]]

\* channel_get_or_dial: connect, HELLO, RESYNC; the reader admits the snapshot.
\* mutant no_resync: the channel is published without the RESYNC, its server's sessions are in no table
Dial(e) ==
  /\ ch' = [ch EXCEPT ![e] = TRUE] /\ chinc' = [chinc EXCEPT ![e] = sinc[e]]
  /\ gen' = gen + 1 /\ chgen' = [chgen EXCEPT ![e] = gen + 1]
  \* dead-ok: mutant-only branch (`no_resync`, `mutant-no-resync`)
  /\ IF Mutant = "no_resync" THEN UNCHANGED <<tb, slots>>
     ELSE tb' = AdmitAll(e) /\ slots' = slots + Cnt(sport[e])
  /\ lost' = [lost EXCEPT ![e] = FALSE]

\* a database with no channel is asked, when its server listens and answers; one that listens and does not
\* answer is given up; a socket nobody listens on is a server that stopped
Ask(e) ==
  IF up[e] /\ ans[e] THEN Dial(e)
  ELSE /\ lost' = [lost EXCEPT ![e] = up[e]] /\ UNCHANGED <<chn, tb, slots>>

\* the channel's death: tokens_drop_for_channel.  mutant drop_all: every database's entries go
Death(e) ==
  /\ ch' = [ch EXCEPT ![e] = FALSE]
  /\ tb' = IF Mutant = "drop_all" THEN [d \in D |-> Zero] ELSE [tb EXCEPT ![e] = Zero]
  /\ slots' = IF Mutant = "drop_all" THEN 0 ELSE slots - Cnt(tb[e])
  /\ UNCHANGED <<chinc, chgen, gen>>

(* ---- the lanes (#675: one per database, each dials and re-syncs only its own server) ---- *)

\* the lane of the job's database takes it (brd_dispatch_job)
DStart(d, p) ==
  /\ dpc = "idle" /\ nconn < MaxConn
  /\ \A e \in D, t \in T : sport[e][t] # p
  /\ ddb' = d /\ dport' = p /\ nconn' = nconn + 1 /\ dpc' = "dial"
  /\ UNCHANGED <<srv, chn, tb, slots, lost, can, gho, ncr, nbr, nk, nh, ncan, nother>>

\* a dial of a listening server outside a job: the receiver's (no channel at all: every listening server at once),
\* and broker_changer's, broker reset's and broker status's (dial_listening_servers)
XDial(e) ==
  /\ ~ch[e]
  /\ Ask(e)
  /\ UNCHANGED <<srv, dsp, can, gho, cnt>>

\* the job's own database: no channel and no answer is the retryable rejection
DDial ==
  /\ dpc = "dial"
  /\ IF ch[ddb] THEN dpc' = "wait" /\ UNCHANGED <<chn, tb, slots, lost>>
     ELSE /\ Ask(ddb)
          /\ dpc' = IF up[ddb] /\ ans[ddb] THEN "wait" ELSE "idle"
  /\ UNCHANGED <<srv, ddb, dport, can, gho, cnt>>

\* the database's wait list is empty (#672: the wait for a seat is CBRD-27430-seats Seats)
DWait ==
  /\ dpc = "wait"
  /\ dpc' = "send"
  /\ UNCHANGED <<srv, chn, tb, slots, lost, ddb, dport, can, gho, cnt>>

\* the connection parks behind its database's wait list, or its server refuses it for want of a seat: it leaves
\* this model (Seats)
DGiveUp ==
  /\ dpc = "wait"
  /\ dpc' = "idle"
  /\ UNCHANGED <<srv, chn, tb, slots, lost, ddb, dport, can, gho, cnt>>

\* HANDOFF with a token the broker drew, one no entry of its table has (whatever the database); the server
\* registers the session under it when none of its sessions has it, and the reader admits the ACK.
\* mutant no_taken_check: the server takes a token another broker's or a DIRECT_CONNECT's session has
DSendOk(t, sid) ==
  /\ dpc = "send" /\ InSync(ddb) /\ sport[ddb][t] = 0
  /\ \A f \in D : tb[f][t] = 0
  /\ (~oth[ddb][t] \/ Mutant = "no_taken_check")
  /\ dupReg' = (dupReg \/ oth[ddb][t])
  /\ sport' = [sport EXCEPT ![ddb][t] = dport] /\ ssid' = [ssid EXCEPT ![ddb][t] = sid]
  /\ tb' = [d \in D |-> [u \in T |-> IF d = ddb /\ u = t THEN dport
                                     ELSE IF Mutant = "map_overwrite" /\ u = t THEN 0 ELSE tb[d][u]]]
  /\ slots' = slots + 1
  /\ drawTaken' = (drawTaken \/ \E f \in D : InSync(f) /\ sport[f][t] # 0)
  /\ dpc' = "idle"
  /\ UNCHANGED <<up, ans, sinc, oth, chn, lost, ddb, dport, can, wrongCancel, refused, hit, ambPick, taken, cnt>>

\* the server has a session of another broker, or of a DIRECT_CONNECT, with the drawn token: TOKEN_TAKEN, and the
\* broker sends the HANDOFF again with another token
DTaken(t) ==
  /\ dpc = "send" /\ InSync(ddb) /\ (\A f \in D : tb[f][t] = 0) /\ oth[ddb][t] /\ Mutant # "no_taken_check"
  \* dead-ok: `DTaken` needs a session of another broker or of a DIRECT_CONNECT (`oth`): none at `MaxOther = 0` (`TokenTable`, `sca...
  /\ taken' = TRUE
  /\ UNCHANGED <<srv, chn, tb, slots, lost, dsp, can, wrongCancel, drawTaken, refused, hit, ambPick, dupReg,
                 cnt>>

\* the server refuses (capacity, shutdown), or the channel died since the dial
DSendNo ==
  /\ dpc = "send" /\ (InSync(ddb) \/ ~ch[ddb])
  /\ dpc' = "idle"
  /\ UNCHANGED <<srv, chn, tb, slots, lost, ddb, dport, can, gho, cnt>>

\* the HANDOFF written to a server that is gone: the request fails and kills the channel
DSendDead ==
  /\ dpc = "send" /\ ch[ddb] /\ ~InSync(ddb)
  /\ Death(ddb) /\ dpc' = "idle"
  /\ UNCHANGED <<srv, lost, ddb, dport, can, gho, cnt>>

(* ---- the servers ---- *)

\* a session ends: SESSION_END on the database's channel; tokens_end erases this channel's entry of the token.
\* mutant end_any_db: the first entry with the token value, whatever channel admitted it
SEnd(e, t) ==
  /\ sport[e][t] # 0
  /\ sport' = [sport EXCEPT ![e][t] = 0] /\ ssid' = [ssid EXCEPT ![e][t] = 0]
  /\ IF InSync(e)
       THEN IF Mutant = "end_any_db"
              \* dead-ok: mutant-only branch of `SEnd` (`end_any_db`)
              THEN \/ \E f \in D : tb[f][t] # 0 /\ tb' = [tb EXCEPT ![f][t] = 0] /\ slots' = slots - 1
                   \/ (\A f \in D : tb[f][t] = 0) /\ UNCHANGED tb /\ UNCHANGED slots
              ELSE IF tb[e][t] # 0 THEN tb' = [tb EXCEPT ![e][t] = 0] /\ slots' = slots - 1
                   \* dead-ok: unreachable by `TableExact`: `SEnd` needs a live session (`sport[e][t] # 0`) and an in-sync channel's table is its se...
                   ELSE UNCHANGED tb /\ UNCHANGED slots
       ELSE UNCHANGED tb /\ UNCHANGED slots
  /\ UNCHANGED <<up, ans, sinc, oth, chn, lost, dsp, can, gho, cnt>>

SCrash(e) ==
  /\ up[e] /\ ncr < MaxCrash
  /\ sport' = [sport EXCEPT ![e] = Zero] /\ ssid' = [ssid EXCEPT ![e] = Zero]
  /\ oth' = [oth EXCEPT ![e] = [t \in T |-> FALSE]]
  /\ up' = [up EXCEPT ![e] = FALSE] /\ ncr' = ncr + 1
  /\ UNCHANGED <<ans, sinc, chn, tb, slots, lost, dsp, can, gho, nconn, nbr, nk, nh, ncan, nother>>

SRestart(e) ==
  /\ ~up[e]
  /\ up' = [up EXCEPT ![e] = TRUE] /\ ans' = [ans EXCEPT ![e] = TRUE]
  /\ sinc' = [sinc EXCEPT ![e] = sinc[e] + 1]
  /\ UNCHANGED <<sport, ssid, oth, chn, tb, slots, lost, dsp, can, gho, cnt>>

\* a server stops answering, or answers again
Hang(e) ==
  /\ up[e] /\ nh < MaxHang
  /\ ans' = [ans EXCEPT ![e] = ~ans[e]] /\ nh' = nh + 1
  /\ UNCHANGED <<sport, ssid, up, sinc, oth, chn, tb, slots, lost, dsp, can, gho, nconn, ncr, nbr, nk, ncan,
                 nother>>

\* another broker hands a session over to e's server, or a client connects to it directly (DIRECT_CONNECT): the server
\* registers it under a token none of its sessions has (the other broker's draw, past the server's TOKEN_TAKEN check,
\* or the server's own draw).  mutant no_taken_check: the server takes the other broker's token unchecked
OStart(e, t) ==
  /\ up[e] /\ nother < MaxOther /\ ~oth[e][t]
  /\ (sport[e][t] = 0 \/ Mutant = "no_taken_check")
  \* dead-ok: `OStart`: `MaxOther = 0` in `TokenTable` and `scale-sid2`; reached in `two-brokers`, `witness-taken`, `mutant-no-take...
  /\ oth' = [oth EXCEPT ![e][t] = TRUE] /\ nother' = nother + 1
  /\ dupReg' = (dupReg \/ sport[e][t] # 0)
  /\ UNCHANGED <<sport, ssid, up, ans, sinc, chn, tb, slots, lost, dsp, can, wrongCancel, drawTaken, refused,
                 hit, ambPick, taken, nconn, ncr, nbr, nk, nh, ncan>>

OEnd(e, t) ==
  /\ oth[e][t]
  \* dead-ok: `OEnd`: as line 278
  /\ oth' = [oth EXCEPT ![e][t] = FALSE]
  /\ UNCHANGED <<sport, ssid, up, ans, sinc, chn, tb, slots, lost, dsp, can, gho, cnt>>

(* ---- the broker's channels ---- *)

\* the reader's recv fails: the server is gone
RDie(e) ==
  /\ ch[e] /\ ~InSync(e)
  /\ Death(e)
  /\ UNCHANGED <<srv, lost, dsp, can, gho, cnt>>

\* the broker gives a channel up (a reply timeout), or the server closes it: the server's sessions go on
Kill(e) ==
  /\ ch[e] /\ nk < MaxKill
  /\ Death(e) /\ lost' = [lost EXCEPT ![e] = up[e]] /\ nk' = nk + 1
  /\ UNCHANGED <<srv, dsp, can, gho, nconn, ncr, nbr, nh, ncan, nother>>

\* the broker process restarts: its table is gone, the sessions stay
BRestart ==
  /\ nbr < MaxBR
  /\ ch' = [d \in D |-> FALSE] /\ tb' = [d \in D |-> Zero] /\ slots' = 0
  /\ lost' = [d \in D |-> FALSE]
  /\ dpc' = "idle" /\ cpc' = "idle" /\ nbr' = nbr + 1
  /\ UNCHANGED <<srv, chinc, chgen, gen, ddb, dport, ctd, ctok, cgen, cport, csid, gho, nconn, ncr, nk, nh, ncan, nother>>

(* ---- query cancel ---- *)

\* brd_token_channel: the entries of the token whose port is the request's (a request without a port: any).
\* More than one is no answer.  mutant cancel_first: the first of them
CnLook(t, q, s) ==
  /\ cpc = "idle" /\ ncan < MaxCancel
  /\ LET cands == {e \in D : tb[e][t] # 0 /\ (q = 0 \/ tb[e][t] = q)} IN
       \/ /\ cands # {} /\ (Cardinality(cands) = 1 \/ Mutant = "cancel_first")
          /\ \E e \in cands : ctd' = e /\ cgen' = chgen[e]
          /\ cpc' = "look" /\ ctok' = t /\ cport' = q /\ csid' = s
          /\ ambPick' = (ambPick \/ Cardinality(cands) > 1)
          /\ UNCHANGED refused
       \/ /\ Cardinality(cands) > 1 /\ Mutant # "cancel_first"
          \* dead-ok: the refusal of an ambiguous cancel: at `MaxConn = 2` the broker's draws leave no token twice in its table (a refusal...
          /\ refused' = TRUE
          /\ UNCHANGED can /\ UNCHANGED ambPick
  /\ ncan' = ncan + 1
  /\ UNCHANGED <<srv, chn, tb, slots, lost, dsp, wrongCancel, drawTaken, hit, taken, dupReg, nconn, ncr, nbr, nk,
                 nh, nother>>

CnHits ==
  /\ ch[ctd] /\ chgen[ctd] = cgen /\ InSync(ctd) /\ sport[ctd][ctok] # 0
  /\ (Mutant = "no_port_check" \/ cport = 0 \/ sport[ctd][ctok] = cport)
  /\ (Mutant = "no_sid_check" \/ ssid[ctd][ctok] = csid)

\* channel_of_token and CANCEL on it; the server interrupts the session that has the token now, when the
\* request's port and session id are that session's.  mutants no_sid_check, no_port_check: the server does not ask
CnSend ==
  /\ cpc = "look"
  /\ cpc' = "idle"
  /\ IF CnHits
       THEN /\ hit' = TRUE
            /\ wrongCancel' = (wrongCancel \/ ~((cport = 0 \/ sport[ctd][ctok] = cport) /\ ssid[ctd][ctok] = csid))
       ELSE UNCHANGED hit /\ UNCHANGED wrongCancel
  /\ UNCHANGED <<srv, chn, tb, slots, lost, dsp, ctd, ctok, cgen, cport, csid, drawTaken, refused, ambPick, taken,
                 dupReg, cnt>>

Next ==
  \/ \E d \in D, p \in P : DStart(d, p)
  \/ \E e \in D : XDial(e)
  \/ DDial \/ DWait \/ DGiveUp \/ DSendNo \/ DSendDead
  \/ \E t \in T, sid \in 0..NSid : DSendOk(t, sid)
  \/ \E t \in T : DTaken(t)
  \/ \E e \in D, t \in T : OStart(e, t) \/ OEnd(e, t)
  \/ \E e \in D, t \in T : SEnd(e, t)
  \/ \E e \in D : SCrash(e) \/ SRestart(e) \/ Hang(e) \/ RDie(e) \/ Kill(e)
  \/ BRestart
  \/ \E t \in T, q \in 0..NP, s \in 0..NSid : CnLook(t, q, s)
  \/ CnSend

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ sport \in [D -> [T -> 0..NP]] /\ ssid \in [D -> [T -> 0..NSid]]
  /\ up \in [D -> BOOLEAN] /\ ans \in [D -> BOOLEAN] /\ sinc \in [D -> Nat] /\ oth \in [D -> [T -> BOOLEAN]]
  /\ ch \in [D -> BOOLEAN] /\ chinc \in [D -> Nat] /\ chgen \in [D -> Nat] /\ gen \in Nat
  /\ tb \in [D -> [T -> 0..NP]] /\ slots \in Int /\ lost \in [D -> BOOLEAN]
  /\ dpc \in {"idle", "dial", "wait", "send"} /\ ddb \in D /\ dport \in P
  /\ cpc \in {"idle", "look"} /\ ctd \in D /\ ctok \in T /\ cgen \in Nat /\ cport \in 0..NP /\ csid \in 0..NSid
  /\ wrongCancel \in BOOLEAN /\ drawTaken \in BOOLEAN /\ refused \in BOOLEAN /\ hit \in BOOLEAN /\ ambPick \in BOOLEAN
  /\ taken \in BOOLEAN /\ dupReg \in BOOLEAN
  /\ nconn \in Nat /\ ncr \in Nat /\ nbr \in Nat /\ nk \in Nat /\ nh \in Nat /\ ncan \in Nat /\ nother \in Nat

\* C1: slots_used is the size of the token table
SlotsMatch == slots = Cardinality({x \in D \X T : tb[x[1]][x[2]] # 0})

\* C1: a database's entries are the live sessions of its server, whatever the other databases' tokens are
TableExact == \A e \in D : InSync(e) => tb[e] = sport[e]

\* C1: a dead channel leaves no entry
NoOrphan == \A e \in D : ~ch[e] => tb[e] = Zero

\* C1: a cancel interrupts only a session with the request's port and session id
CancelIsolation == ~wrongCancel

\* C1: a cancel whose request matches the entries of several sessions is sent to none of them
NoAmbiguousPick == ~ambPick

\* C5: no two sessions of one server have one token, whichever broker handed them over, or none
ServerUnique == ~dupReg

\* C2: the broker never draws the token a live session has on a server it has a channel to, dialed to that server
\* process (re-synced).  A server the broker has not re-synced since it started, or since its channel died, is
\* asked again only by a connection of its own database (#675): its sessions are outside this claim
NoDrawTaken == ~drawTaken

(* ---- the inductive invariant ---- *)

\* a server that is down has no session, and no session id is left of a session that ended
Unissued ==
  \A e \in D :
    /\ ~up[e] => sport[e] = Zero
    /\ \A t \in T : sport[e][t] = 0 => ssid[e][t] = 0

\* a server holds sessions of this broker only under the incarnation its channel was dialed to
LiveIsSynced == \A e \in D : ch[e] /\ sport[e] # Zero => chinc[e] = sinc[e]

ChanWf == \A e \in D : chgen[e] <= gen /\ chinc[e] <= sinc[e]

\* the entry a cancel looked up is of a generation the broker gave
LookWf == cpc = "look" => cgen <= gen

Ghosts == ~wrongCancel /\ ~drawTaken /\ ~ambPick /\ ~dupReg

IndInv ==
  /\ TypeOK
  /\ SlotsMatch
  /\ TableExact
  /\ NoOrphan
  /\ Unissued
  /\ LiveIsSynced
  /\ ChanWf
  /\ LookWf
  /\ Ghosts
  /\ CancelIsolation
  /\ NoAmbiguousPick
  /\ NoDrawTaken
  /\ ServerUnique

CInit ==
  /\ ND = 2 /\ NT = 2 /\ NP = 2 /\ NSid = 2 /\ MaxConn = 3 /\ MaxCrash = 1 /\ MaxBR = 1
  /\ MaxKill = 1 /\ MaxHang = 1 /\ MaxCancel = 2 /\ MaxOther = 1 /\ Mutant = "none"

\* witnesses
NotCollide == ~(\E t \in T : tb[1][t] # 0 /\ tb[2][t] # 0)
NotRefused == ~refused
NotTaken == ~taken
NotHit == ~hit
\* the case C2 leaves out: a session of a server not re-synced since the broker restarted and one of another database
\* hold one token
NotUnsyncedCollide == ~(\E t \in T, e, f \in D : e # f /\ sport[e][t] # 0 /\ sport[f][t] # 0 /\ ~ch[f] /\ nbr > 0)
NotGivenUp == ~(\E e \in D : lost[e] /\ sport[e] # Zero)
=============================================================================
