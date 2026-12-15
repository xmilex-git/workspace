---------------------------- MODULE MemoryImpl ----------------------------
(* The session memory limits of #676 as implemented (fork wip/676 71c6cc57df), one action per section of the code.
   It refines Memory (HardCheck "self", SoftAction "yield") through the mapping at the end. What the implementation
   has and the design does not:
     - the hard check raises a flag (enter_server, and session_memory_hard_take once more before the reply:
       ctx->mem_hard_hit), and the reply turns the request into -1433 with a rollback; an END_TRAN is a request of
       its own, never checked (BeginRel, ReplyRel);
     - the reclaim decision (cas_server_memory_reclaim_due, registry_auto_reclaim) and a yield end the request loop;
       the thread that served the connection then retires in five sections of driver_session_run:
         DropBegin  session_drop_client_context_begin: csc_dropping under the state mutex (a dropping retirement)
         KeepPub    xsession_end_session's keep: csc_kept = csc_p != NULL && !csc_dropping (session.c:1024)
         FreeConn   css_free_conn: the session's reference and the seat go
         Deact      csc_deactivate: the bracket mutex is released
         DropEnd    session_drop_client_context_end (csc_p = NULL, csc_kept, when it still owns the context),
                    then csc_retire_and_delete of the context it owned;
     - a claim (session_claim_kept_context: csc_kept && ref_count == 0, under the state mutex) may come before the
       old thread released the bracket; the new thread's csc_activate then waits on the bracket mutex (Act);
     - a claim of a session kept without a context logs in afresh with a new one (cold resume);
     - the session control daemon may remove a kept session with no reference (its timeout ran out) and retire its
       context: session_state_uninit -> csc_retire_and_delete, which waits for the bracket mutex, so the context is
       deleted when the bracket's holder releases it (Expire; "dying" until then). Memory has no such step: the
       refinement is checked with UseExpire FALSE, the implementation's own invariants with it TRUE.
   MAP.md has the map. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
  \* @type: Set(Str);
  S,
  \* @type: Set(Str);
  Dba,
  \* @type: Set(Int);
  T,
  \* @type: Int;
  Soft,
  \* @type: Int;
  Hard,
  \* @type: Int;
  MaxMem,
  \* @type: Int;
  MaxCtx,
  \* @type: Bool;
  UseExpire,
  \* @type: Str;
  Mutant

ASSUME Dba \subseteq S /\ Hard > 0 /\ Soft < Hard /\ Hard < MaxMem /\ MaxMem <= 5 /\ MaxCtx <= 4

VARIABLES
  \* @type: Str -> Str;
  st,        \* the client's side: "new", "att" (a connection's thread serves it), "kept", "gone"
  \* @type: Str -> Bool;
  act,       \* the serving thread is inside the session's bracket (csc_activate returned)
  \* @type: Str -> Bool;
  tran,
  \* @type: Str -> Bool;
  fresh,     \* the CAS state of a connection is in-transaction from its start (cas_server_support.cpp:316) until an END_TRAN
  \* @type: Str -> Str;
  req,       \* the driver request: "none", "stmt", "rel" (END_TRAN)
  \* @type: Str -> Bool;
  hit,       \* ctx->mem_hard_hit
  \* @type: Str -> Bool;
  due,       \* ctx->mem_reclaim_due
  \* @type: Str -> Int;
  pin,
  \* @type: Str -> Int;
  loose,
  \* @type: Str -> Int;
  tidx,      \* the serving thread's tran index (its seat)
  \* @type: Bool;
  over,
  \* @type: Str -> Str;
  rp,        \* the retiring thread: "-", "fin", "beg", "pub", "free", "deact"
  \* @type: Str -> Bool;
  drop,      \* drop_context
  \* @type: Str -> Int;
  rt,        \* the retiring thread's tran index, until css_free_conn
  \* @type: Str -> Int;
  rc,        \* the retiring thread's context (ctx of driver_session_run), in its bracket until csc_deactivate
  \* @type: Str -> Bool;
  sess,      \* the session state is in the hashmap
  \* @type: Str -> Bool;
  kept,      \* csc_kept
  \* @type: Str -> Bool;
  dropping,  \* csc_dropping
  \* @type: Str -> Int;
  ref,       \* ref_count
  \* @type: Str -> Int;
  cscp,      \* csc_p (0: none)
  \* @type: Str -> Int;
  cur,       \* the context of the serving thread (0: none)
  \* @type: Int -> Str;
  ctx,       \* "free" (unused), "live", "dying" (retired by the daemon, deleted at its bracket's release), "gone"
  \* @type: Set(Str);
  ghost

vars == <<st, act, tran, fresh, req, hit, due, pin, loose, tidx, over, rp, drop, rt, rc, sess, kept, dropping, ref, cscp,
          cur, ctx, ghost>>

NoT == 0
Ctx == 1..MaxCtx
Ghosts == {"badStart", "badConnect", "okOverHard", "unsafeReclaim", "useFree", "doubleFree", "cold"}
Mem(s) == pin[s] + loose[s]
Retiring(s) == rp[s] \in {"fin", "beg", "pub", "free"}
SeatHolders(t) == {h \in S : (st[h] = "att" /\ tidx[h] = t) \/ (rp[h] # "-" /\ rt[h] = t)}
FreeT == {t \in T : SeatHolders(t) = {}}
Refused(s) == over /\ s \notin Dba
Flag(g, c) == IF c THEN ghost \cup {g} ELSE ghost
Safe(s) == st[s] = "att" /\ act[s] /\ req[s] = "none" /\ ~tran[s] /\ ~fresh[s]
Due(s) == due[s] \/ (Soft > 0 /\ Mem(s) > Soft)
InBracket(c) == (\E h \in S : st[h] = "att" /\ act[h] /\ cur[h] = c) \/ (\E h \in S : Retiring(h) /\ rc[h] = c)
Referenced(c) == \E h \in S : cur[h] = c \/ (rp[h] # "-" /\ rc[h] = c) \/ cscp[h] = c
\* a context number not in use: never used, or deleted and referenced by no one (a new allocation)
FreshCtx == {c \in Ctx : ctx[c] \in {"free", "gone"} /\ ~Referenced(c)}
Retire(c) == IF InBracket(c) THEN "dying" ELSE "gone"

TypeOK ==
  /\ st \in [S -> {"new", "att", "kept", "gone"}]
  /\ act \in [S -> BOOLEAN]
  /\ tran \in [S -> BOOLEAN]
  /\ fresh \in [S -> BOOLEAN]
  /\ req \in [S -> {"none", "stmt", "rel"}]
  /\ hit \in [S -> BOOLEAN]
  /\ due \in [S -> BOOLEAN]
  /\ pin \in [S -> 0..MaxMem]
  /\ loose \in [S -> 0..MaxMem]
  /\ tidx \in [S -> T \cup {NoT}]
  /\ over \in BOOLEAN
  /\ rp \in [S -> {"-", "fin", "beg", "pub", "free", "deact"}]
  /\ drop \in [S -> BOOLEAN]
  /\ rt \in [S -> T \cup {NoT}]
  /\ rc \in [S -> 0..MaxCtx]
  /\ sess \in [S -> BOOLEAN]
  /\ kept \in [S -> BOOLEAN]
  /\ dropping \in [S -> BOOLEAN]
  /\ ref \in [S -> 0..1]
  /\ cscp \in [S -> 0..MaxCtx]
  /\ cur \in [S -> 0..MaxCtx]
  /\ ctx \in [Ctx -> {"free", "live", "dying", "gone"}]
  /\ ghost \in SUBSET Ghosts

Init ==
  /\ st = [s \in S |-> "new"]
  /\ act = [s \in S |-> FALSE]
  /\ tran = [s \in S |-> FALSE]
  /\ fresh = [s \in S |-> FALSE]
  /\ req = [s \in S |-> "none"]
  /\ hit = [s \in S |-> FALSE]
  /\ due = [s \in S |-> FALSE]
  /\ pin = [s \in S |-> 0]
  /\ loose = [s \in S |-> 0]
  /\ tidx = [s \in S |-> NoT]
  /\ over = FALSE
  /\ rp = [s \in S |-> "-"]
  /\ drop = [s \in S |-> FALSE]
  /\ rt = [s \in S |-> NoT]
  /\ rc = [s \in S |-> 0]
  /\ sess = [s \in S |-> FALSE]
  /\ kept = [s \in S |-> FALSE]
  /\ dropping = [s \in S |-> FALSE]
  /\ ref = [s \in S |-> 0]
  /\ cscp = [s \in S |-> 0]
  /\ cur = [s \in S |-> 0]
  /\ ctx = [c \in Ctx |-> "free"]
  /\ ghost = {}

(* driver_session_run of a new connection: a fresh context, its login registers a fresh session (db_restart_ex,
   session_check_session adopts the context); the login is refused at the server memory limit outside the DBA
   group *)
Connect(s) ==
  /\ st[s] = "new"
  /\ FreeT # {} /\ FreshCtx # {}
  /\ (~Refused(s) \/ Mutant = "no_refuse_connect")
  /\ \E t \in FreeT, c \in FreshCtx :
       /\ tidx' = [tidx EXCEPT ![s] = t]
       /\ ctx' = [ctx EXCEPT ![c] = "live"]
       /\ cscp' = [cscp EXCEPT ![s] = c]
       /\ cur' = [cur EXCEPT ![s] = c]
  /\ st' = [st EXCEPT ![s] = "att"]
  /\ act' = [act EXCEPT ![s] = TRUE]
  /\ fresh' = [fresh EXCEPT ![s] = TRUE]
  /\ sess' = [sess EXCEPT ![s] = TRUE]
  /\ ref' = [ref EXCEPT ![s] = 1]
  /\ ghost' = Flag("badConnect", Refused(s))
  /\ UNCHANGED <<tran, req, hit, due, pin, loose, over, rp, drop, rt, rc, kept, dropping>>

(* session_claim_kept_context, then the login on it (refused at the server memory limit outside the DBA group:
   session_rekeep_client_context puts it back, which the guard stands for). With a context the thread activates it
   (Act); without one it logs in afresh with a fresh context, which the session adopts *)
Claim(s) ==
  /\ st[s] = "kept" /\ sess[s] /\ kept[s] /\ ref[s] = 0
  /\ FreeT # {}
  /\ (~Refused(s) \/ Mutant = "no_refuse_connect")
  /\ cscp[s] = 0 => FreshCtx # {}
  /\ \E t \in FreeT : tidx' = [tidx EXCEPT ![s] = t]
  /\ st' = [st EXCEPT ![s] = "att"]
  /\ fresh' = [fresh EXCEPT ![s] = TRUE]
  /\ kept' = [kept EXCEPT ![s] = FALSE]
  /\ ref' = [ref EXCEPT ![s] = 1]
  /\ IF cscp[s] # 0
       THEN /\ cur' = [cur EXCEPT ![s] = cscp[s]]
            /\ act' = [act EXCEPT ![s] = FALSE]
            /\ ghost' = Flag("badConnect", Refused(s))
            /\ UNCHANGED <<ctx, cscp>>
       ELSE /\ \E c \in FreshCtx :
                 /\ ctx' = [ctx EXCEPT ![c] = "live"]
                 /\ cscp' = [cscp EXCEPT ![s] = c]
                 /\ cur' = [cur EXCEPT ![s] = c]
            /\ act' = [act EXCEPT ![s] = TRUE]
            /\ ghost' = Flag("badConnect", Refused(s)) \cup {"cold"}
  /\ UNCHANGED <<tran, req, hit, due, pin, loose, over, rp, drop, rt, rc, sess, dropping>>

(* csc_activate of the claimed context: the bracket mutex, once no other thread holds it *)
Act(s) ==
  /\ st[s] = "att" /\ ~act[s]
  /\ ~InBracket(cur[s])
  /\ act' = [act EXCEPT ![s] = TRUE]
  /\ ghost' = Flag("useFree", ctx[cur[s]] # "live")
  /\ UNCHANGED <<fresh, st, tran, req, hit, due, pin, loose, tidx, over, rp, drop, rt, rc, sess, kept, dropping, ref, cscp,
                 cur, ctx>>

(* cas_process_request of PREPARE, EXECUTE, PREPARE_AND_EXECUTE, EXECUTE_BATCH, EXECUTE_ARRAY: refused at the
   server memory limit outside the DBA group (fn_server_memory_refused); cas_server_memory_request_begin arms the
   hard limit *)
BeginStmt(s) ==
  /\ st[s] = "att" /\ act[s] /\ req[s] = "none"
  /\ ~(Safe(s) /\ Due(s))
  /\ (~Refused(s) \/ Mutant = "no_refuse_stmt")
  /\ req' = [req EXCEPT ![s] = "stmt"]
  /\ tran' = [tran EXCEPT ![s] = TRUE]
  /\ ghost' = Flag("badStart", Refused(s))
  /\ UNCHANGED <<fresh, st, act, hit, due, pin, loose, tidx, over, rp, drop, rt, rc, sess, kept, dropping, ref, cscp, cur, ctx>>

(* END_TRAN: the request's hard limit is 0, the refusal does not apply *)
BeginRel(s) ==
  /\ st[s] = "att" /\ act[s] /\ req[s] = "none" /\ (tran[s] \/ fresh[s])
  /\ (~Refused(s) \/ Mutant # "refuse_commit")
  \* dead-ok: `BeginRel`'s `req'` inside `ENABLED BeginRel(s)`; not dead: `EndTranOpen` evaluates the action under ENABLED (as `Mem...
  /\ req' = [req EXCEPT ![s] = "rel"]
  /\ UNCHANGED <<fresh, st, act, tran, hit, due, pin, loose, tidx, over, rp, drop, rt, rc, sess, kept, dropping, ref, cscp,
                 cur, ctx, ghost>>

ReplyRel(s) ==
  /\ st[s] = "att" /\ req[s] = "rel"
  /\ req' = [req EXCEPT ![s] = "none"]
  /\ tran' = [tran EXCEPT ![s] = FALSE]
  /\ fresh' = [fresh EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<st, act, hit, due, pin, loose, tidx, over, rp, drop, rt, rc, sess, kept, dropping, ref, cscp, cur,
                 ctx, ghost>>

(* the statement's client half grows: parser blocks, workspace objects, the reply buffer *)
Grow(s) ==
  /\ st[s] = "att" /\ req[s] = "stmt" /\ ~hit[s]
  /\ Mem(s) < MaxMem
  /\ \/ pin' = [pin EXCEPT ![s] = @ + 1] /\ UNCHANGED loose
     \/ loose' = [loose EXCEPT ![s] = @ + 1] /\ UNCHANGED pin
  /\ UNCHANGED <<fresh, st, act, tran, req, hit, due, tidx, over, rp, drop, rt, rc, sess, kept, dropping, ref, cscp, cur, ctx,
                 ghost>>

(* enter_server, or session_memory_hard_take before the reply, finds the session over its hard limit *)
Hit(s) ==
  /\ st[s] = "att" /\ req[s] = "stmt" /\ ~hit[s]
  /\ Mem(s) > Hard
  /\ Mutant # "no_check"
  /\ hit' = [hit EXCEPT ![s] = TRUE]
  /\ UNCHANGED <<fresh, st, act, tran, req, due, pin, loose, tidx, over, rp, drop, rt, rc, sess, kept, dropping, ref, cscp,
                 cur, ctx, ghost>>

(* the reply: cas_server_memory_hard_reply turns a hit into -1433 and rolls back (session_memory_hard_take sets
   the reclaim due); otherwise the request's own reply *)
ReplyStmt(s) ==
  /\ st[s] = "att" /\ req[s] = "stmt"
  /\ (hit[s] \/ Mem(s) <= Hard \/ Mutant \in {"no_end_check", "no_check"})
  /\ IF hit[s]
       THEN /\ tran' = [tran EXCEPT ![s] = FALSE]
            /\ fresh' = [fresh EXCEPT ![s] = FALSE]
            /\ due' = [due EXCEPT ![s] = TRUE]
            /\ UNCHANGED ghost
       ELSE /\ ghost' = Flag("okOverHard", Mem(s) > Hard)
            /\ UNCHANGED <<tran, fresh, due>>
  /\ hit' = [hit EXCEPT ![s] = FALSE]
  /\ req' = [req EXCEPT ![s] = "none"]
  /\ UNCHANGED <<st, act, pin, loose, tidx, over, rp, drop, rt, rc, sess, kept, dropping, ref, cscp, cur, ctx>>

\* the serving thread leaves the request loop and starts to retire, keeping its seat and its bracket
Leave(s, d) ==
  /\ st' = [st EXCEPT ![s] = "kept"]
  /\ act' = [act EXCEPT ![s] = FALSE]
  /\ rp' = [rp EXCEPT ![s] = "fin"]
  /\ drop' = [drop EXCEPT ![s] = d]
  /\ rt' = [rt EXCEPT ![s] = tidx[s]]
  /\ rc' = [rc EXCEPT ![s] = cur[s]]
  /\ tidx' = [tidx EXCEPT ![s] = NoT]
  /\ cur' = [cur EXCEPT ![s] = 0]

(* after a reply, at a detachable point (connection_is_detachable): the reclaim (registry_auto_reclaim) *)
Reclaim(s) ==
  /\ IF Mutant = "reclaim_in_tran"
       THEN st[s] = "att" /\ act[s] /\ req[s] = "none" /\ Due(s) /\ ~fresh[s]
       ELSE Safe(s) /\ Due(s)
  /\ rp[s] = "-"
  /\ ghost' = Flag("unsafeReclaim", tran[s])
  /\ Leave(s, TRUE)
  /\ due' = [due EXCEPT ![s] = FALSE]
  /\ tran' = [tran EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<fresh, req, hit, pin, loose, over, sess, kept, dropping, ref, cscp, ctx>>

(* a yield for a seat or a broker reset (#672): drop_context only over the soft limit *)
Yield(s) ==
  /\ Safe(s) /\ ~due[s]
  /\ rp[s] = "-"
  /\ Leave(s, Soft > 0 /\ Mem(s) > Soft /\ Mutant # "yield_keeps_over")
  /\ UNCHANGED <<fresh, tran, req, hit, due, pin, loose, over, sess, kept, dropping, ref, cscp, ctx, ghost>>

DropBegin(s) ==
  /\ rp[s] = "fin" /\ drop[s]
  /\ rp' = [rp EXCEPT ![s] = "beg"]
  /\ dropping' = [dropping EXCEPT ![s] = sess[s]]
  /\ UNCHANGED <<fresh, st, act, tran, req, hit, due, pin, loose, tidx, over, drop, rt, rc, sess, kept, ref, cscp, cur, ctx,
                 ghost>>

KeepPub(s) ==
  /\ (rp[s] = "fin" /\ ~drop[s]) \/ rp[s] = "beg"
  /\ rp' = [rp EXCEPT ![s] = "pub"]
  /\ kept' = [kept EXCEPT ![s] = sess[s] /\ cscp[s] # 0 /\ (~dropping[s] \/ Mutant = "publish_before_reset")]
  /\ UNCHANGED <<fresh, st, act, tran, req, hit, due, pin, loose, tidx, over, drop, rt, rc, sess, dropping, ref, cscp, cur, ctx,
                 ghost>>

FreeConn(s) ==
  /\ rp[s] = "pub"
  /\ rp' = [rp EXCEPT ![s] = "free"]
  /\ rt' = [rt EXCEPT ![s] = NoT]
  /\ ref' = [ref EXCEPT ![s] = 0]
  /\ UNCHANGED <<fresh, st, act, tran, req, hit, due, pin, loose, tidx, over, drop, rc, sess, kept, dropping, cscp, cur, ctx,
                 ghost>>

(* csc_deactivate: a context the daemon retired meanwhile is deleted by the daemon now *)
Deact(s) ==
  /\ rp[s] = "free"
  /\ rp' = [rp EXCEPT ![s] = IF drop[s] THEN "deact" ELSE "-"]
  /\ ctx' = IF ctx[rc[s]] = "dying" THEN [ctx EXCEPT ![rc[s]] = "gone"] ELSE ctx
  /\ rc' = [rc EXCEPT ![s] = IF drop[s] THEN @ ELSE 0]
  /\ UNCHANGED <<fresh, st, act, tran, req, hit, due, pin, loose, tidx, over, drop, rt, sess, kept, dropping, ref, cscp, cur,
                 ghost>>

(* session_drop_client_context_end, and csc_retire_and_delete of the context it owned *)
DropEnd(s) ==
  /\ rp[s] = "deact"
  /\ LET c == rc[s]
         owned == sess[s] /\ dropping[s] /\ cscp[s] = c
         delete == owned \/ Mutant = "delete_unowned"
     IN /\ cscp' = [cscp EXCEPT ![s] = IF owned THEN 0 ELSE @]
        /\ kept' = [kept EXCEPT ![s] = IF owned THEN TRUE ELSE @]
        /\ ctx' = IF delete THEN [ctx EXCEPT ![c] = Retire(c)] ELSE ctx
        /\ ghost' = Flag("doubleFree", delete /\ ctx[c] = "gone")
        \* the memory goes with the context, unless a thread still in its bracket keeps it (a claim, Mutant only)
        /\ pin' = [pin EXCEPT ![s] = IF (owned \/ ~sess[s]) /\ ~InBracket(c) THEN 0 ELSE @]
        /\ loose' = [loose EXCEPT ![s] = IF (owned \/ ~sess[s]) /\ ~InBracket(c) THEN 0 ELSE @]
  /\ dropping' = [dropping EXCEPT ![s] = FALSE]
  /\ rp' = [rp EXCEPT ![s] = "-"]
  /\ drop' = [drop EXCEPT ![s] = FALSE]
  /\ rc' = [rc EXCEPT ![s] = 0]
  /\ UNCHANGED <<fresh, st, act, tran, req, hit, due, tidx, over, rt, sess, ref, cur>>

(* the driver closes: rollback, the session ends with its connection and its context is retired *)
Disconnect(s) ==
  /\ st[s] = "att" /\ act[s] /\ req[s] = "none" /\ rp[s] = "-"
  /\ st' = [st EXCEPT ![s] = "gone"]
  /\ act' = [act EXCEPT ![s] = FALSE]
  /\ tidx' = [tidx EXCEPT ![s] = NoT]
  /\ tran' = [tran EXCEPT ![s] = FALSE]
  /\ sess' = [sess EXCEPT ![s] = FALSE]
  /\ ref' = [ref EXCEPT ![s] = 0]
  /\ ctx' = [ctx EXCEPT ![cur[s]] = "gone"]
  /\ cscp' = [cscp EXCEPT ![s] = 0]
  /\ cur' = [cur EXCEPT ![s] = 0]
  /\ pin' = [pin EXCEPT ![s] = 0]
  /\ loose' = [loose EXCEPT ![s] = 0]
  /\ due' = [due EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<fresh, req, hit, over, rp, drop, rt, rc, kept, dropping, ghost>>

(* the session control daemon removes a session with no reference; its context is retired *)
Expire(s) ==
  /\ UseExpire
  /\ sess[s] /\ ref[s] = 0
  \* dead-ok: `Expire`'s effects; dead only in `MemoryImpl.refines` and `MemoryImpl.live` (`UseExpire = FALSE`: `Memory` has no exp...
  /\ sess' = [sess EXCEPT ![s] = FALSE]
  /\ kept' = [kept EXCEPT ![s] = FALSE]
  /\ cscp' = [cscp EXCEPT ![s] = 0]
  /\ ctx' = IF cscp[s] = 0 THEN ctx ELSE [ctx EXCEPT ![cscp[s]] = Retire(cscp[s])]
  /\ st' = [st EXCEPT ![s] = IF st[s] = "kept" THEN "gone" ELSE @]
  /\ pin' = [pin EXCEPT ![s] = IF rp[s] = "-" THEN 0 ELSE @]
  /\ loose' = [loose EXCEPT ![s] = IF rp[s] = "-" THEN 0 ELSE @]
  /\ UNCHANGED <<fresh, act, tran, req, hit, due, tidx, over, rp, drop, rt, rc, dropping, ref, cur, ghost>>

Sample ==
  /\ over' = ~over
  /\ UNCHANGED <<fresh, st, act, tran, req, hit, due, pin, loose, tidx, rp, drop, rt, rc, sess, kept, dropping, ref, cscp,
                 cur, ctx, ghost>>

Finished ==
  /\ \A s \in S : st[s] = "gone"
  /\ UNCHANGED vars

Next ==
  \/ \E s \in S : \/ Connect(s) \/ Claim(s) \/ Act(s) \/ BeginStmt(s) \/ BeginRel(s) \/ ReplyRel(s) \/ Grow(s)
                  \/ Hit(s) \/ ReplyStmt(s) \/ Reclaim(s) \/ Yield(s) \/ DropBegin(s) \/ KeepPub(s) \/ FreeConn(s)
                  \/ Deact(s) \/ DropEnd(s) \/ Disconnect(s) \/ Expire(s)
  \/ Sample
  \/ Finished

Fairness ==
  \A s \in S : /\ WF_vars(Hit(s)) /\ WF_vars(ReplyStmt(s)) /\ WF_vars(Reclaim(s)) /\ WF_vars(DropBegin(s))
               /\ WF_vars(KeepPub(s)) /\ WF_vars(FreeConn(s)) /\ WF_vars(Deact(s)) /\ WF_vars(DropEnd(s))

Spec == Init /\ [][Next]_vars
LiveSpec == Spec /\ Fairness

----------------------------------------------------------------------------
(* the claims on the implementation *)
NoRefusedWork == "badStart" \notin ghost /\ "badConnect" \notin ghost
NoOkOverHard == "okOverHard" \notin ghost
ReclaimSafe == "unsafeReclaim" \notin ghost
\* C7: one thread in a context's bracket at a time, a serving thread's context is live, nothing deleted twice
OneOwner ==
  /\ \A s, x \in S : (s # x /\ st[s] = "att" /\ act[s] /\ st[x] = "att" /\ act[x]) => cur[s] # cur[x]
  /\ \A s, x \in S : (st[s] = "att" /\ act[s] /\ Retiring(x)) => cur[s] # rc[x]
  /\ \A s \in S : (st[s] = "att" /\ act[s]) => ctx[cur[s]] = "live"
  /\ "useFree" \notin ghost /\ "doubleFree" \notin ghost
\* C10: a kept session holds its memory only under its soft limit, or while its dropping retirement runs
KeptBounded == \A s \in S : (st[s] = "kept" /\ ~(drop[s] /\ rp[s] # "-") /\ Soft > 0) => Mem(s) <= Soft
\* a session's context is live; a live context belongs to someone
CtxOwned == \A s \in S : (sess[s] /\ cscp[s] # 0) => ctx[cscp[s]] = "live"
NoLeak == \A c \in Ctx : ctx[c] = "live" => Referenced(c)
\* C2: END_TRAN of an open transaction is never refused
EndTranOpen == \A s \in S : (st[s] = "att" /\ act[s] /\ req[s] = "none" /\ tran[s]) => ENABLED BeginRel(s)

SoftBack == \A s \in S : (Safe(s) /\ Soft > 0 /\ Mem(s) > Soft) ~> (Mem(s) <= Soft \/ st[s] = "gone")
HardStops == \A s \in S : (st[s] = "att" /\ req[s] = "stmt" /\ Mem(s) > Hard) ~> (req[s] # "stmt")

NotHardFail == ~\E s \in S : due[s]
NotColdResume == ~("cold" \in ghost /\ \E s \in S : st[s] = "att" /\ act[s] /\ tran[s])
NotClaimBeforeDeact == ~\E s \in S : st[s] = "att" /\ ~act[s] /\ rp[s] = "free"
NotExpiredWhileDropping == ~\E s \in S : rp[s] = "deact" /\ ~sess[s]
NotKeptWarm == ~\E s \in S : st[s] = "kept" /\ rp[s] = "-" /\ cscp[s] # 0 /\ Mem(s) > 0
NotFinished == ~(\A s \in S : st[s] = "gone")

----------------------------------------------------------------------------
(* the refinement of Memory *)
AbsStmt == [s \in S |-> IF req[s] = "stmt" THEN (IF hit[s] THEN "fail" ELSE "run") ELSE "none"]
AbsReset == [s \in S |-> drop[s] /\ rp[s] # "-"]
AbsGhost == ghost \cap {"badStart", "badConnect", "okOverHard", "unsafeReclaim"}

M == INSTANCE Memory WITH
       HardCheck <- "self", SoftAction <- "yield", Mutant <- "none",
       stmt <- AbsStmt, hardAfter <- due, done <- [s \in S |-> FALSE], reset <- AbsReset, dq <- {},
       ghost <- AbsGhost

Refines == M!Spec
=============================================================================
