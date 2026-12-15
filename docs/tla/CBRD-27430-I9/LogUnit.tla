------------------------------ MODULE LogUnit ------------------------------
(* CBRD-27430 I9: which sessions of a broker write the SQL log.

   A broker's conf reaches its sessions as copies ordered by a seq (docs/tla/CBRD-27430-B2 ConfigPush). I9 adds
   two things to it.  The broker's conf names users and client addresses (SQL_LOG_USER, SQL_LOG_CLIENT_IP): the
   SQL_LOG mode is for the sessions that match and the others write nothing.  And broker_changer names one
   session by the number N of its SQL log file, `<N>`: that session takes the mode it is given, whatever the broker's conf says, until
   a later change of the broker's SQL_LOG conf.

   "Later" is the order of the broker's seq.  A copy of the conf carries, beside its own seq, the seq of the
   snapshot that first saw the last change of SQL_LOG, SQL_LOG_USER or SQL_LOG_CLIENT_IP (sql_log_seq); a change
   for one session carries its seq.  A session works with the one whose seq is larger.  A change of another
   parameter makes a new copy with the same sql_log_seq, so it leaves a session's own mode alone.  A restarted
   broker starts with a sql_log_seq above every seq it gave before: its conf is the file's again.

   A start of a session is one step here (its snapshot and its registration): the order of a HANDOFF's copy and
   the server's latest copy is ConfigPush's.  Messages are handled in any order, and one whose sender gave up
   may be handled later.

   Constants:
     NS, ND      sessions, servers          MaxSql    changes of the broker's SQL_LOG conf
     MaxOther    changes of another parameter         MaxT      changes for one session
     MaxRestart  broker restarts
     Mutant      "none" | "no_number_check" | "no_seq_order" | "override_always" | "other_clears" | "no_filter"
                 | "read_then_clear" | "flag_before_write" | "restart_no_bump" | "count_before_match" *)
EXTENDS Naturals, FiniteSets

CONSTANTS NS, ND, MaxSql, MaxOther, MaxT, MaxRestart, Mutant

\* apalache-type: NS Int
\* apalache-type: ND Int
\* apalache-type: MaxSql Int
\* apalache-type: MaxOther Int
\* apalache-type: MaxT Int
\* apalache-type: MaxRestart Int
\* apalache-type: Mutant Str
\* apalache-type: shmc Int
\* apalache-type: shmo Int
\* apalache-type: breq Int
\* apalache-type: treq Set({id: Int, k: Int})
\* apalache-type: tcount Int
\* apalache-type: tid Int -> Int
\* apalache-type: seq Int
\* apalache-type: seen Int
\* apalache-type: sqlq Int
\* apalache-type: tsql Int
\* apalache-type: restarts Int
\* apalache-type: tmaxq Int
\* apalache-type: tmaxR Int
\* apalache-type: cpc Str
\* apalache-type: ckind Str
\* apalache-type: cq Int
\* apalache-type: csq Int
\* apalache-type: gsq Int -> Int
\* apalache-type: cv Int
\* apalache-type: ct {id: Int, k: Int}
\* apalache-type: ctodo Set(Int)
\* apalache-type: cw Int
\* apalache-type: caff Int
\* apalache-type: net Set({t: Str, d: Int, q: Int, sq: Int, v: Int, id: Int, k: Int})
\* apalache-type: rl Int -> Bool
\* apalache-type: rm Int -> {t: Str, d: Int, q: Int, sq: Int, v: Int, id: Int, k: Int}
\* apalache-type: rn Int -> Int
\* apalache-type: wph Int -> Str
\* apalache-type: st Int -> Str
\* apalache-type: bq Int -> Int
\* apalache-type: bsq Int -> Int
\* apalache-type: bv Int -> Int
\* apalache-type: boq Int -> Int
\* apalache-type: bok Int -> Int
\* apalache-type: changed Int -> Bool
\* apalache-type: tpc Int -> Str
\* apalache-type: hq Int -> Int
\* apalache-type: hsq Int -> Int
\* apalache-type: hv Int -> Int
\* apalache-type: hoq Int -> Int
\* apalache-type: hok Int -> Int
\* apalache-type: eff Int -> Int
\* apalache-type: gq Int -> Int
\* apalache-type: gts Int -> Int
\* apalache-type: gv Int -> Int
\* apalache-type: goq Int -> Int
\* apalache-type: gok Int -> Int

\* shmc, shmo: the broker's shared memory: its SQL_LOG conf as the count of its changes, the count of other changes
\* breq, treq: requests on the broker's session control socket it did not start: pushes, changes for one session
\* tcount, tid: changes for one session asked so far, and the log number each names
\* seq: the seq of the broker's last snapshot          seen: the SQL_LOG conf the broker's last snapshot saw
\* sqlq: the broker's sql_log_seq                      tsql: ghost: what sql_log_seq must be
\* restarts, tmaxq, tmaxR: broker restarts, the largest seq of a change for one session, that seq at the last restart
\* cpc, ckind, cq, csq, cv, ct, ctodo, cw, caff: the control thread, what it sends and the sessions answered
\* gsq: ghost: per seq of a snapshot, what its sql_log_seq must be
\* net: messages sent and not handled
\* rl, rm, rn: per server: a message is being handled, the message, the sessions it named
\* wph: per session: its place in the message being handled: "none" | "todo" | "flag" | "pre" (mutant: flagged, not
\*      written)
\* st: per session: "none" | "live" (registered, its row with the log number not published yet) | "logged" | "done"
\* bq, bsq, bv: per session: the conf in its binding: seq, sql_log_seq, SQL_LOG conf
\* boq, bok: per session: its own mode in its binding: seq (0: none) and which change
\* changed: per session: the binding's flag
\* tpc, hq, hsq, hv, hoq, hok: per session thread: "run" | "read" | "clear", and the copies it works with
\* eff: per session: what it writes: 0 nothing, c + 1 the broker's SQL_LOG conf c, 100 + k its own change k
\* gq, gts, gv, goq, gok: ghost, per session: the newest conf and the newest own mode a server was given for it
VARIABLES shmc, shmo, breq, treq, tcount, tid, seq, seen, sqlq, tsql, restarts, tmaxq, tmaxR, cpc, ckind,
          cq, csq, gsq, cv, ct, ctodo, cw, caff, net, rl, rm, rn, wph, st, bq, bsq, bv, boq, bok, changed, tpc,
          hq, hsq, hv, hoq, hok, eff, gq, gts, gv, goq, gok

vars == <<shmc, shmo, breq, treq, tcount, tid, seq, seen, sqlq, tsql, restarts, tmaxq, tmaxR, cpc, ckind,
          cq, csq, gsq, cv, ct, ctodo, cw, caff, net, rl, rm, rn, wph, st, bq, bsq, bv, boq, bok, changed, tpc,
          hq, hsq, hv, hoq, hok, eff, gq, gts, gv, goq, gok>>

S == 1..NS
D == 1..ND
T == 1..MaxT
MaxSeq == NS + MaxSql + MaxOther + MaxT + MaxRestart

\* the database a session is in, and the number of its SQL log file: a session holds the number as a lock on a
\* file of the host, so no two sessions of the broker have the same one, in whatever servers they are
DbOf(s) == IF s <= ND THEN s ELSE 1
SidOf(s) == s

\* the sessions SQL_LOG conf c is for: 0 has no condition, an odd one leaves out the last session (its client
\* address), an even one the first (its user)
Match(c, s) == c = 0 \/ (c % 2 = 1 /\ s # NS) \/ (c % 2 = 0 /\ s # 1)

NoMsg == [t |-> "N", d |-> 1, q |-> 0, sq |-> 0, v |-> 0, id |-> 0, k |-> 0]
NoTarget == [id |-> 0, k |-> 0]

\* dead-ok: the frame operators (`KeepAdmin` … `KeepGhost`), as expanded in `HFlagFirst`, and in `BRestart` or `AChangeOther` whe...
KeepAdmin == /\ shmc' = shmc /\ shmo' = shmo /\ breq' = breq /\ treq' = treq /\ tcount' = tcount
             /\ tid' = tid
KeepSnap == /\ seq' = seq /\ seen' = seen /\ sqlq' = sqlq /\ tsql' = tsql /\ gsq' = gsq
KeepRest == /\ restarts' = restarts /\ tmaxq' = tmaxq /\ tmaxR' = tmaxR
KeepCtl == /\ cpc' = cpc /\ ckind' = ckind /\ cq' = cq /\ csq' = csq /\ cv' = cv /\ ct' = ct
           /\ ctodo' = ctodo /\ cw' = cw /\ caff' = caff
KeepHand == /\ rl' = rl /\ rm' = rm /\ rn' = rn /\ wph' = wph
KeepBind == /\ bq' = bq /\ bsq' = bsq /\ bv' = bv /\ boq' = boq /\ bok' = bok /\ changed' = changed
KeepThread == /\ tpc' = tpc /\ hq' = hq /\ hsq' = hsq /\ hv' = hv /\ hoq' = hoq /\ hok' = hok /\ eff' = eff
KeepGhost == /\ gq' = gq /\ gts' = gts /\ gv' = gv /\ goq' = goq /\ gok' = gok

Init ==
  /\ shmc = 0 /\ shmo = 0 /\ breq = 0 /\ treq = {} /\ tcount = 0
  /\ tid = [k \in T |-> 0]
  /\ seq = 0 /\ seen = 0 /\ sqlq = 0 /\ tsql = 0
  /\ restarts = 0 /\ tmaxq = 0 /\ tmaxR = 0
  /\ cpc = "idle" /\ ckind = "C" /\ cq = 0 /\ csq = 0 /\ cv = 0 /\ ct = NoTarget /\ ctodo = {}
  /\ gsq = [q \in 0..MaxSeq |-> 0]
  /\ cw = 1 /\ caff = 0
  /\ net = {}
  /\ rl = [d \in D |-> FALSE] /\ rm = [d \in D |-> NoMsg] /\ rn = [d \in D |-> 0]
  /\ wph = [s \in S |-> "none"]
  /\ st = [s \in S |-> "none"]
  /\ bq = [s \in S |-> 0] /\ bsq = [s \in S |-> 0] /\ bv = [s \in S |-> 0]
  /\ boq = [s \in S |-> 0] /\ bok = [s \in S |-> 0] /\ changed = [s \in S |-> FALSE]
  /\ tpc = [s \in S |-> "run"]
  /\ hq = [s \in S |-> 0] /\ hsq = [s \in S |-> 0] /\ hv = [s \in S |-> 0]
  /\ hoq = [s \in S |-> 0] /\ hok = [s \in S |-> 0] /\ eff = [s \in S |-> 0]
  /\ gq = [s \in S |-> 0] /\ gts = [s \in S |-> 0] /\ gv = [s \in S |-> 0]
  /\ goq = [s \in S |-> 0] /\ gok = [s \in S |-> 0]

\* what a session's thread decides from its copies (cas_server_session_config_apply)
Decide(sq, v, oq, ok, s) ==
  IF oq > sq \/ (Mutant = "override_always" /\ oq > 0)
    THEN 100 + ok
    ELSE IF Match(v, s) \/ Mutant = "no_filter" THEN v + 1 ELSE 0

(* ---- broker_changer and the broker's restart ---- *)

\* admin_conf_change of SQL_LOG, SQL_LOG_USER or SQL_LOG_CLIENT_IP: the shared memory, then a push request
AChangeSql ==
  /\ shmc < MaxSql
  /\ shmc' = shmc + 1 /\ breq' = breq + 1
  /\ shmo' = shmo /\ treq' = treq /\ tcount' = tcount /\ tid' = tid
  /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread /\ KeepGhost

\* admin_conf_change of another parameter
AChangeOther ==
  /\ shmo < MaxOther
  \* dead-ok: `MaxOther = 0` in `LogUnit.cfg`, `LogUnit.restart.cfg`, `LogUnit.live.cfg`; it fires in `LogUnit.other.cfg`, `LogUnit...
  /\ shmo' = shmo + 1 /\ breq' = breq + 1
  /\ shmc' = shmc /\ treq' = treq /\ tcount' = tcount /\ tid' = tid
  /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread /\ KeepGhost

\* broker_changer <broker> <N> sql_log <mode>: a request that names log number id
ATarget(id) ==
  /\ tcount < MaxT
  /\ tcount' = tcount + 1
  /\ tid' = [tid EXCEPT ![tcount + 1] = id]
  /\ treq' = treq \union {[id |-> id, k |-> tcount + 1]}
  /\ shmc' = shmc /\ shmo' = shmo /\ breq' = breq
  /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread /\ KeepGhost

\* the broker stops and starts: no request left; its sessions stay and its messages may still be handled.
\* brd_init takes a seq above the old process's and makes it the sql_log_seq.
BRestart ==
  /\ restarts < MaxRestart /\ cpc = "idle" /\ seq < MaxSeq
  \* dead-ok: `MaxRestart = 0` in every pass cfg but `LogUnit.restart.cfg`, where it fires
  /\ restarts' = restarts + 1 /\ tmaxR' = tmaxq /\ tmaxq' = tmaxq
  /\ breq' = 0 /\ treq' = {}
  /\ seq' = seq + 1 /\ seen' = shmc /\ tsql' = seq + 1 /\ gsq' = [gsq EXCEPT ![seq + 1] = seq + 1]
  /\ sqlq' = IF Mutant = "restart_no_bump" THEN 0 ELSE seq + 1
  /\ shmc' = shmc /\ shmo' = shmo /\ tcount' = tcount /\ tid' = tid
  /\ KeepCtl /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread /\ KeepGhost

\* config_snapshot under config_mutex: a seq, and the sql_log_seq moves when the SQL_LOG conf is not the one
\* the last snapshot saw
Detect == shmc # seen
Snap ==
  /\ seq' = seq + 1 /\ seen' = shmc
  /\ sqlq' = IF Detect \/ Mutant = "other_clears" THEN seq + 1 ELSE sqlq
  /\ tsql' = IF Detect THEN seq + 1 ELSE tsql
  /\ gsq' = [gsq EXCEPT ![seq + 1] = IF Detect THEN seq + 1 ELSE tsql]

(* ---- a session starts, gets its session id, ends ---- *)

\* the dispatcher's snapshot, the HANDOFF and the registration, as one step
SStart(s) ==
  /\ st[s] = "none" /\ ~rl[DbOf(s)] /\ seq < MaxSeq
  /\ Snap
  /\ st' = [st EXCEPT ![s] = "live"]
  /\ bq' = [bq EXCEPT ![s] = seq + 1] /\ bsq' = [bsq EXCEPT ![s] = sqlq'] /\ bv' = [bv EXCEPT ![s] = shmc]
  /\ boq' = boq /\ bok' = bok /\ changed' = changed
  /\ hq' = [hq EXCEPT ![s] = seq + 1] /\ hsq' = [hsq EXCEPT ![s] = sqlq'] /\ hv' = [hv EXCEPT ![s] = shmc]
  /\ hoq' = hoq /\ hok' = hok /\ tpc' = tpc
  /\ eff' = [eff EXCEPT ![s] = Decide(sqlq', shmc, 0, 0, s)]
  /\ gq' = [gq EXCEPT ![s] = seq + 1] /\ gts' = [gts EXCEPT ![s] = tsql'] /\ gv' = [gv EXCEPT ![s] = shmc]
  /\ goq' = goq /\ gok' = gok
  /\ KeepAdmin /\ KeepRest /\ KeepCtl /\ net' = net /\ KeepHand

\* registry_publish_stats after the login: the binding has the session's row with its log number.  The request
\* loop starts after it, so a session takes what changed (TClear, TRead) only once it is "logged".
SLogin(s) ==
  /\ st[s] = "live" /\ ~rl[DbOf(s)]
  /\ st' = [st EXCEPT ![s] = "logged"]
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ KeepHand /\ KeepBind /\ KeepThread /\ KeepGhost

\* registry_session_finished erases the entry (registry_mutex)
SFinish(s) ==
  /\ st[s] \in {"live", "logged"} /\ tpc[s] = "run" /\ ~rl[DbOf(s)]
  /\ st' = [st EXCEPT ![s] = "done"]
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ KeepHand /\ KeepBind /\ KeepThread /\ KeepGhost

(* ---- the control thread: control_broadcast ---- *)

CStartPush ==
  /\ cpc = "idle" /\ breq > 0
  /\ breq' = breq - 1 /\ cpc' = "snap" /\ ckind' = "C" /\ ct' = NoTarget /\ caff' = 0
  /\ shmc' = shmc /\ shmo' = shmo /\ treq' = treq /\ tcount' = tcount /\ tid' = tid
  /\ cq' = cq /\ csq' = csq /\ cv' = cv /\ ctodo' = ctodo /\ cw' = cw
  /\ KeepSnap /\ KeepRest /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread /\ KeepGhost

\* @type: ({id: Int, k: Int}) => Bool;
CStartTarget(r) ==
  /\ cpc = "idle" /\ r \in treq
  /\ treq' = treq \ {r} /\ cpc' = "snap" /\ ckind' = "T" /\ ct' = r /\ caff' = 0
  /\ shmc' = shmc /\ shmo' = shmo /\ breq' = breq /\ tcount' = tcount /\ tid' = tid
  /\ cq' = cq /\ csq' = csq /\ cv' = cv /\ ctodo' = ctodo /\ cw' = cw
  /\ KeepSnap /\ KeepRest /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread /\ KeepGhost

\* a push takes a snapshot of the conf; a change for one session takes a seq (both under config_mutex)
CSnap ==
  /\ cpc = "snap" /\ seq < MaxSeq
  /\ IF ckind = "C"
       THEN /\ Snap
            /\ cq' = seq + 1 /\ csq' = sqlq' /\ cv' = shmc
            /\ tmaxq' = tmaxq
       ELSE /\ seq' = seq + 1 /\ seen' = seen /\ sqlq' = sqlq /\ tsql' = tsql /\ gsq' = gsq
            /\ cq' = seq + 1 /\ csq' = csq /\ cv' = cv
            /\ tmaxq' = seq + 1
  /\ ctodo' = D /\ cpc' = "send"
  /\ ckind' = ckind /\ ct' = ct /\ cw' = cw /\ caff' = caff
  /\ restarts' = restarts /\ tmaxR' = tmaxR
  /\ KeepAdmin /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread /\ KeepGhost

CMsg(d) ==
  IF ckind = "C"
    THEN [t |-> "C", d |-> d, q |-> cq, sq |-> csq, v |-> cv, id |-> 0, k |-> 0]
    ELSE [t |-> "T", d |-> d, q |-> cq, sq |-> 0, v |-> 0, id |-> ct.id, k |-> ct.k]

CSend(d) ==
  /\ cpc = "send" /\ d \in ctodo
  /\ net' = net \union {CMsg(d)}
  /\ cpc' = "wait" /\ cw' = d
  /\ ckind' = ckind /\ cq' = cq /\ csq' = csq /\ cv' = cv /\ ct' = ct /\ ctodo' = ctodo
  /\ caff' = caff
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread /\ KeepGhost

\* the reply of server d came: its affected count was added when the server ended the message (HEnd)
CReply(d) ==
  /\ cpc = "wait" /\ d = cw /\ CMsg(d) \notin net
  /\ ctodo' = ctodo \ {d} /\ cpc' = "send"
  /\ ckind' = ckind /\ cq' = cq /\ csq' = csq /\ cv' = cv /\ ct' = ct /\ cw' = cw /\ caff' = caff
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread
  /\ KeepGhost

\* no reply in time: the message may still be handled
CTimeout(d) ==
  /\ cpc = "wait" /\ d = cw /\ CMsg(d) \in net
  /\ ctodo' = ctodo \ {d} /\ cpc' = "send"
  /\ ckind' = ckind /\ cq' = cq /\ csq' = csq /\ cv' = cv /\ ct' = ct /\ cw' = cw /\ caff' = caff
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread
  /\ KeepGhost

\* the answer to broker_changer: for one session, an error when no server found it (caff = 0)
CDone ==
  /\ cpc = "send" /\ ctodo = {}
  /\ cpc' = "idle"
  /\ ckind' = ckind /\ cq' = cq /\ csq' = csq /\ cv' = cv /\ ct' = ct /\ ctodo' = ctodo
  /\ cw' = cw /\ caff' = caff
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepThread
  /\ KeepGhost

(* ---- a server: handle_session_config, handle_session_log ---- *)

\* the sessions message m is for: a conf is for every session of the broker in the server, a change for one
\* session for the session that has the log number
\* @type: ({t: Str, d: Int, q: Int, sq: Int, v: Int, id: Int, k: Int}, Int) => Bool;
Named(m, s) ==
  IF m.t = "C"
    THEN st[s] \in {"live", "logged"}
    ELSE /\ SidOf(s) = m.id \/ Mutant = "no_number_check"
         /\ st[s] = "logged"
\* @type: ({t: Str, d: Int, q: Int, sq: Int, v: Int, id: Int, k: Int}, Int) => Bool;
NamedHere(m, s) == DbOf(s) = m.d /\ Named(m, s)
\* ghost: what the message must reach
\* @type: ({t: Str, d: Int, q: Int, sq: Int, v: Int, id: Int, k: Int}, Int) => Bool;
Meant(m, s) == DbOf(s) = m.d /\ (IF m.t = "C" THEN st[s] \in {"live", "logged"}
                                               ELSE SidOf(s) = m.id /\ st[s] = "logged")

\* registry_mutex taken: the sessions the message names are found
\* @type: ({t: Str, d: Int, q: Int, sq: Int, v: Int, id: Int, k: Int}) => Bool;
HBegin(m) ==
  /\ m \in net /\ ~rl[m.d]
  /\ rl' = [rl EXCEPT ![m.d] = TRUE] /\ rm' = [rm EXCEPT ![m.d] = m]
  /\ rn' = [rn EXCEPT ![m.d] = IF Mutant = "count_before_match" /\ m.t = "T"
                                  THEN Cardinality({s \in S : DbOf(s) = m.d /\ st[s] \in {"live", "logged"}})
                                  ELSE Cardinality({s \in S : NamedHere(m, s)})]
  /\ wph' = [s \in S |-> IF NamedHere(m, s) THEN "todo" ELSE wph[s]]
  /\ IF m.t = "C"
       THEN /\ gq' = [s \in S |-> IF Meant(m, s) /\ m.q > gq[s] THEN m.q ELSE gq[s]]
            /\ gts' = [s \in S |-> IF Meant(m, s) /\ m.q > gq[s] THEN gsq[m.q] ELSE gts[s]]
            /\ gv' = [s \in S |-> IF Meant(m, s) /\ m.q > gq[s] THEN m.v ELSE gv[s]]
            /\ goq' = goq /\ gok' = gok
       ELSE /\ goq' = [s \in S |-> IF Meant(m, s) /\ m.q > goq[s] THEN m.q ELSE goq[s]]
            /\ gok' = [s \in S |-> IF Meant(m, s) /\ m.q > goq[s] THEN m.k ELSE gok[s]]
            /\ gq' = gq /\ gts' = gts /\ gv' = gv
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ st' = st /\ KeepBind /\ KeepThread

\* the message being handled is newer than what session s has of its kind
Newer(s) == LET m == rm[DbOf(s)] IN IF m.t = "C" THEN m.q > bq[s] ELSE m.q > boq[s] \/ Mutant = "no_seq_order"

\* under the binding's control_mutex: the copy is replaced by a newer one only (the mutant flag_before_write writes a
\* newer one after its flag)
HWrite(s) ==
  /\ \/ wph[s] = "todo" /\ (Mutant = "flag_before_write" => ~Newer(s))
     \/ wph[s] = "pre"
  /\ LET m == rm[DbOf(s)]
         newer == Newer(s) IN
       /\ IF newer /\ m.t = "C"
            THEN bq' = [bq EXCEPT ![s] = m.q] /\ bsq' = [bsq EXCEPT ![s] = m.sq] /\ bv' = [bv EXCEPT ![s] = m.v]
            ELSE bq' = bq /\ bsq' = bsq /\ bv' = bv
       /\ IF newer /\ m.t = "T"
            THEN boq' = [boq EXCEPT ![s] = m.q] /\ bok' = [bok EXCEPT ![s] = m.k]
            ELSE boq' = boq /\ bok' = bok
       /\ wph' = [wph EXCEPT ![s] = IF newer /\ Mutant # "flag_before_write" THEN "flag" ELSE "none"]
  /\ changed' = changed
  /\ rl' = rl /\ rm' = rm /\ rn' = rn
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ st' = st /\ KeepThread /\ KeepGhost

\* mutant: the flag before the write, for a message newer than the session's
HFlagFirst(s) ==
  /\ Mutant = "flag_before_write" /\ wph[s] = "todo" /\ Newer(s)
  \* dead-ok: the step of the mutant `flag_before_write` (`LogUnit.mutant-flag-before-write.cfg` fires it)
  /\ changed' = [changed EXCEPT ![s] = TRUE]
  /\ wph' = [wph EXCEPT ![s] = "pre"]
  /\ bq' = bq /\ bsq' = bsq /\ bv' = bv /\ boq' = boq /\ bok' = bok
  /\ rl' = rl /\ rm' = rm /\ rn' = rn
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ st' = st /\ KeepThread /\ KeepGhost

\* config_changed.store (true), after the write
HFlag(s) ==
  /\ wph[s] = "flag"
  /\ changed' = [changed EXCEPT ![s] = TRUE]
  /\ wph' = [wph EXCEPT ![s] = "none"]
  /\ bq' = bq /\ bsq' = bsq /\ bv' = bv /\ boq' = boq /\ bok' = bok
  /\ rl' = rl /\ rm' = rm /\ rn' = rn
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ st' = st /\ KeepThread /\ KeepGhost

\* the reply is sent and registry_mutex released; a reply the control thread still waits for adds its count
HEnd(d) ==
  /\ rl[d] /\ \A s \in S : DbOf(s) = d => wph[s] = "none"
  /\ net' = net \ {rm[d]}
  /\ caff' = IF cpc = "wait" /\ cw = d /\ ckind = "T" /\ rm[d] = CMsg(d) THEN caff + rn[d] ELSE caff
  /\ rl' = [rl EXCEPT ![d] = FALSE] /\ rm' = [rm EXCEPT ![d] = NoMsg] /\ rn' = [rn EXCEPT ![d] = 0]
  /\ wph' = wph
  /\ cpc' = cpc /\ ckind' = ckind /\ cq' = cq /\ csq' = csq /\ cv' = cv /\ ct' = ct
  /\ ctodo' = ctodo /\ cw' = cw
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ st' = st /\ KeepBind /\ KeepThread /\ KeepGhost

(* ---- a session's thread at a request boundary: registry_take_config ---- *)

TClear(s) ==
  /\ st[s] = "logged"
  /\ IF Mutant = "read_then_clear" THEN tpc[s] = "clear" ELSE tpc[s] = "run" /\ changed[s]
  /\ changed' = [changed EXCEPT ![s] = FALSE]
  /\ tpc' = [tpc EXCEPT ![s] = IF Mutant = "read_then_clear" THEN "run" ELSE "read"]
  /\ bq' = bq /\ bsq' = bsq /\ bv' = bv /\ boq' = boq /\ bok' = bok
  /\ hq' = hq /\ hsq' = hsq /\ hv' = hv /\ hoq' = hoq /\ hok' = hok /\ eff' = eff
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ KeepHand /\ st' = st /\ KeepGhost

\* the copies under control_mutex, then cas_server_session_config_apply decides
TRead(s) ==
  /\ st[s] = "logged"
  /\ IF Mutant = "read_then_clear"
       THEN /\ tpc[s] = "run" /\ changed[s]
            \* dead-ok: `TRead`, the branch of the mutant `read_then_clear`; `LogUnit.mutant-read-then-clear.cfg` fires it
            /\ tpc' = [tpc EXCEPT ![s] = "clear"]
       ELSE /\ tpc[s] = "read"
            /\ tpc' = [tpc EXCEPT ![s] = "run"]
  /\ hq' = [hq EXCEPT ![s] = bq[s]] /\ hsq' = [hsq EXCEPT ![s] = bsq[s]] /\ hv' = [hv EXCEPT ![s] = bv[s]]
  /\ hoq' = [hoq EXCEPT ![s] = boq[s]] /\ hok' = [hok EXCEPT ![s] = bok[s]]
  /\ eff' = [eff EXCEPT ![s] = Decide(bsq[s], bv[s], boq[s], bok[s], s)]
  /\ KeepAdmin /\ KeepSnap /\ KeepRest /\ KeepCtl /\ net' = net /\ KeepHand /\ st' = st /\ KeepBind /\ KeepGhost

\* every session ended and nothing is left to send or handle
Finished ==
  /\ \A s \in S : st[s] = "done"
  /\ cpc = "idle" /\ breq = 0 /\ treq = {} /\ net = {}
  /\ UNCHANGED vars

Next ==
  \/ Finished
  \/ AChangeSql \/ AChangeOther \/ BRestart
  \/ \E id \in S : ATarget(id)
  \/ CStartPush \/ CSnap \/ CDone
  \/ \E r \in treq : CStartTarget(r)
  \/ \E d \in D : CSend(d) \/ CReply(d) \/ CTimeout(d) \/ HEnd(d)
  \/ \E m \in net : HBegin(m)
  \/ \E s \in S : SStart(s) \/ SLogin(s) \/ SFinish(s) \/ HWrite(s) \/ HFlagFirst(s) \/ HFlag(s) \/ TClear(s)
                  \/ TRead(s)

Spec == Init /\ [][Next]_vars

Fair == /\ \A s \in S : WF_vars(SLogin(s)) /\ WF_vars(TClear(s)) /\ WF_vars(TRead(s)) /\ WF_vars(HWrite(s))
                       /\ WF_vars(HFlag(s))
        /\ \A d \in D : WF_vars(HEnd(d))

LiveSpec == Spec /\ Fair

(* ---- properties ---- *)

Msg == [t : {"C"}, d : D, q : 1..MaxSeq, sq : 0..MaxSeq, v : 0..MaxSql, id : {0}, k : {0}]
         \union [t : {"T"}, d : D, q : 1..MaxSeq, sq : {0}, v : {0}, id : 0..NS, k : 1..MaxT]
Target == [id : 0..NS, k : 0..MaxT]

TypeOK ==
  /\ shmc \in 0..MaxSql /\ shmo \in 0..MaxOther /\ breq \in 0..(MaxSql + MaxOther)
  /\ treq \in SUBSET Target /\ tcount \in 0..MaxT
  /\ tid \in [T -> 0..NS]
  /\ seq \in 0..MaxSeq /\ seen \in 0..MaxSql /\ sqlq \in 0..MaxSeq /\ tsql \in 0..MaxSeq
  /\ restarts \in 0..MaxRestart /\ tmaxq \in 0..MaxSeq /\ tmaxR \in 0..MaxSeq
  /\ cpc \in {"idle", "snap", "send", "wait"} /\ ckind \in {"C", "T"}
  /\ cq \in 0..MaxSeq /\ csq \in 0..MaxSeq /\ cv \in 0..MaxSql
  /\ gsq \in [0..MaxSeq -> 0..MaxSeq]
  /\ ct \in Target /\ ctodo \in SUBSET D /\ cw \in D /\ caff \in 0..NS
  /\ net \in SUBSET Msg
  /\ rl \in [D -> BOOLEAN] /\ rm \in [D -> Msg \union {NoMsg}] /\ rn \in [D -> 0..NS]
  /\ wph \in [S -> {"none", "todo", "flag", "pre"}]
  /\ st \in [S -> {"none", "live", "logged", "done"}]
  /\ bq \in [S -> 0..MaxSeq] /\ bsq \in [S -> 0..MaxSeq] /\ bv \in [S -> 0..MaxSql]
  /\ boq \in [S -> 0..MaxSeq] /\ bok \in [S -> 0..MaxT] /\ changed \in [S -> BOOLEAN]
  /\ tpc \in [S -> {"run", "read", "clear"}]
  /\ hq \in [S -> 0..MaxSeq] /\ hsq \in [S -> 0..MaxSeq] /\ hv \in [S -> 0..MaxSql]
  /\ hoq \in [S -> 0..MaxSeq] /\ hok \in [S -> 0..MaxT] /\ eff \in [S -> 0..(100 + MaxT)]
  /\ gq \in [S -> 0..MaxSeq] /\ gts \in [S -> 0..MaxSeq] /\ gv \in [S -> 0..MaxSql]
  /\ goq \in [S -> 0..MaxSeq] /\ gok \in [S -> 0..MaxT]

Live(s) == st[s] \in {"live", "logged"}

\* what a session must write, from what the servers were given for it
Must(s) == IF goq[s] > gts[s] THEN 100 + gok[s] ELSE IF Match(gv[s], s) THEN gv[s] + 1 ELSE 0

\* the session's thread will take the binding's copies: the flag is set, or about to be, or was just cleared
Pending(s) == changed[s] \/ tpc[s] = "read" \/ wph[s] = "flag"

\* C1: a session has a mode of its own only from a change that named its log number
OnlyNamed == \A s \in S : boq[s] > 0 => bok[s] \in T /\ tid[bok[s]] = SidOf(s)

\* C2, C3, C4: a session writes what the latest change for it says, or has that change waiting for its next
\* request boundary, or the server has not come to it
Converged ==
  \A s \in S : Live(s) => eff[s] = Must(s) \/ Pending(s) \/ wph[s] \in {"todo", "pre"}

\* C4: the broker's SQL_LOG conf turns the log on for the sessions it names only
FilterHolds == \A s \in S : Live(s) /\ eff[s] \in 1..99 => Match(eff[s] - 1, s)

\* C5: broker_changer is told a session was found only when the session with that number had the change
AnswerMeans ==
  (cpc \in {"send", "wait"} /\ ckind = "T" /\ caff > 0) =>
    \E s \in S : /\ SidOf(s) = ct.id /\ st[s] \in {"logged", "done"}
                 /\ st[s] = "logged" => boq[s] >= cq

\* C6: a restarted broker's conf is above every change for one session the old process gave
RestartWins == restarts > 0 => sqlq > tmaxR

(* ---- the inductive invariant ---- *)

\* every copy of the conf that exists: its seq, its sql_log_seq as carried and as it must be, its SQL_LOG conf
Copies ==
  {[q |-> m.q, sq |-> m.sq, gs |-> gsq[m.q], v |-> m.v] : m \in {x \in net : x.t = "C"}}
    \union {[q |-> bq[s], sq |-> bsq[s], gs |-> gts[s], v |-> bv[s]] : s \in {x \in S : Live(x) /\ bq[x] = gq[x]}}
    \union (IF cpc \in {"send", "wait"} /\ ckind = "C" THEN {[q |-> cq, sq |-> csq, gs |-> gsq[cq], v |-> cv]} ELSE {})

\* a copy is a snapshot the broker took: its sql_log_seq is the one it must be and is not above its seq
CopyWf == \A c \in Copies : c.q <= seq /\ c.q >= 1 /\ c.sq = c.gs /\ c.sq <= c.q /\ c.sq <= sqlq /\ c.v <= shmc

\* a larger seq is a later conf with a later sql_log_seq; the same seq is the same copy
CopyOrder ==
  \A a \in Copies, b \in Copies :
    /\ a.q <= b.q => a.sq <= b.sq /\ a.v <= b.v
    /\ a.q = b.q => a.sq = b.sq /\ a.v = b.v

\* the broker: its sql_log_seq is the one it must be; the newest copy has it unless the conf changed since
BrokerWf ==
  /\ sqlq = tsql /\ sqlq <= seq /\ seen <= shmc /\ tmaxq <= seq /\ tmaxR <= tmaxq
  /\ \A c \in Copies : c.v <= seen

\* a change for one session: every copy of it has the seq, the names and the number its request had
TCopies ==
  {[q |-> m.q, id |-> m.id, k |-> m.k] : m \in {x \in net : x.t = "T"}}
    \union (IF cpc \in {"send", "wait"} /\ ckind = "T" THEN {[q |-> cq, id |-> ct.id, k |-> ct.k]}
                                                        ELSE {})
TCopyWf ==
  /\ \A c \in TCopies : c.q >= 1 /\ c.q <= tmaxq /\ c.k \in 1..tcount /\ tid[c.k] = c.id
  /\ \A a \in TCopies, b \in TCopies : a.q = b.q <=> a.k = b.k
  /\ \A r \in treq : r.k \in 1..tcount /\ tid[r.k] = r.id
  /\ \A r \in treq, c \in TCopies : r.k # c.k
  /\ \A s \in S : goq[s] > 0 => /\ gok[s] \in 1..tcount /\ goq[s] <= tmaxq
                                /\ tid[gok[s]] = SidOf(s)
                                /\ \A c \in TCopies : (c.q = goq[s] <=> c.k = gok[s])
  /\ \A s \in S, u \in S : goq[s] > 0 /\ goq[u] > 0 => (goq[s] = goq[u] <=> gok[s] = gok[u])
  /\ \A s \in S : goq[s] = 0 => gok[s] = 0
  /\ \A s \in S : st[s] \in {"none", "live"} => goq[s] = 0
  /\ \A s \in S : IF boq[s] > 0 THEN bok[s] \in 1..tcount ELSE bok[s] = 0
  /\ \A r1 \in treq, r2 \in treq : r1.k = r2.k => r1 = r2
  /\ \A s \in S, r \in treq : gok[s] # r.k /\ bok[s] # r.k

\* a seq is a conf's or a change's for one session, never both
SeqKinds ==
  /\ \A c \in Copies, x \in TCopies : c.q # x.q /\ c.sq # x.q
  /\ \A c \in Copies, s \in S : goq[s] > 0 => c.q # goq[s] /\ c.sq # goq[s]
  /\ \A s \in S, u \in S : Live(s) /\ goq[u] > 0 => gts[s] # goq[u] /\ gq[s] # goq[u]
  /\ \A x \in TCopies : sqlq # x.q
  /\ \A s \in S : goq[s] > 0 => sqlq # goq[s]
  /\ \A x \in TCopies, s \in S : Live(s) => gq[s] # x.q /\ gts[s] # x.q

\* the correct variant has no mutant's place
PlaceWf ==
  /\ \A s \in S : tpc[s] # "clear" /\ wph[s] # "pre"
  /\ breq <= shmc + shmo
  /\ cpc \in {"send", "wait"} => cq >= 1 /\ cq <= seq
  /\ cpc = "idle" => ctodo = {}
  /\ cpc = "wait" => cw \in ctodo
  /\ ckind = "T" /\ cpc # "idle" => ct.k \in 1..tcount /\ tid[ct.k] = ct.id
  /\ ckind = "T" /\ cpc = "snap" => \A c \in TCopies : c.k # ct.k
  /\ ckind = "T" /\ cpc = "snap" => \A s \in S : gok[s] # ct.k /\ bok[s] # ct.k
  /\ ckind = "T" /\ cpc # "idle" => \A r \in treq : r.k # ct.k
  /\ \A s \in S : st[s] = "none" => bq[s] = 0 /\ gq[s] = 0 /\ boq[s] = 0 /\ hoq[s] = 0 /\ hok[s] = 0 /\ ~changed[s]
                                    /\ tpc[s] = "run" /\ wph[s] = "none"
  /\ \A s \in S : Live(s) => gq[s] >= 1 /\ gq[s] <= seq /\ gts[s] <= gq[s] /\ gts[s] <= sqlq /\ gv[s] <= shmc
  /\ \A s \in S : st[s] = "done" => wph[s] = "none"
  /\ \A s \in S : Live(s) => gts[s] = gsq[gq[s]]
  /\ gsq[0] = 0 /\ \A q \in 1..MaxSeq : gsq[q] <= q /\ gsq[q] <= sqlq /\ (q > seq => gsq[q] = 0)

\* a message being handled is in the net; a session has a place in it only while its server handles one
HandleWf ==
  /\ \A d \in D : IF rl[d] THEN rm[d] \in net /\ rm[d].d = d ELSE rm[d] = NoMsg /\ rn[d] = 0
  /\ \A m \in net : m.d \in D /\ (m.t = "C" => m.id = 0 /\ m.k = 0) /\ (m.t = "T" => m.sq = 0 /\ m.v = 0)
  /\ \A s \in S : wph[s] # "none" => rl[DbOf(s)] /\ Live(s)
  /\ \A s \in S : wph[s] # "none" /\ rm[DbOf(s)].t = "T" =>
                    /\ st[s] = "logged" /\ SidOf(s) = rm[DbOf(s)].id
  /\ \A d \in D : rl[d] /\ rm[d].t = "T" =>
                    rn[d] = Cardinality({s \in S : DbOf(s) = d /\ SidOf(s) = rm[d].id /\ st[s] = "logged"})

\* the binding has the newest conf and the newest own mode the server was given for the session, or the
\* handler has not come to it
BindSync ==
  \A s \in S : Live(s) =>
    /\ \/ bq[s] = gq[s] /\ bv[s] = gv[s] /\ bsq[s] = gts[s]
       \/ wph[s] = "todo" /\ rm[DbOf(s)].t = "C" /\ rm[DbOf(s)].q = gq[s] /\ rm[DbOf(s)].v = gv[s]
          /\ gsq[rm[DbOf(s)].q] = gts[s] /\ bq[s] < gq[s]
    /\ \/ boq[s] = goq[s] /\ bok[s] = gok[s]
       \/ wph[s] = "todo" /\ rm[DbOf(s)].t = "T" /\ rm[DbOf(s)].q = goq[s] /\ rm[DbOf(s)].k = gok[s]
          /\ boq[s] < goq[s]
    /\ wph[s] = "flag" /\ rm[DbOf(s)].t = "C" => bq[s] = rm[DbOf(s)].q
    /\ wph[s] = "todo" /\ rm[DbOf(s)].t = "C" => gq[s] >= rm[DbOf(s)].q
    /\ wph[s] = "todo" /\ rm[DbOf(s)].t = "T" => goq[s] >= rm[DbOf(s)].q
    /\ wph[s] = "flag" /\ rm[DbOf(s)].t = "T" => boq[s] = rm[DbOf(s)].q

\* the thread has the binding's copies, or will take them
ThreadSync ==
  \A s \in S : Live(s) =>
    /\ hq[s] <= bq[s] /\ hoq[s] <= boq[s]
    /\ eff[s] = Decide(hsq[s], hv[s], hoq[s], hok[s], s)
    /\ \/ hq[s] = bq[s] /\ hsq[s] = bsq[s] /\ hv[s] = bv[s] /\ hoq[s] = boq[s] /\ hok[s] = bok[s]
       \/ Pending(s)

\* a reply counted for broker_changer came from the server of the session with the number, which has the change
AnswerWf ==
  /\ cpc \in {"send", "wait"} /\ ckind = "T" /\ caff > 0 =>
       /\ ct.id \in S
       /\ DbOf(ct.id) \notin ctodo \/ (cpc = "wait" /\ cw = DbOf(ct.id) /\ CMsg(DbOf(ct.id)) \notin net)
  /\ cpc \in {"send", "wait"} /\ ckind = "T" =>
       \A d \in D : (rl[d] /\ rm[d] = CMsg(d) /\ rn[d] > 0) =>
         \E s \in S : SidOf(s) = ct.id /\ st[s] = "logged" /\ (boq[s] >= cq \/ wph[s] = "todo")
  /\ cpc = "snap" => caff = 0

IndInv ==
  /\ TypeOK
  /\ CopyWf
  /\ CopyOrder
  /\ BrokerWf
  /\ TCopyWf
  /\ SeqKinds
  /\ PlaceWf
  /\ HandleWf
  /\ BindSync
  /\ ThreadSync
  /\ AnswerWf
  /\ OnlyNamed
  /\ Converged
  /\ FilterHolds
  /\ AnswerMeans
  /\ RestartWins

CInit == NS = 2 /\ ND = 2 /\ MaxSql = 1 /\ MaxOther = 0 /\ MaxT = 1 /\ MaxRestart = 1 /\ Mutant = "none"

\* witnesses
NotOwnMode == ~(\E s \in S : Live(s) /\ eff[s] > 100)
NotResetByConf == ~(\E s \in S : Live(s) /\ hoq[s] > 0 /\ eff[s] < 100 /\ hsq[s] > hoq[s])
NotKeptOverOther == ~(\E s \in S : Live(s) /\ eff[s] > 100 /\ hq[s] > hoq[s] /\ shmo > 0)
NotNoSuchSession == ~(cpc = "send" /\ ctodo = {} /\ ckind = "T" /\ caff = 0)
NotLateOlder == ~(\E s \in S : wph[s] = "todo" /\ rm[DbOf(s)].t = "T" /\ rm[DbOf(s)].q < boq[s])
NotFilteredOut == ~(\E s \in S, u \in S : Live(s) /\ Live(u) /\ eff[s] = 0 /\ eff[u] \in 2..99 /\ hq[s] = hq[u])

\* under fair session threads and handlers, a change a server was given is applied by a session that stays
Applied == \A s \in S : (Live(s) /\ eff[s] # Must(s)) ~> (~Live(s) \/ eff[s] = Must(s))

=============================================================================
