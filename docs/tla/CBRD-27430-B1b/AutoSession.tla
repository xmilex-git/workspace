----------------------------- MODULE AutoSession -----------------------------
(* CBRD-27430 B1b: KEEP_CONNECTION=AUTO in the folded server.

   #689 (2026-12-16): a KEEP_CONNECTION=ON broker's session (OnT) keeps its server session too, at the ends
   develop's CAS keeps it at: a broker reset, a memory reclaim, an HA idle close or boundary reset (KeepEnd);
   the driver's close, a socket failure, KILL TRANSACTION and SESSION_TIMEOUT end it (ClientClose). Its driver
   gets the session secret, and its next connection, through any broker, claims the kept session. An ON session
   never yields for a seat.

   A database server has MaxSeats seats (max_clients) for the sessions attached to a connection, whatever their
   broker (#672). A handoff the full server refuses marks the seats wanted, and the server's channel thread looks
   for one idle session of an AUTO broker; a session that goes idle while the mark is set takes it and yields
   itself. A session that is idle at a request boundary (no transaction, no holdable cursor, no XA prepare, no
   method/SP callback resource) yields: its thread closes the driver connection, keeps the server session with
   its client context (detach) and gives the seat back. The driver connects again with the session id and the session secret it
   was given (the 20-byte driver session of CBRD-27434) and, after the password login, goes on with the kept
   session on a new thread (resume). A kept session nobody resumes is removed by the session control daemon
   after session_state_timeout, counted from the detach.

   Roles:
     T   attachments: one per handed-over driver connection (the thread that runs it comes from the pool,
         CBRD-27430-seats SessionPool)
     S   server sessions (ids grow; sdb[s] is the database server that holds s)
     D   database servers behind the one broker; each runs a controller (its control channel thread)
     the broker's dispatcher (one job at a time; its wait for a seat is CBRD-27430-seats Seats), the session
     control daemon, the environment (drivers, cubrid broker reset, time)

   Constants:
     NT, NS, ND  sizes of T, S, D          MaxSeats  a server's seats
     MaxReq      requests a thread serves  MaxPass   daemon passes   MaxResets  broker resets
     QMax        control messages queued per channel
     Mutant      "none" | "no_excl" | "no_secret" | "no_auth" | "fail_destroys" | "no_renew" | "no_recheck"
                 | "no_refusal_scan" | "no_self_yield" | "reuse" | "leak_on_yield"
                 | "idle_dirty" | "fresh_ctx" | "no_reset_check" | "reset_no_cas"
                 | "on_not_kept" | "keep_ignored" | "on_drops_id" | "on_no_secret" | "on_reset_skip"
                 | "on_seat_yield" | "close_keeps"
   OnT (an operator, replaced in a cfg) the connections of a KEEP_CONNECTION=ON broker; {}: every one AUTO *)
EXTENDS Naturals, FiniteSets

CONSTANTS NT, NS, ND, MaxSeats, MaxReq, MaxPass, MaxResets, QMax, Mutant

\* apalache-type: NT Int
\* apalache-type: NS Int
\* apalache-type: ND Int
\* apalache-type: MaxSeats Int
\* apalache-type: MaxReq Int
\* apalache-type: MaxPass Int
\* apalache-type: MaxResets Int
\* apalache-type: QMax Int
\* apalache-type: Mutant Str
\* apalache-type: pc Int -> Str
\* apalache-type: st Int -> Str
\* apalache-type: db Int -> Int
\* apalache-type: tgt Int -> Int
\* apalache-type: cred Int -> Str
\* apalache-type: att Int -> Int
\* apalache-type: cx Int -> Int
\* apalache-type: yld Int -> Bool
\* apalache-type: clean Int -> Bool
\* apalache-type: wake Int -> Bool
\* apalache-type: rreq Int -> Bool
\* apalache-type: reqs Int -> Int
\* apalache-type: slot Int -> Bool
\* apalache-type: obs Int -> Int
\* apalache-type: verK Int -> Int
\* apalache-type: resumed Int -> Bool
\* apalache-type: fail Int -> Bool
\* apalache-type: dirtyStart Int -> Bool
\* apalache-type: present Int -> Bool
\* apalache-type: kept Int -> Bool
\* apalache-type: ref Int -> Int
\* apalache-type: exp Int -> Bool
\* apalache-type: holder Int -> Int
\* apalache-type: orphan Int -> Bool
\* apalache-type: tear Int -> Int
\* apalache-type: ver Int -> Int
\* apalache-type: sdb Int -> Int
\* apalache-type: nextSid Int
\* apalache-type: slock Int
\* apalache-type: xpc Str
\* apalache-type: xcand Int
\* apalache-type: snapTaken Bool
\* apalache-type: snap Set(Int)
\* apalache-type: passes Int
\* apalache-type: cpc Int -> Str
\* apalache-type: ccand Int -> Int
\* apalache-type: q Int -> (Int -> Str)
\* apalache-type: qn Int -> Int
\* apalache-type: wanted Int -> Bool
\* apalache-type: seats Int -> Int
\* apalache-type: selfYield Bool
\* apalache-type: rset Int -> Set(Int)
\* apalache-type: bpc Str
\* apalache-type: job Int
\* apalache-type: resets Int
\* apalache-type: badExec Bool
\* apalache-type: expInUse Bool
\* apalache-type: failDestroyed Bool
\* apalache-type: tlsDirty Bool
\* apalache-type: kreq Int -> Bool
\* apalache-type: ykeep Int -> Bool
\* apalache-type: sec Int -> Bool
\* apalache-type: lostKeep Bool
\* apalache-type: keptOnClose Bool
\* apalache-type: badRefuse Bool
\* apalache-type: renewLive Bool
\* apalache-type: onSeat Bool

Mutants == {"none", "no_excl", "no_secret", "no_auth", "fail_destroys", "no_renew", "no_recheck",
            "no_refusal_scan", "no_self_yield", "reuse", "leak_on_yield", "idle_dirty",
            "fresh_ctx", "no_reset_check", "reset_no_cas",
            "on_not_kept", "keep_ignored", "on_drops_id", "on_no_secret", "on_reset_skip", "on_seat_yield",
            "close_keeps"}

ASSUME Assm ==
  /\ NT \in Nat \ {0} /\ NS \in Nat \ {0} /\ ND \in Nat \ {0} /\ MaxSeats \in Nat \ {0}
  /\ MaxReq \in Nat /\ MaxPass \in Nat /\ MaxResets \in Nat /\ QMax \in Nat \ {0}
  /\ Mutant \in Mutants

T == 1..NT
\* the connections handed over by a KEEP_CONNECTION=ON broker (binding keep_auto = false); a cfg replaces it
OnT == {}
OnOne == {1}
OnTwo == {2}
OnBoth == {1, 2}
\* the keep ends after a request (KeepEnd) are explored only where a cfg turns them on (KeepEnds <- Yes): the
\* claims of the cfgs from before #689 read no state they write
KeepEnds == FALSE
Yes == TRUE
\* a binding a seat's refusal may yield: an AUTO broker's (yield_idle_session, registry_auto_ready skip ON)
SeatYieldable(u) == u \notin OnT \/ Mutant = "on_seat_yield"
\* a binding a broker reset yields: every one since #689 (handle_reset, registry_auto_ready)
ResetYieldable(u) == u \notin OnT \/ Mutant # "on_reset_skip"
S == 1..NS
D == 1..ND
QIdx == 1..QMax

Creds == {"good", "badsecret", "badauth"}
\* a thread's steps: the handoff ("new" until the broker admits it), the session claim, its request loop
\* (RunPcs), and the retire tail
RunPcs == {"top", "rst", "wch", "wait", "exec", "exit"}
Pcs == {"new", "claim", "swap", "auth"} \cup RunPcs \cup {"end", "free", "deact", "send", "done"}
States == {"busy", "idle", "yielded", "closing"}
Msgs == {"none", "try", "reset"}
CPcs == {"idle", "tcas", "twake", "rmark", "rcas"}
BPcs == {"free", "top", "wait"}
XPcs == {"scan", "recheck", "tear"}

(* thread t
     pc, st      its step; its binding's execution_state
     db, tgt, cred  the database the driver named, the session it presents (0: none) and what it knows:
                 "good", "badsecret" (wrong session secret), "badauth" (right secret, wrong user or password)
     att         the session its conn entry is attached to (conn->session_p), 0: none
     cx          the session whose client context its bracket holds, 0: none (its own unadopted context is not
                 modelled)
     yld         the connection ended by a yield (registry_auto_finish)
     clean       the request boundary it is at allows a detach
     wake        its wake eventfd is readable;  rreq  its binding's reset_requested
     reqs        requests it served;  slot  it holds a seat of its server (the handoff until the seat goes back
                 at its end, registry_seat_given_back)
     obs, verK   the session state it found in the context it activated / the state the session had when claimed
     resumed, fail  it claimed a kept session / its login on it failed
     dirtyStart  ghost: it started on a thread that served another session
     kreq        a keep end was asked of its connection (a memory reclaim or an HA boundary reset after a request)
     ykeep       ghost: its connection ended by a keep end (the binding yielded, or a keep end asked)
   session s
     present, kept, ref, exp  in the session hash; kept for a resume (csc_kept); ref_count; older than
                 session_state_timeout by its active_time
     holder      the thread inside its client context's bracket (0: none)
     orphan      destroyed from inside its bracket, the context is torn down when the bracket closes
     tear        ghost: teardowns of its client context;  ver  its session state (a counter of requests)
     sec         its driver was given its secret (make_session_for_driver)
     slock       the session whose state mutex the daemon holds across its teardown (0: none)
   daemon   xpc, xcand, snapTaken, snap (the active connections' sessions, read once per pass), passes
   server d   cpc, ccand, q/qn (its channel's queue: a refused handoff's scan, a reset), rset (bindings the scan
                 or the reset still has to visit), wanted (manager.seats_wanted), seats (css_Conn_rules' count)
   broker   bpc, job, resets
   ghosts   badExec, expInUse, failDestroyed, tlsDirty, selfYield (a session yielded itself for a refusal),
            lostKeep (a keep end ended its session), keptOnClose (a close kept it), badRefuse (a claim with the
            right secret and login refused while the session was kept and free), renewLive (a new session made
            while the presented one was there), onSeat (an ON session yielded for a seat) *)
VARIABLES pc, st, db, tgt, cred, att, cx, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail,
          dirtyStart, kreq, ykeep,
          present, kept, ref, exp, holder, orphan, tear, ver, sdb, nextSid, slock, sec,
          xpc, xcand, snapTaken, snap, passes,
          cpc, ccand, q, qn, rset, wanted, seats,
          bpc, job, resets,
          badExec, expInUse, failDestroyed, tlsDirty, selfYield,
          lostKeep, keptOnClose, badRefuse, renewLive, onSeat

tvars == <<pc, st, db, tgt, cred, att, cx, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail,
           dirtyStart, kreq, ykeep>>
svars == <<present, kept, ref, exp, holder, orphan, tear, ver, sdb, nextSid, slock, sec>>
xvars == <<xpc, xcand, snapTaken, snap, passes>>
cvars == <<cpc, ccand, q, qn, rset, wanted, seats>>
bvars == <<bpc, job, resets>>
\* @type: <<Bool, Bool, Bool, Bool, Bool>>;
gvars == <<badExec, expInUse, failDestroyed, tlsDirty, selfYield>>
\* @type: <<Bool, Bool, Bool, Bool, Bool>>;
ovars == <<lostKeep, keptOnClose, badRefuse, renewLive, onSeat>>
vars == <<tvars, svars, xvars, cvars, bvars, gvars, ovars>>

TypeOK ==
  /\ pc \in [T -> Pcs] /\ st \in [T -> States] /\ db \in [T -> D] /\ tgt \in [T -> 0..NS]
  /\ cred \in [T -> Creds] /\ att \in [T -> 0..NS] /\ cx \in [T -> 0..NS]
  /\ yld \in [T -> BOOLEAN] /\ clean \in [T -> BOOLEAN] /\ wake \in [T -> BOOLEAN] /\ rreq \in [T -> BOOLEAN]
  /\ reqs \in [T -> 0..MaxReq] /\ slot \in [T -> BOOLEAN]
  /\ obs \in [T -> 0..(NT * MaxReq)] /\ verK \in [T -> 0..(NT * MaxReq)]
  /\ resumed \in [T -> BOOLEAN] /\ fail \in [T -> BOOLEAN] /\ dirtyStart \in [T -> BOOLEAN]
  /\ kreq \in [T -> BOOLEAN] /\ ykeep \in [T -> BOOLEAN] /\ sec \in [S -> BOOLEAN]
  /\ present \in [S -> BOOLEAN] /\ kept \in [S -> BOOLEAN] /\ ref \in [S -> 0..NT] /\ exp \in [S -> BOOLEAN]
  /\ holder \in [S -> 0..NT] /\ orphan \in [S -> BOOLEAN] /\ tear \in [S -> 0..(NT + 1)]
  /\ ver \in [S -> 0..(NT * MaxReq)] /\ sdb \in [S -> D] /\ nextSid \in 1..(NS + 1) /\ slock \in 0..NS
  /\ xpc \in XPcs /\ xcand \in 0..NS /\ snapTaken \in BOOLEAN /\ snap \in SUBSET S /\ passes \in 0..MaxPass
  /\ cpc \in [D -> CPcs] /\ ccand \in [D -> 0..NT] /\ q \in [D -> [QIdx -> Msgs]] /\ qn \in [D -> 0..QMax]
  /\ rset \in [D -> SUBSET T] /\ wanted \in [D -> BOOLEAN] /\ seats \in [D -> 0..(NT + 1)]
  /\ bpc \in BPcs /\ job \in 0..NT /\ resets \in 0..MaxResets
  /\ badExec \in BOOLEAN /\ expInUse \in BOOLEAN /\ failDestroyed \in BOOLEAN /\ tlsDirty \in BOOLEAN
  /\ selfYield \in BOOLEAN
  /\ lostKeep \in BOOLEAN /\ keptOnClose \in BOOLEAN /\ badRefuse \in BOOLEAN /\ renewLive \in BOOLEAN
  /\ onSeat \in BOOLEAN

Init ==
  /\ pc = [t \in T |-> "new"] /\ st = [t \in T |-> "busy"] /\ db = [t \in T |-> 1] /\ tgt = [t \in T |-> 0]
  /\ cred = [t \in T |-> "good"] /\ att = [t \in T |-> 0] /\ cx = [t \in T |-> 0]
  /\ yld = [t \in T |-> FALSE] /\ clean = [t \in T |-> FALSE] /\ wake = [t \in T |-> FALSE]
  /\ rreq = [t \in T |-> FALSE] /\ reqs = [t \in T |-> 0] /\ slot = [t \in T |-> FALSE]
  /\ obs = [t \in T |-> 0] /\ verK = [t \in T |-> 0] /\ resumed = [t \in T |-> FALSE]
  /\ fail = [t \in T |-> FALSE] /\ dirtyStart = [t \in T |-> FALSE]
  /\ kreq = [t \in T |-> FALSE] /\ ykeep = [t \in T |-> FALSE] /\ sec = [s \in S |-> FALSE]
  /\ present = [s \in S |-> FALSE] /\ kept = [s \in S |-> FALSE] /\ ref = [s \in S |-> 0]
  /\ exp = [s \in S |-> FALSE] /\ holder = [s \in S |-> 0] /\ orphan = [s \in S |-> FALSE]
  /\ tear = [s \in S |-> 0] /\ ver = [s \in S |-> 0] /\ sdb = [s \in S |-> 1] /\ nextSid = 1 /\ slock = 0
  /\ xpc = "scan" /\ xcand = 0 /\ snapTaken = FALSE /\ snap = {} /\ passes = 0
  /\ cpc = [d \in D |-> "idle"] /\ ccand = [d \in D |-> 0] /\ q = [d \in D |-> [i \in QIdx |-> "none"]]
  /\ qn = [d \in D |-> 0] /\ rset = [d \in D |-> {}] /\ wanted = [d \in D |-> FALSE] /\ seats = [d \in D |-> 0]
  /\ bpc = "free" /\ job = 0 /\ resets = 0
  /\ badExec = FALSE /\ expInUse = FALSE /\ failDestroyed = FALSE /\ tlsDirty = FALSE /\ selfYield = FALSE
  /\ lostKeep = FALSE /\ keptOnClose = FALSE /\ badRefuse = FALSE /\ renewLive = FALSE /\ onSeat = FALSE

\* the registry entries of database d: from the handoff until the session signs off
Reg(d) == {u \in T : db[u] = d /\ pc[u] \notin {"new", "done"}}
\* bindings of database d a controller's scan finds idle
IdleIn(d) == {u \in Reg(d) : st[u] = "idle"}
\* the control channel of d: one message appended, the head removed
Enq(d, m) == [q EXCEPT ![d] = [i \in QIdx |-> IF i = qn[d] + 1 THEN m ELSE q[d][i]]]
Deq(d) == [q EXCEPT ![d] = [i \in QIdx |-> IF i < QMax THEN q[d][i + 1] ELSE "none"]]

(* ------------------------------------------------------------------------------------------------------- *)
(* the broker's dispatcher: one job at a time                                                              *)

\* a driver connects: a new session, or a session id with what the driver knows of it
BStart(t, d, s, c) ==
  /\ bpc = "free" /\ pc[t] = "new" /\ \A u \in T : u < t => pc[u] # "new"
  /\ \/ s = 0 /\ c = "good"
     \/ s \in S /\ s < nextSid /\ sdb[s] = d
  /\ job' = t /\ bpc' = "top"
  /\ db' = [db EXCEPT ![t] = d] /\ tgt' = [tgt EXCEPT ![t] = s] /\ cred' = [cred EXCEPT ![t] = c]
  /\ dirtyStart' = [dirtyStart EXCEPT ![t] = (Mutant = "reuse" /\ tlsDirty)]
  /\ UNCHANGED <<pc, st, att, cx, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail>>
  /\ UNCHANGED resets
  /\ UNCHANGED <<svars, xvars, cvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* the job is admitted: HANDOFF takes a seat, HANDOFF_ACK (B1a), the session thread starts
Admitted ==
  /\ pc' = [pc EXCEPT ![job] = "claim"] /\ slot' = [slot EXCEPT ![job] = TRUE]
  /\ seats' = [seats EXCEPT ![db[job]] = seats[db[job]] + 1]
  /\ bpc' = "free" /\ job' = 0

\* the handoff reaches the server (handle_handoff): a free seat is taken; else the seats are marked wanted in
\* the same seat_mutex section and the server's channel thread scans for an idle session (the "try" step of its
\* queue); the broker parks the job (CBRD-27430-seats Seats Park)
BTop ==
  /\ bpc = "top"
  /\ IF seats[db[job]] < MaxSeats
       THEN /\ Admitted
            /\ UNCHANGED <<q, qn, wanted>>
       ELSE /\ qn[db[job]] < QMax
            /\ wanted' = [wanted EXCEPT ![db[job]] = TRUE]
            /\ q' = Enq(db[job], "try") /\ qn' = [qn EXCEPT ![db[job]] = qn[db[job]] + 1]
            /\ bpc' = "wait"
            /\ UNCHANGED <<pc, slot, seats, job>>
  /\ UNCHANGED <<st, db, tgt, cred, att, cx, yld, clean, wake, rreq, reqs, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<cpc, ccand, rset, resets>>
  /\ UNCHANGED <<svars, xvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* a seat was given back (SEAT_HINT): the parked job tries again and takes it
BSlot ==
  /\ bpc = "wait" /\ seats[db[job]] < MaxSeats
  /\ Admitted
  /\ UNCHANGED <<st, db, tgt, cred, att, cx, yld, clean, wake, rreq, reqs, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<cpc, ccand, q, qn, rset, wanted, resets>>
  /\ UNCHANGED <<svars, xvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* the wait's deadline: the last try (seat_wait_sweep) takes a seat that is free, else the driver gets the retryable
\* error
BTimeout ==
  /\ bpc = "wait"
  /\ IF seats[db[job]] < MaxSeats
       THEN /\ Admitted
            /\ UNCHANGED <<cpc, ccand, q, qn, rset, wanted>>
       ELSE /\ pc' = [pc EXCEPT ![job] = "done"]
            /\ bpc' = "free" /\ job' = 0
            /\ UNCHANGED <<slot, cvars>>
  /\ UNCHANGED <<st, db, tgt, cred, att, cx, yld, clean, wake, rreq, reqs, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<resets>>
  /\ UNCHANGED <<svars, xvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* cubrid broker reset reaches the server of d
EReset(d) ==
  /\ resets < MaxResets /\ qn[d] < QMax
  /\ q' = Enq(d, "reset") /\ qn' = [qn EXCEPT ![d] = qn[d] + 1] /\ resets' = resets + 1
  /\ UNCHANGED <<bpc, job>>
  /\ UNCHANGED <<cpc, ccand, rset, wanted, seats>>
  /\ UNCHANGED <<tvars, svars, xvars, gvars>>
  /\ UNCHANGED ovars

(* ------------------------------------------------------------------------------------------------------- *)
(* the server of database d: its control channel thread, one message at a time                             *)

CStart(d) ==
  /\ cpc[d] = "idle" /\ qn[d] > 0
  /\ q' = Deq(d) /\ qn' = [qn EXCEPT ![d] = qn[d] - 1]
  /\ LET m == q[d][1] IN
       /\ cpc' = [cpc EXCEPT ![d] = IF m = "try" /\ Reg(d) # {} /\ Mutant # "no_refusal_scan" THEN "tcas"
                                     ELSE IF m = "reset" /\ Reg(d) # {} THEN "rmark"
                                     ELSE "idle"]
       /\ rset' = IF m \in {"try", "reset"} THEN [rset EXCEPT ![d] = Reg(d)] ELSE rset
  /\ UNCHANGED <<ccand, wanted, seats>>
  /\ UNCHANGED <<bvars>>
  /\ UNCHANGED <<tvars, svars, xvars, gvars>>
  /\ UNCHANGED ovars

\* yield_idle_session: one pass over the registry under registry_mutex, a compare-and-swap idle -> yielded per
\* binding, whatever its broker; the first that succeeds is the one
CTCas(d, u) ==
  /\ cpc[d] = "tcas" /\ u \in rset[d]
  /\ IF st[u] = "idle" /\ SeatYieldable(u)  \* dead-ok: on-both only: no connection is AUTO, so no scan yields for a seat (C10)
       THEN /\ st' = [st EXCEPT ![u] = "yielded"] /\ ccand' = [ccand EXCEPT ![d] = u]
            /\ rset' = [rset EXCEPT ![d] = {}] /\ cpc' = [cpc EXCEPT ![d] = "twake"]
            /\ onSeat' = (onSeat \/ u \in OnT)
       ELSE /\ rset' = [rset EXCEPT ![d] = rset[d] \ {u}]
            /\ cpc' = [cpc EXCEPT ![d] = IF rset[d] \ {u} = {} THEN "idle" ELSE "tcas"]
            /\ UNCHANGED <<st, ccand, onSeat>>
  /\ UNCHANGED <<pc, db, tgt, cred, att, cx, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail,
                 dirtyStart, kreq, ykeep>>
  /\ UNCHANGED <<q, qn, wanted, seats>>
  /\ UNCHANGED <<bvars>>
  /\ UNCHANGED <<svars, xvars, gvars>>
  /\ UNCHANGED <<lostKeep, keptOnClose, badRefuse, renewLive>>

\* the binding's wake descriptor, then the refusal's mark is taken: the yield serves it
CTWake(d) ==
  /\ cpc[d] = "twake"  \* dead-ok: on-both only: no scan yields for a seat, CTWake never fires (C10)
  /\ wake' = [wake EXCEPT ![ccand[d]] = TRUE]
  /\ wanted' = [wanted EXCEPT ![d] = FALSE] /\ cpc' = [cpc EXCEPT ![d] = "idle"]
  /\ UNCHANGED <<pc, st, db, tgt, cred, att, cx, yld, clean, rreq, reqs, slot, obs, verK, resumed, fail,
                 dirtyStart>>  \* dead-ok: as above
  /\ UNCHANGED <<ccand, q, qn, rset, seats>>
  /\ UNCHANGED <<bvars>>
  /\ UNCHANGED <<svars, xvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* broker reset: mark the binding, then yield it when it is idle now. The mutant on_reset_skip (the I12 code, which
\* skips an ON binding) marks it and lets no step yield it: the same session left on its connection
CRMark(d, u) ==
  /\ cpc[d] = "rmark" /\ u \in rset[d]
  /\ rreq' = [rreq EXCEPT ![u] = TRUE]
  /\ ccand' = [ccand EXCEPT ![d] = u] /\ cpc' = [cpc EXCEPT ![d] = "rcas"]
  /\ UNCHANGED <<pc, st, db, tgt, cred, att, cx, yld, clean, wake, reqs, slot, obs, verK, resumed, fail,
                 dirtyStart>>
  /\ UNCHANGED <<q, qn, rset, wanted, seats>>
  /\ UNCHANGED <<svars, xvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

CRCas(d) ==
  /\ cpc[d] = "rcas"
  /\ LET u == ccand[d] IN
       /\ IF st[u] = "idle" /\ Mutant # "reset_no_cas" /\ ResetYieldable(u)
            THEN st' = [st EXCEPT ![u] = "yielded"] /\ wake' = [wake EXCEPT ![u] = TRUE]
            ELSE UNCHANGED <<st, wake>>
       /\ rset' = [rset EXCEPT ![d] = rset[d] \ {u}]
       /\ cpc' = [cpc EXCEPT ![d] = IF rset[d] \ {u} = {} THEN "idle" ELSE "rmark"]
  /\ UNCHANGED <<pc, db, tgt, cred, att, cx, yld, clean, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<ccand, q, qn, wanted, seats>>
  /\ UNCHANGED <<svars, xvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

(* ------------------------------------------------------------------------------------------------------- *)
(* the session thread of one driver connection                                                             *)

\* a new session for this connection: no session presented, or the presented one is gone (expired). The mutant
\* on_drops_id (apply_driver_session_id before #689) gives an ON connection a new session whatever it presents. The
\* session secret goes to every driver (make_session_for_driver); on_no_secret: to an AUTO connection's only
OnDropsId(t) == t \in OnT /\ Mutant = "on_drops_id"
Create(t) ==
  /\ pc[t] = "claim" /\ (IF tgt[t] = 0 THEN TRUE ELSE ~present[tgt[t]] \/ OnDropsId(t))
  /\ IF nextSid <= NS
       THEN /\ present' = [present EXCEPT ![nextSid] = TRUE] /\ ref' = [ref EXCEPT ![nextSid] = 1]
            /\ sdb' = [sdb EXCEPT ![nextSid] = db[t]] /\ holder' = [holder EXCEPT ![nextSid] = t]
            /\ sec' = [sec EXCEPT ![nextSid] = ~(t \in OnT /\ Mutant = "on_no_secret")]
            /\ nextSid' = nextSid + 1
            /\ att' = [att EXCEPT ![t] = nextSid] /\ cx' = [cx EXCEPT ![t] = nextSid]
            /\ pc' = [pc EXCEPT ![t] = "top"]  \* dead-ok: Create's refusal when no session id is left: a model bound (NS), reached in scale-nt3
       ELSE /\ pc' = [pc EXCEPT ![t] = "send"]
            /\ UNCHANGED <<present, ref, sdb, holder, nextSid, att, cx, sec>>
  /\ renewLive' = (renewLive \/ (tgt[t] # 0 /\ present[tgt[t]]))
  /\ UNCHANGED <<st, db, tgt, cred, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED <<kept, exp, orphan, tear, ver, slock>>
  /\ UNCHANGED <<xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<lostKeep, keptOnClose, badRefuse, onSeat>>

\* session_claim_kept_context, under the session's state mutex: the secret, then kept and unreferenced; whatever the
\* broker of the connection that kept it and of this one. A driver that was given no secret presents zero bytes.
Claim(t) ==
  /\ pc[t] = "claim" /\ tgt[t] # 0 /\ present[tgt[t]] /\ slock # tgt[t] /\ ~OnDropsId(t)
  /\ LET s == tgt[t] IN
       IF /\ ((cred[t] # "badsecret" /\ sec[s]) \/ Mutant = "no_secret")
          /\ ((kept[s] /\ ref[s] = 0) \/ Mutant = "no_excl")
         THEN /\ ref' = [ref EXCEPT ![s] = ref[s] + 1] /\ kept' = [kept EXCEPT ![s] = FALSE]
              /\ exp' = IF Mutant = "no_renew" THEN exp ELSE [exp EXCEPT ![s] = FALSE]
              /\ att' = [att EXCEPT ![t] = s] /\ resumed' = [resumed EXCEPT ![t] = TRUE]
              /\ verK' = [verK EXCEPT ![t] = ver[s]]
              /\ pc' = [pc EXCEPT ![t] = "swap"]
              /\ UNCHANGED badRefuse
         ELSE /\ pc' = [pc EXCEPT ![t] = "send"]
              /\ badRefuse' = (badRefuse \/ (cred[t] = "good" /\ kept[s] /\ ref[s] = 0))
              /\ UNCHANGED <<ref, kept, exp, att, resumed, verK>>
  /\ UNCHANGED <<st, db, tgt, cred, cx, yld, clean, wake, rreq, reqs, slot, obs, fail, dirtyStart>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED <<present, holder, orphan, tear, ver, sdb, nextSid, slock, sec>>
  /\ UNCHANGED <<xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<lostKeep, keptOnClose, renewLive, onSeat>>

\* the thread leaves its own context and enters the kept one once its bracket is free
Swap(t) ==
  /\ pc[t] = "swap" /\ holder[att[t]] = 0
  /\ holder' = [holder EXCEPT ![att[t]] = t] /\ cx' = [cx EXCEPT ![t] = att[t]]
  /\ obs' = [obs EXCEPT ![t] = IF Mutant = "fresh_ctx" THEN 0 ELSE ver[att[t]]]
  /\ pc' = [pc EXCEPT ![t] = "auth"]
  /\ UNCHANGED <<st, db, tgt, cred, att, yld, clean, wake, rreq, reqs, slot, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<present, kept, ref, exp, orphan, tear, ver, sdb, nextSid, slock>>
  /\ UNCHANGED <<xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED sec
  /\ UNCHANGED ovars

\* boot_resume_client: the user must be the session's and the password right
Auth(t) ==
  /\ pc[t] = "auth"
  /\ IF cred[t] = "good" \/ Mutant = "no_auth"
       THEN pc' = [pc EXCEPT ![t] = "top"] /\ UNCHANGED fail
       ELSE pc' = [pc EXCEPT ![t] = "end"] /\ fail' = [fail EXCEPT ![t] = TRUE]
  /\ UNCHANGED <<st, db, tgt, cred, att, cx, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, dirtyStart>>
  /\ UNCHANGED <<svars, xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* the top of the request loop: registry_auto_ready publishes idle at a boundary that allows a detach
Top(t, c) ==
  /\ pc[t] = "top"
  /\ clean' = [clean EXCEPT ![t] = c]
  /\ IF c \/ Mutant = "idle_dirty"
       THEN st' = [st EXCEPT ![t] = "idle"]
            /\ pc' = [pc EXCEPT ![t] = IF Mutant = "no_reset_check" THEN "wch" ELSE "rst"]
       ELSE UNCHANGED st /\ pc' = [pc EXCEPT ![t] = "wait"]
  /\ UNCHANGED <<db, tgt, cred, att, cx, yld, wake, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<svars, xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* a broker reset that found this session busy: yield now
Rst(t) ==
  /\ pc[t] = "rst"
  /\ IF rreq[t] /\ ResetYieldable(t)
       THEN /\ st' = [st EXCEPT ![t] = IF st[t] = "idle" THEN "yielded" ELSE st[t]]
            /\ wake' = [wake EXCEPT ![t] = TRUE]
            /\ pc' = [pc EXCEPT ![t] = "wait"]
       ELSE /\ pc' = [pc EXCEPT ![t] = "wch"]
            /\ UNCHANGED <<st, wake>>
  /\ UNCHANGED <<db, tgt, cred, att, cx, yld, clean, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<svars, xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* registry_auto_ready: a refused handoff waits for a seat (seats_wanted.exchange (false)): the session takes the
\* mark and yields itself; only a refusal's scan or a reset yields it meanwhile, and that yield gives the seat too.
\* An ON session returns before the exchange: it leaves the mark to an AUTO session
Wch(t) ==
  /\ pc[t] = "wch"
  /\ IF wanted[db[t]] /\ Mutant # "no_self_yield" /\ SeatYieldable(t)  \* dead-ok: in OnOne/OnBoth cfgs the only session idle at a refusal is the ON one, which skips the seat mark (C10)
       THEN /\ wanted' = [wanted EXCEPT ![db[t]] = FALSE]
            /\ IF st[t] = "idle"  \* dead-ok: as above
                 THEN /\ st' = [st EXCEPT ![t] = "yielded"] /\ wake' = [wake EXCEPT ![t] = TRUE] /\ selfYield' = TRUE
                      /\ onSeat' = (onSeat \/ t \in OnT)
                 ELSE UNCHANGED <<st, wake, selfYield, onSeat>>
       ELSE UNCHANGED <<wanted, st, wake, selfYield, onSeat>>
  /\ pc' = [pc EXCEPT ![t] = "wait"]
  /\ UNCHANGED <<db, tgt, cred, att, cx, yld, clean, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED <<cpc, ccand, q, qn, rset, seats>>
  /\ UNCHANGED <<badExec, expInUse, failDestroyed, tlsDirty>>
  /\ UNCHANGED <<svars, xvars, bvars>>
  /\ UNCHANGED <<lostKeep, keptOnClose, badRefuse, renewLive>>

\* poll: the wake descriptor
WakeSeen(t) ==
  /\ pc[t] = "wait" /\ wake[t]
  /\ wake' = [wake EXCEPT ![t] = FALSE]
  /\ pc' = [pc EXCEPT ![t] = IF st[t] = "yielded" THEN "exit" ELSE "wait"]
  /\ UNCHANGED <<st, db, tgt, cred, att, cx, yld, clean, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<svars, xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* poll: a request header; registry_auto_begin_request takes the binding back from idle, or loses to a yield
Request(t) ==
  /\ pc[t] = "wait" /\ reqs[t] < MaxReq
  /\ IF st[t] = "yielded"
       THEN pc' = [pc EXCEPT ![t] = "exit"] /\ UNCHANGED <<st, reqs>>
       ELSE /\ st' = [st EXCEPT ![t] = IF st[t] = "idle" THEN "busy" ELSE st[t]]
            /\ reqs' = [reqs EXCEPT ![t] = reqs[t] + 1]
            /\ pc' = [pc EXCEPT ![t] = "exec"]
  /\ UNCHANGED <<db, tgt, cred, att, cx, yld, clean, wake, rreq, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<svars, xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

Exec(t) ==
  /\ pc[t] = "exec"
  /\ ver' = [ver EXCEPT ![att[t]] = IF ver[att[t]] < NT * MaxReq THEN ver[att[t]] + 1 ELSE ver[att[t]]]
  /\ badExec' = (badExec \/ st[t] # "busy")
  /\ pc' = [pc EXCEPT ![t] = "top"]
  /\ UNCHANGED <<st, db, tgt, cred, att, cx, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail,
                 dirtyStart>>
  /\ UNCHANGED <<present, kept, ref, exp, holder, orphan, tear, sdb, nextSid, slock>>
  /\ UNCHANGED <<expInUse, failDestroyed, tlsDirty, selfYield>>
  /\ UNCHANGED <<xvars, cvars, bvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED sec
  /\ UNCHANGED ovars

\* a keep end after a request, at a boundary that allows a detach: a memory reclaim (cas_server_memory_reclaim_due,
\* registry_auto_reclaim) or an HA boundary reset (the request ended its transaction with reset_flag set, FN_KEEP_SESS):
\* the thread yields its own binding and leaves the loop. keep_ignored (before #689: FN_KEEP_SESS read by nobody,
\* and an ON binding not yielded by a reclaim) leaves it busy
KeepEnd(t) ==
  /\ KeepEnds /\ pc[t] = "top" /\ reqs[t] > 0  \* dead-ok: the cfgs from before #689 keep KeepEnds = FALSE (P96); every #689 cfg fires it
  /\ clean' = [clean EXCEPT ![t] = TRUE]
  /\ st' = IF Mutant = "keep_ignored" THEN st ELSE [st EXCEPT ![t] = "yielded"]
  /\ kreq' = [kreq EXCEPT ![t] = TRUE]
  /\ pc' = [pc EXCEPT ![t] = "exit"]
  /\ UNCHANGED <<db, tgt, cred, att, cx, yld, wake, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED ykeep
  /\ UNCHANGED <<svars, xvars, cvars, bvars, gvars, ovars>>

\* poll: the driver closed the connection, the socket failed, KILL TRANSACTION shut it, or an ON session waited
\* SESSION_TIMEOUT outside a transaction (cas_dispatch.c): the session ends
ClientClose(t) ==
  /\ pc[t] = "wait"
  /\ pc' = [pc EXCEPT ![t] = "exit"]
  /\ UNCHANGED <<st, db, tgt, cred, att, cx, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail,
                 dirtyStart>>
  /\ UNCHANGED <<svars, xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

\* registry_auto_finish: state.exchange (closing) decides whether the connection ended by a yield, whatever its
\* broker. on_not_kept (the I12 code: keep = yielded && keep_auto) ends an ON session its yield should keep;
\* close_keeps keeps an ON session its close should end
Finish(t) ==
  /\ pc[t] = "exit"
  /\ yld' = [yld EXCEPT ![t] = (st[t] = "yielded" /\ ~(t \in OnT /\ Mutant = "on_not_kept"))
                                \/ (t \in OnT /\ Mutant = "close_keeps")]
  /\ ykeep' = [ykeep EXCEPT ![t] = (st[t] = "yielded" \/ kreq[t])]
  /\ st' = [st EXCEPT ![t] = "closing"] /\ rreq' = [rreq EXCEPT ![t] = FALSE]
  /\ pc' = [pc EXCEPT ![t] = "end"]
  /\ UNCHANGED <<db, tgt, cred, att, cx, clean, wake, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED kreq
  /\ UNCHANGED <<svars, xvars, cvars, bvars, gvars, ovars>>

\* db_end_session under the state mutex: keep the session after a yield or a failed login, end it otherwise
EndSession(t) ==
  /\ pc[t] = "end" /\ slock # att[t]
  /\ LET s == att[t] IN
     LET keep == (yld[t] \/ fail[t]) /\ ~(fail[t] /\ Mutant = "fail_destroys") IN
       /\ IF keep
            THEN /\ kept' = [kept EXCEPT ![s] = TRUE]
                 /\ exp' = IF yld[t] THEN [exp EXCEPT ![s] = FALSE] ELSE exp
                 /\ UNCHANGED <<present, ref, orphan, att, failDestroyed>>
            ELSE /\ present' = [present EXCEPT ![s] = FALSE] /\ kept' = [kept EXCEPT ![s] = FALSE]
                 /\ ref' = [ref EXCEPT ![s] = ref[s] - 1] /\ orphan' = [orphan EXCEPT ![s] = TRUE]
                 /\ att' = [att EXCEPT ![t] = 0]
                 /\ failDestroyed' = (failDestroyed \/ fail[t])
                 /\ UNCHANGED exp
       /\ lostKeep' = (lostKeep \/ (ykeep[t] /\ ~keep))
       /\ keptOnClose' = (keptOnClose \/ (~ykeep[t] /\ ~fail[t] /\ keep))
  /\ pc' = [pc EXCEPT ![t] = "free"]
  /\ UNCHANGED <<st, db, tgt, cred, cx, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED <<holder, tear, ver, sdb, nextSid, slock, sec>>
  /\ UNCHANGED <<badExec, expInUse, tlsDirty, selfYield>>
  /\ UNCHANGED <<badRefuse, renewLive, onSeat>>
  /\ UNCHANGED <<xvars, cvars, bvars>>

\* css_free_conn: the connection's reference to a kept session
FreeConn(t) ==
  /\ pc[t] = "free"
  /\ IF att[t] # 0
       THEN ref' = [ref EXCEPT ![att[t]] = ref[att[t]] - 1] /\ att' = [att EXCEPT ![t] = 0]
       ELSE UNCHANGED <<ref, att>>
  /\ pc' = [pc EXCEPT ![t] = "deact"]
  /\ UNCHANGED <<st, db, tgt, cred, cx, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<present, kept, exp, holder, orphan, tear, ver, sdb, nextSid, slock>>
  /\ UNCHANGED <<xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED sec
  /\ UNCHANGED ovars

\* csc_deactivate: an orphaned context is torn down by the thread that leaves it
Deact(t) ==
  /\ pc[t] = "deact"
  /\ holder' = [holder EXCEPT ![cx[t]] = 0]
  /\ tear' = [tear EXCEPT ![cx[t]] = IF orphan[cx[t]] THEN tear[cx[t]] + 1 ELSE tear[cx[t]]]
  /\ orphan' = [orphan EXCEPT ![cx[t]] = FALSE]
  /\ cx' = [cx EXCEPT ![t] = 0]
  /\ pc' = [pc EXCEPT ![t] = "send"]
  /\ UNCHANGED <<st, db, tgt, cred, att, yld, clean, wake, rreq, reqs, slot, obs, verK, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<present, kept, ref, exp, ver, sdb, nextSid, slock>>
  /\ UNCHANGED <<xvars, cvars, bvars, gvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED sec
  /\ UNCHANGED ovars

\* css_free_conn and registry_seat_given_back: the seat goes back and with it the mark (the hint wakes the
\* parked job); registry_session_finished: SESSION_END (B1a)
Send(t) ==
  /\ pc[t] = "send"
  /\ slot' = [slot EXCEPT ![t] = FALSE]
  /\ seats' = IF Mutant = "leak_on_yield" /\ yld[t] THEN seats ELSE [seats EXCEPT ![db[t]] = seats[db[t]] - 1]
  /\ wanted' = [wanted EXCEPT ![db[t]] = FALSE]
  /\ tlsDirty' = TRUE
  /\ pc' = [pc EXCEPT ![t] = "done"]
  /\ obs' = [obs EXCEPT ![t] = 0] /\ verK' = [verK EXCEPT ![t] = 0] /\ reqs' = [reqs EXCEPT ![t] = 0]
  /\ UNCHANGED <<st, db, tgt, cred, att, cx, yld, clean, wake, rreq, resumed, fail, dirtyStart>>
  /\ UNCHANGED <<cpc, ccand, q, qn, rset>>
  /\ UNCHANGED <<bvars>>
  /\ UNCHANGED <<badExec, expInUse, failDestroyed, selfYield>>
  /\ UNCHANGED <<svars, xvars>>
  /\ UNCHANGED <<kreq, ykeep>>
  /\ UNCHANGED ovars

(* ------------------------------------------------------------------------------------------------------- *)
(* the session control daemon and time                                                                     *)

\* a kept session's active_time gets older than session_state_timeout (an attached one is on the active
\* connections' list, which refreshes it); not inside a daemon pass, which is far shorter than the timeout
Timeout(s) ==
  /\ present[s] /\ kept[s] /\ ref[s] = 0 /\ ~exp[s] /\ ~snapTaken /\ xpc = "scan"
  /\ exp' = [exp EXCEPT ![s] = TRUE]
  /\ UNCHANGED <<present, kept, ref, holder, orphan, tear, ver, sdb, nextSid, slock>>
  /\ UNCHANGED <<tvars, xvars, cvars, bvars, gvars>>
  /\ UNCHANGED sec
  /\ UNCHANGED ovars

\* session_check_timeout in the iteration: the active connections are read once per pass
XScan(s) ==
  /\ xpc = "scan" /\ present[s] /\ exp[s] /\ passes < MaxPass
  /\ LET sn == IF snapTaken THEN snap ELSE {s2 \in S : \E u \in T : att[u] = s2} IN
       /\ snap' = sn /\ snapTaken' = TRUE
       /\ IF s \in sn  \* dead-ok: mutant-only (no_renew): the model lets only a kept, unreferenced session time out
            THEN exp' = [exp EXCEPT ![s] = FALSE] /\ UNCHANGED <<xpc, xcand>>
            ELSE xcand' = s /\ xpc' = "recheck" /\ UNCHANGED exp
  /\ UNCHANGED passes
  /\ UNCHANGED <<present, kept, ref, holder, orphan, tear, ver, sdb, nextSid, slock>>
  /\ UNCHANGED <<tvars, cvars, bvars, gvars>>
  /\ UNCHANGED sec
  /\ UNCHANGED ovars

\* the second check under the state mutex, kept until the session is erased
XRecheck ==
  /\ xpc = "recheck"
  /\ IF present[xcand] /\ ((exp[xcand] /\ xcand \notin snap) \/ Mutant = "no_recheck")
       THEN /\ slock' = xcand /\ xpc' = "tear"
            /\ expInUse' = (expInUse \/ ref[xcand] > 0)
       ELSE /\ xpc' = "scan" /\ UNCHANGED <<slock, expInUse>>
  /\ UNCHANGED <<xcand, snapTaken, snap, passes>>
  /\ UNCHANGED <<present, kept, ref, exp, holder, orphan, tear, ver, sdb, nextSid>>
  /\ UNCHANGED <<badExec, failDestroyed, tlsDirty, selfYield>>
  /\ UNCHANGED <<tvars, cvars, bvars>>
  /\ UNCHANGED sec
  /\ UNCHANGED ovars

\* session_state_uninit -> csc_retire_and_delete: the daemon enters the bracket, tears the context down and
\* erases the session
XTear ==
  /\ xpc = "tear" /\ holder[xcand] = 0
  /\ tear' = [tear EXCEPT ![xcand] = tear[xcand] + 1]
  /\ present' = [present EXCEPT ![xcand] = FALSE] /\ kept' = [kept EXCEPT ![xcand] = FALSE]
  /\ slock' = 0 /\ xpc' = "scan"
  /\ UNCHANGED <<ref, exp, holder, orphan, ver, sdb, nextSid>>
  /\ UNCHANGED <<xcand, snapTaken, snap, passes>>
  /\ UNCHANGED <<tvars, cvars, bvars, gvars>>
  /\ UNCHANGED sec
  /\ UNCHANGED ovars

XEndPass ==
  /\ xpc = "scan" /\ snapTaken /\ passes < MaxPass
  /\ snapTaken' = FALSE /\ snap' = {} /\ passes' = passes + 1
  /\ UNCHANGED <<xpc, xcand>>
  /\ UNCHANGED <<tvars, svars, cvars, bvars, gvars>>
  /\ UNCHANGED ovars

(* ------------------------------------------------------------------------------------------------------- *)

\* every connection is over: the run ends here
Finished == (\A t \in T : pc[t] = "done") /\ UNCHANGED vars

\* a state where every connection is over (the end of a run of AutoSession.live): the witness of its path test
NotFinished == ~(\A t \in T : pc[t] = "done")

TStep(t) ==
  \/ Create(t) \/ Claim(t) \/ Swap(t) \/ Auth(t) \/ Rst(t) \/ Wch(t) \/ WakeSeen(t) \/ Exec(t)
  \/ Finish(t) \/ EndSession(t) \/ FreeConn(t) \/ Deact(t) \/ Send(t) \/ \E c \in BOOLEAN : Top(t, c)
CStep(d) ==
  \/ CStart(d) \/ CTWake(d) \/ CRCas(d)
  \/ \E u \in T : CTCas(d, u) \/ CRMark(d, u)
BStep == BTop \/ BSlot
Env ==
  \/ \E t \in T, d \in D, s \in 0..NS, c \in Creds : BStart(t, d, s, c)
  \/ \E t \in T : Request(t) \/ ClientClose(t) \/ KeepEnd(t)
  \/ \E d \in D : EReset(d)
  \/ \E s \in S : Timeout(s) \/ XScan(s)
  \/ XRecheck \/ XTear \/ XEndPass \/ BTimeout

Next == (\E t \in T : TStep(t)) \/ (\E d \in D : CStep(d)) \/ BStep \/ Env \/ Finished

Spec == Init /\ [][Next]_vars

\* the session threads, the servers' channel threads and the dispatcher keep running; drivers, resets, the daemon
\* and the wait's deadline are the environment and get no fairness
FairSpec ==
  /\ Spec
  /\ \A t \in T : WF_vars(TStep(t))
  /\ \A d \in D : WF_vars(CStep(d))
  /\ WF_vars(BStep)

(* ---- properties ---- *)

Attached(s) == {t \in T : att[t] = s}

\* C1: a kept session is taken by one connection, with the secret and the login
OneAttachment == \A s \in S : Cardinality(Attached(s)) <= 1 /\ ref[s] = Cardinality(Attached(s))
NoIntruder ==
  \A t \in T : /\ att[t] # 0 /\ resumed[t] => cred[t] # "badsecret"
               /\ pc[t] \in RunPcs /\ resumed[t] => cred[t] = "good"
FailedLoginKeeps == ~failDestroyed

\* C2: one teardown per session, never under a connection
OneTeardown == \A s \in S : tear[s] <= 1
NoExpiryInUse == ~expInUse
AttachedIsPresent == \A t \in T : att[t] # 0 => present[att[t]]
ContextAlive == \A t \in T : cx[t] # 0 => (tear[cx[t]] = 0 /\ holder[cx[t]] = t)

\* C4: a session thread starts with no state of another session
StartClean == \A t \in T : ~dirtyStart[t]

\* C5: a server's seats are the connections handed to it, never more than max_clients; a yield gives its seat back
SeatExact == \A d \in D : seats[d] = Cardinality({t \in T : slot[t] /\ db[t] = d}) /\ seats[d] <= MaxSeats

\* C6: a session is kept only from a boundary that allows it, and no request runs on a yielded binding
CleanDetach == \A t \in T : (yld[t] \/ st[t] = "yielded") => clean[t]
NoExecAfterYield == ~badExec

\* C7: the resumed connection finds the session as it was left; a kept session holds no connection
Retained == \A t \in T : (resumed[t] /\ pc[t] \in RunPcs \cup {"auth"}) => obs[t] = verK[t]
KeptHoldsNothing == \A s \in S : (kept[s] /\ ref[s] = 0) => Attached(s) = {}

\* C8: a session marked by a reset is not left waiting idle
NoParkedReset ==
  \A t \in T : ~(/\ rreq[t] /\ pc[t] = "wait" /\ st[t] = "idle"
                 /\ ~(cpc[db[t]] = "rcas" /\ ccand[db[t]] = t))

\* C9 (#689): a connection's end keeps its session exactly when the end is a keep end (a yield: a seat's refusal, a
\* reset, an HA idle close; a memory reclaim, an HA boundary reset), whatever its broker; a close ends it
NoLostKeep == ~lostKeep
NoKeepOnClose == ~keptOnClose
\* C9, C11 (#689): a connection that presents a session that is there gets that session or an error, never a new one;
\* with the right secret and login, a kept unattached session is not refused
NoNeedlessRenew == ~renewLive
NoBadRefusal == ~badRefuse
\* C10 (#689): an ON session is never yielded for a seat
OnNotSeatYielded == ~onSeat

\* the wake descriptor is written only for a yielded binding (cas_network.c ends the wait on it)
WakeMeansYielded == \A t \in T : wake[t] => st[t] \in {"yielded", "closing"} \/ pc[t] = "done"

\* C3 (liveness): a handoff waiting for a seat does not stay behind an AUTO session of its server that waits idle (an
\* ON session holds its seat while its connection lasts, #689 C10)
Stuck == job # 0 /\ bpc = "wait" /\ seats[db[job]] >= MaxSeats
         /\ \E u \in T : db[u] = db[job] /\ pc[u] = "wait" /\ st[u] = "idle" /\ u \notin OnT
NoStuck == Stuck ~> ~Stuck

(* ---- the inductive invariant ---- *)
TailPcs == {"end", "free", "deact", "send", "done"}

\* where a thread is fixes what it holds
WfThread ==
  \A t \in T :
    /\ slot[t] <=> pc[t] \notin {"new", "done"}
    /\ pc[t] \in {"new", "claim", "send", "done"} => att[t] = 0 /\ cx[t] = 0
    /\ pc[t] = "swap" => att[t] # 0 /\ cx[t] = 0 /\ verK[t] = ver[att[t]]
    /\ pc[t] \in RunPcs \cup {"auth", "end"} => att[t] # 0 /\ cx[t] = att[t]
    /\ pc[t] = "free" => cx[t] # 0 /\ (att[t] = 0 \/ att[t] = cx[t])
    /\ pc[t] = "deact" => att[t] = 0 /\ cx[t] # 0
    /\ pc[t] \in {"swap", "auth"} => resumed[t]
    /\ pc[t] \in {"new", "claim"} => ~resumed[t] /\ ~fail[t] /\ ~yld[t]
    /\ att[t] < nextSid /\ cx[t] < nextSid /\ tgt[t] < nextSid
\* the binding's state against the thread's step
WfState ==
  \A t \in T :
    /\ pc[t] \in {"new", "claim", "swap", "auth", "top", "exec"} => st[t] = "busy"
    /\ st[t] \in {"idle", "yielded"} => pc[t] \in {"rst", "wch", "wait", "exit"} /\ clean[t]
    /\ st[t] = "closing" => pc[t] \in TailPcs
    /\ pc[t] = "rst" => st[t] \in {"idle", "yielded"}
    /\ yld[t] => st[t] = "closing" /\ clean[t]
    /\ fail[t] => pc[t] \in TailPcs /\ resumed[t] /\ ~yld[t] /\ st[t] = "busy"
\* a session's fields against its life: unused, present (attached or kept), destroyed, torn down
WfSession ==
  \A s \in S :
    /\ s >= nextSid => ~present[s] /\ ~kept[s] /\ ref[s] = 0 /\ holder[s] = 0 /\ ~orphan[s] /\ tear[s] = 0 /\ ~exp[s]
                        /\ ~sec[s]
    /\ s < nextSid => sec[s]
    /\ kept[s] => present[s]
    /\ present[s] => tear[s] = 0 /\ ~orphan[s]
    /\ ~present[s] => ref[s] = 0
    /\ orphan[s] => tear[s] = 0 /\ holder[s] # 0
    /\ tear[s] = 1 => holder[s] = 0
    /\ exp[s] => ref[s] = 0 /\ (present[s] => kept[s])
\* the bracket's holder and the thread's active context name each other
HolderCx ==
  /\ \A t \in T : cx[t] # 0 => holder[cx[t]] = t /\ (present[cx[t]] \/ orphan[cx[t]])
  /\ \A s \in S : holder[s] # 0 => cx[holder[s]] = s
\* an attached connection's session: kept only between the end of the session and the conn entry's release
AttachState ==
  \A t \in T :
    /\ (att[t] # 0 /\ kept[att[t]]) => pc[t] = "free"
    /\ (pc[t] = "free" /\ att[t] # 0) => kept[att[t]]
DaemonWf ==
  /\ (slock # 0) <=> (xpc = "tear")
  /\ slock # 0 => slock = xcand
  /\ xpc \in {"recheck", "tear"} => xcand # 0 /\ xcand < nextSid /\ snapTaken
  /\ xpc = "tear" => present[xcand] /\ ref[xcand] = 0
ControlWf ==
  \A d \in D :
    /\ cpc[d] \in {"twake", "rcas"} => ccand[d] # 0 /\ db[ccand[d]] = d /\ pc[ccand[d]] # "new"
    /\ cpc[d] = "twake" => st[ccand[d]] \in {"yielded", "closing"}
    /\ \A u \in rset[d] : db[u] = d /\ pc[u] # "new"
\* a marked session that waits idle has the reset's compare-and-swap still to come
ResetPending ==
  \A t \in T : (rreq[t] /\ st[t] = "idle" /\ pc[t] \in {"wch", "wait"})
                   => (cpc[db[t]] = "rcas" /\ ccand[db[t]] = t)
BrokerWf ==
  /\ (bpc = "free") <=> (job = 0)
  /\ job # 0 => pc[job] = "new"
\* a keep end asked leaves the loop yielded; the end's record is the yield's
KeepWf ==
  \A t \in T :
    /\ kreq[t] => pc[t] \in {"exit"} \cup TailPcs /\ clean[t]
    /\ (kreq[t] /\ pc[t] = "exit") => st[t] = "yielded"
    /\ ykeep[t] => pc[t] \in TailPcs
    /\ yld[t] <=> ykeep[t]

IndInv ==
  /\ TypeOK
  /\ WfThread
  /\ WfState
  /\ WfSession
  /\ HolderCx
  /\ AttachState
  /\ DaemonWf
  /\ ControlWf
  /\ ResetPending
  /\ BrokerWf
  /\ KeepWf
  /\ OneAttachment
  /\ NoIntruder
  /\ FailedLoginKeeps
  /\ OneTeardown
  /\ NoExpiryInUse
  /\ AttachedIsPresent
  /\ ContextAlive
  /\ StartClean
  /\ SeatExact
  /\ CleanDetach
  /\ NoExecAfterYield
  /\ Retained
  /\ KeptHoldsNothing
  /\ NoParkedReset
  /\ WakeMeansYielded
  /\ NoLostKeep
  /\ NoKeepOnClose
  /\ NoNeedlessRenew
  /\ NoBadRefusal
  /\ OnNotSeatYielded

\* Apalache's inductive check: MaxPass and MaxResets range over Nat; the role set sizes and the bounds that are
\* codomains or domains of functions (Apalache needs constant ranges there) are the main cfg's
CInit ==
  /\ NT = 2 /\ NS = 2 /\ ND = 1 /\ MaxSeats = 1 /\ MaxReq = 1 /\ QMax = 3
  /\ MaxPass \in Nat /\ MaxResets \in Nat
  /\ Mutant = "none"

\* the same check one size up in every role set
CInit3 ==
  /\ NT = 3 /\ NS = 3 /\ ND = 2 /\ MaxSeats = 2 /\ MaxReq = 2 /\ QMax = 3
  /\ MaxPass \in Nat /\ MaxResets \in Nat
  /\ Mutant = "none"

(* ---- witnesses: outcomes that must be reachable ---- *)
NotResumed == ~\E t \in T : resumed[t] /\ pc[t] = "exec" /\ verK[t] > 0
NotExpiredFresh == ~\E t \in T : tgt[t] # 0 /\ att[t] # 0 /\ att[t] # tgt[t]
NotRejected == ~\E t \in T : tgt[t] # 0 /\ present[tgt[t]] /\ cred[t] = "good" /\ pc[t] = "send" /\ ~resumed[t]
NotLoginFailed == ~\E t \in T : fail[t] /\ pc[t] = "done" /\ kept[tgt[t]]
\* a session yielded itself for a refused handoff (registry_auto_ready)
NotSelfYielded == ~selfYield
\* with MaxSeats = NT no handoff is ever refused, so a yield there is a reset's
NotResetYield == ~\E t \in T : yld[t]
NotLostRequest == ~\E t \in T : pc[t] = "exit" /\ st[t] = "yielded" /\ ~wake[t] /\ reqs[t] > 0
NotExpired == ~\E s \in S : tear[s] = 1 /\ ~present[s] /\ passes > 0
\* #689: an ON session kept by a reset's yield / by a keep end; resumed by an ON connection; a session an ON connection
\* kept, resumed through an AUTO broker (OnT = OnOne: thread 2 can only present thread 1's session); an ON close ends
NotOnResetKept == ~\E t \in OnT : yld[t] /\ ~kreq[t]
NotOnKeepEnd == ~\E t \in OnT : yld[t] /\ kreq[t]
NotOnResumed == ~\E t \in OnT : resumed[t] /\ pc[t] = "exec" /\ verK[t] > 0
NotAutoResumed == ~\E t \in T \ OnT : resumed[t] /\ pc[t] = "exec" /\ verK[t] > 0
NotOnClosed == ~\E t \in OnT : pc[t] = "deact" /\ orphan[cx[t]] /\ ~fail[t]
=============================================================================
