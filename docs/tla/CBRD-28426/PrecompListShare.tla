-------------------------- MODULE PrecompListShare --------------------------
(* How a parallel scan worker reads the list of an uncorrelated table subquery (ALL, SOME, IN) that its leader ran
   once before the scan (CBRD-28426; engine 2c48c513d8, the merge of PR #8782).

   The leader runs the subquery through its precomp_owner_regu (qexec_precompute_subquery ()) and records the list
   (pre_execution_info::capture_precomp_vals ()). Each worker takes an XASL clone from the shared clone pool, gives
   it the leader's result (task::initialize ()), evaluates rows, gives the clone its own list back (task::finalize ()),
   clears the clone (qexec_clear_xasl (), which destroys the list file its subquery's list object names) and retires
   it to the pool, where a later execution, serial or parallel, takes it.

   A clone holds NR consumers of the subquery: regu variables whose srlist_id->list_id names the subquery's list
   object (xasl->list_id). The compiler builds one srlist per pt_make_regu_subquery () call; an aggregate compiles its
   argument twice (pt_to_aggregate_node (): regu_constant_list, scan_regu_constant_list), so SUM (CASE WHEN c IN
   (subquery) ...) has two consumers with two srlists. precomp_owner_regu is the last one built (consumer NR); a
   buildvalue worker evaluates the aggregate's operands, consumer 1.

   Inject, the open decision of where a worker puts the leader's result:
     "owner_regu"    the engine at 2c48c513d8: the owner's srlist names the leader's list object.
     "list_object"   the clone's list object (the one every srlist names) takes the leader's list's content; the
                     clone's own content is saved and put back in finalize () before the clear.
     "shared_srlist" the compiler gives every consumer of one subquery one srlist; the worker does as "owner_regu".

   Mutant: "none", "worker_rerun" (the worker leaves the clone's subquery unexecuted and runs it at its first
   evaluation), "no_restore", "restore_after_clear", "restore_unsaved" (finalize () puts back a saved content that
   initialize () never saved). Faults: "init_err", initialize () fails before it gives the result. *)
EXTENDS Integers, FiniteSets

CONSTANTS NW, NC, NR, MaxExec, Inject, Mutant, Faults

\* apalache-type: NW Int
\* apalache-type: NC Int
\* apalache-type: NR Int
\* apalache-type: MaxExec Int
\* apalache-type: Inject Str
\* apalache-type: Mutant Str
\* apalache-type: Faults Set(Str)

ASSUME Assm ==
  /\ NW \in Nat /\ NW >= 1 /\ NC \in Nat /\ NC >= NW /\ NR \in Nat /\ NR >= 1 /\ MaxExec \in Nat /\ MaxExec >= 1
  /\ Inject \in {"owner_regu", "list_object", "shared_srlist"}
  /\ Mutant \in {"none", "worker_rerun", "no_restore", "restore_after_clear", "restore_unsaved"}
  /\ Faults \subseteq {"init_err"}

Workers == 1..NW
Clones == 1..NC
Consumers == 1..NR
Srlists == 1..NR
Owner == NR
NoClone == 0
\* the srlist consumer r reads its list through
Srl(r) == IF Inject = "shared_srlist" THEN 1 ELSE r

VARIABLES exec, lpc, runs, lfile, wpc, wcl, evald, pooled, content, saved, ptr, status, ownList, bad

\* apalache-type: exec Int
\* apalache-type: lpc Str
\* apalache-type: runs Int
\* apalache-type: lfile Str
\* apalache-type: wpc Int -> Str
\* apalache-type: wcl Int -> Int
\* apalache-type: evald Int -> Set(Int)
\* apalache-type: pooled Int -> Bool
\* apalache-type: content Int -> Str
\* apalache-type: saved Int -> Str
\* apalache-type: ptr Int -> (Int -> Str)
\* apalache-type: status Int -> Str
\* apalache-type: ownList Int -> Str
\* apalache-type: bad Set(Str)

vars == <<exec, lpc, runs, lfile, wpc, wcl, evald, pooled, content, saved, ptr, status, ownList, bad>>

(* lpc: the leader's block. "pre" before its scan opens, "run" while workers scan, "end" after it cleared.
   lfile: the leader's list file of this execution. wpc: "idle" "inj" "eval" "fin" "clr" "rst" "ret" "done".
   content[c]: what the clone's list object holds, "own" its own list, "leader" the leader's list, "junk" garbage.
   saved[c]: the clone's own content kept by "list_object" ("unset" or "own"). ptr[c][s]: what srlist s names,
   "obj" the clone's list object, "leader" the leader's list object. status[c]: the clone subquery's XASL status.
   ownList[c]: the clone's own list file, "empty" or "result" (the worker ran the subquery itself).
   bad: ghost record of violations. *)

Pristine(c) ==
  /\ content[c] = "own" /\ saved[c] = "unset" /\ status[c] = "init" /\ ownList[c] = "empty"
  /\ \A s \in Srlists : ptr[c][s] = "obj"

Init ==
  /\ exec = 1 /\ lpc = "pre" /\ runs = 0 /\ lfile = "none"
  /\ wpc = [w \in Workers |-> "idle"] /\ wcl = [w \in Workers |-> NoClone] /\ evald = [w \in Workers |-> {}]
  /\ pooled = [c \in Clones |-> TRUE] /\ content = [c \in Clones |-> "own"] /\ saved = [c \in Clones |-> "unset"]
  /\ ptr = [c \in Clones |-> [s \in Srlists |-> "obj"]] /\ status = [c \in Clones |-> "init"]
  /\ ownList = [c \in Clones |-> "empty"] /\ bad = {}

\* query_executor.c:qexec_execute_mainblock_internal () -> qexec_precompute_subquery (): before the scan opens
LPre ==
  /\ lpc = "pre"
  /\ runs' = runs + 1 /\ lfile' = "live" /\ lpc' = "run"
  /\ UNCHANGED <<exec, wpc, wcl, evald, pooled, content, saved, ptr, status, ownList, bad>>

\* px_scan_task.cpp:task::clone_xasl (): xcache_find_xasl_id_for_execute () under m_px_lock_mutex
WAcquire(w, c) ==
  /\ lpc = "run" /\ wpc[w] = "idle" /\ pooled[c]
  /\ pooled' = [pooled EXCEPT ![c] = FALSE] /\ wcl' = [wcl EXCEPT ![w] = c] /\ wpc' = [wpc EXCEPT ![w] = "inj"]
  /\ UNCHANGED <<exec, lpc, runs, lfile, evald, content, saved, ptr, status, ownList, bad>>

\* px_scan_task.cpp:task::initialize (), the aptr loop
WInject(w) ==
  LET c == wcl[w] IN
  /\ wpc[w] = "inj"
  /\ IF Inject = "list_object"
       \* dead-ok: the `list_object` arm of `WInject`, dead in `opt-shared-srlist`.
       THEN /\ saved' = [saved EXCEPT ![c] = content[c]] /\ content' = [content EXCEPT ![c] = "leader"]
            /\ UNCHANGED ptr
       ELSE /\ ptr' = [ptr EXCEPT ![c][Srl(Owner)] = "leader"]
            /\ UNCHANGED <<saved, content>>
  /\ status' = IF Mutant = "worker_rerun" THEN status ELSE [status EXCEPT ![c] = "success"]
  /\ wpc' = [wpc EXCEPT ![w] = "eval"]
  /\ UNCHANGED <<exec, lpc, runs, lfile, wcl, evald, pooled, ownList, bad>>

\* task::execute (): initialize () returned an error, finalize () runs (px_scan_task.cpp:61-67)
WInitErr(w) ==
  /\ "init_err" \in Faults /\ wpc[w] = "inj"
  /\ wpc' = [wpc EXCEPT ![w] = "fin"]
  /\ UNCHANGED <<exec, lpc, runs, lfile, wcl, evald, pooled, content, saved, ptr, status, ownList, bad>>

\* a row's evaluation of consumer r: query_evaluator.c eval_pred () R_EQ_SOME arm, EXECUTE_REGU_VARIABLE_XASL, then
\* eval_some_list_eval () over srlist_id->list_id
WEval(w, r) ==
  LET c == wcl[w]
      target == IF ptr[c][Srl(r)] = "leader" THEN "leader" ELSE content[c]
  IN
  /\ wpc[w] = "eval" /\ r \notin evald[w]
  /\ evald' = [evald EXCEPT ![w] = @ \cup {r}]
  \* EXECUTE_REGU_VARIABLE_XASL runs an unexecuted subquery into its own list object, whatever that holds
  /\ IF status[c] = "init"
       \* dead-ok: a worker runs the subquery; only `mutant-worker-rerun` (a violation ghost).
       THEN /\ runs' = runs + 1 /\ ownList' = [ownList EXCEPT ![c] = "result"] /\ status' = [status EXCEPT ![c] = "success"]
            /\ content' = [content EXCEPT ![c] = "own"]
            /\ bad' = bad \cup {"worker_ran"}
       ELSE /\ UNCHANGED <<runs, ownList, status, content>>
            /\ bad' = bad \cup (IF target = "leader" THEN (IF lfile = "live" THEN {} ELSE {"read_freed"})
                                ELSE IF target = "own" THEN (IF ownList[c] = "result" THEN {} ELSE {"wrong_read"})
                                ELSE {"wrong_read"})
  /\ UNCHANGED <<exec, lpc, lfile, wpc, wcl, pooled, saved, ptr>>

WEvalDone(w) ==
  /\ wpc[w] = "eval" /\ evald[w] = Consumers
  /\ wpc' = [wpc EXCEPT ![w] = "fin"]
  /\ UNCHANGED <<exec, lpc, runs, lfile, wcl, evald, pooled, content, saved, ptr, status, ownList, bad>>

\* the clone gets back what initialize () replaced
Restore(c) ==
  IF Inject = "list_object"
    \* dead-ok: Restore`'s arms as called from `WRestoreLate` (mutant `restore_after_clear` only), and the arm of the option the cfg...
    THEN /\ content' = [content EXCEPT ![c] = IF Mutant = "restore_unsaved"
                                               THEN (IF saved[c] = "own" THEN "own" ELSE "junk")
                                               ELSE IF saved[c] = "own" THEN "own" ELSE content[c]]
         \* dead-ok: Restore`'s arms as called from `WRestoreLate` (mutant `restore_after_clear` only), and the arm of the option the cfg...
         /\ saved' = [saved EXCEPT ![c] = "unset"]
         /\ UNCHANGED ptr
    ELSE /\ ptr' = [ptr EXCEPT ![c][Srl(Owner)] = "obj"]
         /\ UNCHANGED <<content, saved>>

\* px_scan_task.cpp:task::finalize (), the loop before qexec_clear_xasl ()
WFinalize(w) ==
  /\ wpc[w] = "fin"
  \* dead-ok: the no-restore arm of `WFinalize`, mutants only.
  /\ IF Mutant \in {"no_restore", "restore_after_clear"} THEN UNCHANGED <<content, saved, ptr>> ELSE Restore(wcl[w])
  /\ wpc' = [wpc EXCEPT ![w] = "clr"]
  /\ UNCHANGED <<exec, lpc, runs, lfile, wcl, evald, pooled, status, ownList, bad>>

\* query_executor.c:qexec_clear_xasl () -> qexec_clear_xasl_head (): qfile_destroy_list () of the list object
WClear(w) ==
  LET c == wcl[w] IN
  /\ wpc[w] = "clr"
  /\ IF content[c] = "leader"
       \* dead-ok: the clear destroys the leader's list, a violation ghost (mutants only).
       THEN /\ lfile' = "gone" /\ bad' = bad \cup {"leader_freed"}
       ELSE UNCHANGED <<lfile, bad>>
  /\ ownList' = [ownList EXCEPT ![c] = "empty"] /\ status' = [status EXCEPT ![c] = "init"]
  /\ wpc' = [wpc EXCEPT ![w] = IF Mutant = "restore_after_clear" THEN "rst" ELSE "ret"]
  /\ UNCHANGED <<exec, lpc, runs, wcl, evald, pooled, content, saved, ptr>>

WRestoreLate(w) ==
  /\ wpc[w] = "rst"
  /\ Restore(wcl[w])
  \* dead-ok: WRestoreLate`, mutant only.
  /\ wpc' = [wpc EXCEPT ![w] = "ret"]
  /\ UNCHANGED <<exec, lpc, runs, lfile, wcl, evald, pooled, status, ownList, bad>>

\* xcache_retire_clone (): the clone goes back to the pool
WRetire(w) ==
  LET c == wcl[w] IN
  /\ wpc[w] = "ret"
  /\ pooled' = [pooled EXCEPT ![c] = TRUE] /\ wcl' = [wcl EXCEPT ![w] = NoClone] /\ wpc' = [wpc EXCEPT ![w] = "done"]
  /\ bad' = bad \cup (IF Pristine(c) THEN {} ELSE {"dirty_pool"})
  /\ UNCHANGED <<exec, lpc, runs, lfile, evald, content, saved, ptr, status, ownList>>

\* the leader clears its block after every worker joined: its subquery's list file is destroyed
LClear ==
  /\ lpc = "run" /\ \A w \in Workers : wpc[w] = "done"
  /\ lfile' = "gone" /\ lpc' = "end"
  /\ UNCHANGED <<exec, runs, wpc, wcl, evald, pooled, content, saved, ptr, status, ownList, bad>>

\* the next execution of the same plan, on clones from the same pool
LNext ==
  /\ lpc = "end" /\ exec < MaxExec
  /\ exec' = exec + 1 /\ lpc' = "pre" /\ runs' = 0 /\ lfile' = "none"
  /\ wpc' = [w \in Workers |-> "idle"] /\ evald' = [w \in Workers |-> {}]
  /\ UNCHANGED <<wcl, pooled, content, saved, ptr, status, ownList, bad>>

Done == lpc = "end" /\ exec = MaxExec /\ UNCHANGED vars

Next ==
  \/ LPre \/ LClear \/ LNext \/ Done
  \/ \E w \in Workers :
       \/ \E c \in Clones : WAcquire(w, c)
       \/ WInject(w) \/ WInitErr(w) \/ WEvalDone(w) \/ WFinalize(w) \/ WClear(w) \/ WRestoreLate(w) \/ WRetire(w)
       \/ \E r \in Consumers : WEval(w, r)

Spec == Init /\ [][Next]_vars

(* ---------------------------------------------------------------- properties *)

TypeOK ==
  /\ exec \in 1..MaxExec /\ lpc \in {"pre", "run", "end"} /\ runs \in 0..(1 + NW) /\ lfile \in {"none", "live", "gone"}
  /\ DOMAIN wpc = Workers /\ DOMAIN wcl = Workers /\ DOMAIN evald = Workers
  /\ \A w \in Workers : wpc[w] \in {"idle", "inj", "eval", "fin", "clr", "rst", "ret", "done"}
                        /\ wcl[w] \in 0..NC /\ evald[w] \subseteq Consumers
  /\ DOMAIN pooled = Clones /\ DOMAIN content = Clones /\ DOMAIN saved = Clones /\ DOMAIN ptr = Clones
  /\ DOMAIN status = Clones /\ DOMAIN ownList = Clones
  /\ \A c \in Clones : /\ pooled[c] \in BOOLEAN /\ content[c] \in {"own", "leader", "junk"}
                       /\ saved[c] \in {"unset", "own"} /\ status[c] \in {"init", "success"}
                       /\ ownList[c] \in {"empty", "result"}
                       /\ DOMAIN ptr[c] = Srlists /\ \A s \in Srlists : ptr[c][s] \in {"obj", "leader"}
  /\ bad \subseteq {"wrong_read", "worker_ran", "read_freed", "leader_freed", "dirty_pool"}

\* C1: every consumer a worker evaluates reads the result the leader ran for this execution
SameAnswer == "wrong_read" \notin bad /\ "read_freed" \notin bad
\* C2: the subquery runs once per execution, on the leader
RunsOnce == "worker_ran" \notin bad /\ runs <= 1
\* C3: no worker destroys the leader's list
LeaderListKept == "leader_freed" \notin bad
\* C4: a clone goes back to the pool as it came
CleanPool == "dirty_pool" \notin bad /\ \A c \in Clones : pooled[c] => Pristine(c)

\* witnesses
NotAllExecuted == ~(lpc = "end" /\ exec = MaxExec)
\* a worker whose initialize () failed finished: it evaluated no row
NotInitErrDone == ~\E w \in Workers : wpc[w] = "done" /\ evald[w] = {}

(* ---------------------------------------------------------------- inductive invariant (Mutant = "none") *)

Injected(c) ==
  IF Inject = "list_object"
    THEN content[c] = "leader" /\ saved[c] = "own" /\ \A s \in Srlists : ptr[c][s] = "obj"
    ELSE /\ content[c] = "own" /\ saved[c] = "unset"
         /\ \A s \in Srlists : ptr[c][s] = (IF s = Srl(Owner) THEN "leader" ELSE "obj")

Restored(c) == content[c] = "own" /\ saved[c] = "unset" /\ \A s \in Srlists : ptr[c][s] = "obj"

HoldOK ==
  /\ \A w \in Workers : (wpc[w] \in {"idle", "done"}) <=> (wcl[w] = NoClone)
  /\ \A w \in Workers : wcl[w] # NoClone => wcl[w] \in Clones /\ ~pooled[wcl[w]]
  /\ \A w1, w2 \in Workers : w1 # w2 /\ wcl[w1] # NoClone => wcl[w1] # wcl[w2]
  /\ \A c \in Clones : ~pooled[c] => \E w \in Workers : wcl[w] = c

LeaderOK ==
  /\ lpc = "pre" => runs = 0 /\ lfile = "none" /\ \A w \in Workers : wpc[w] = "idle"
  /\ lpc = "run" => runs = 1 /\ lfile = "live"
  /\ lpc = "end" => runs = 1 /\ lfile = "gone" /\ \A w \in Workers : wpc[w] = "done"

PhaseOK ==
  \A w \in Workers : LET c == wcl[w] IN
    /\ wpc[w] = "inj" => Pristine(c)
    /\ wpc[w] = "eval" => Injected(c) /\ status[c] = "success" /\ ownList[c] = "empty"
    /\ wpc[w] = "fin" => (Injected(c) /\ status[c] = "success" /\ ownList[c] = "empty") \/ Pristine(c)
    /\ wpc[w] = "clr" => Restored(c) /\ ownList[c] = "empty"
    /\ wpc[w] = "rst" => FALSE
    /\ wpc[w] = "ret" => Pristine(c)
    /\ wpc[w] = "idle" => evald[w] = {}

IndInv ==
  /\ TypeOK
  /\ HoldOK
  /\ LeaderOK
  /\ PhaseOK
  /\ SameAnswer
  /\ RunsOnce
  /\ LeaderListKept
  /\ CleanPool
=============================================================================
