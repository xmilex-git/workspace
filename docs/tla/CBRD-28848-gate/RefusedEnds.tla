---------------------------- MODULE RefusedEnds ----------------------------
(* A statement that was refused memory ends with an error (runtime_memory.c rtmem_must_refuse, rtmem_heap_is_aborted_slow,
   rtmem_cancel_all_aborts_locked; query_executor.c qexec_must_fail).

   The leader and a worker of one statement share its account. The scan puts an abort on the account while the use is
   over the limit, and only the scan takes it back once the use is below it. A thread that looks in between, when a refused
   block has gone back or another session has given memory back, is not refused and not told. The
   caller of a refused copy may go on with a NULL instead of the error. The leader looks at the mark after the worker
   ended, before the rows of the statement stay. The account is used again by the next statement of the thread.
   SELECT INCR () commits its increment in the middle (qexec_execute_selupd_list): the leader sets no-abort on the account,
   looks at the mark, commits, and goes on alone with the functions of its one row (rtmem_heap_set_no_abort). *)
EXTENDS Integers

CONSTANTS
  \* @type: Int;
  MaxStmt,
  \* @type: Str;
  Mutant

VARIABLES
  \* @type: Str -> Str;
  pc,
  \* @type: Bool;
  over,
  \* @type: Bool;
  abort,
  \* @type: Bool;
  mark,
  \* @type: Bool;
  null,
  \* @type: Bool;
  hit,
  \* @type: Bool;
  stay,
  \* @type: Str;
  result,
  \* @type: Int;
  stmt,
  \* @type: Bool;
  cancelled,
  \* @type: Bool;
  noabort,
  \* @type: Bool;
  kept

vars == <<pc, over, abort, mark, null, hit, stay, result, stmt, cancelled, noabort, kept>>
Threads == {"leader", "worker"}

Init ==
  /\ pc = [t \in Threads |-> "run"]
  /\ over = FALSE /\ abort = FALSE /\ mark = FALSE /\ null = FALSE /\ hit = FALSE /\ stay = FALSE
  /\ result = "none" /\ stmt = 1 /\ cancelled = FALSE /\ noabort = FALSE /\ kept = FALSE

\* The use of the whole server passes the limit; Stage 2 chooses this account.
Exceed == /\ ~over /\ over' = TRUE /\ UNCHANGED <<pc, abort, mark, null, hit, stay, result, stmt, cancelled, noabort, kept>>
Stage2 == /\ over /\ ~abort /\ result = "none" /\ abort' = TRUE
          /\ UNCHANGED <<pc, over, mark, null, hit, stay, result, stmt, cancelled, noabort, kept>>
\* Another session gives memory back; the next scan takes the abort back.
Recover == /\ over /\ over' = FALSE /\ UNCHANGED <<pc, abort, mark, null, hit, stay, result, stmt, cancelled, noabort, kept>>
Cancel == /\ ~over /\ abort /\ abort' = FALSE /\ cancelled' = (cancelled \/ hit)
          /\ mark' = IF Mutant = "cancel_clears" THEN FALSE ELSE mark
          /\ UNCHANGED <<pc, over, null, hit, stay, result, stmt, noabort, kept>>

\* rtmem_must_refuse: the abort is read, then the mark is set, then the block goes back and the caller gets NULL.
SeeAbort(t) == /\ pc[t] = "run" /\ abort /\ over /\ ~noabort /\ pc' = [pc EXCEPT ![t] = "refuse"]
               /\ UNCHANGED <<over, abort, mark, null, hit, stay, result, stmt, cancelled, noabort, kept>>
Mark(t) == /\ pc[t] = "refuse" /\ pc' = [pc EXCEPT ![t] = "refused"] /\ mark' = TRUE /\ hit' = TRUE
           /\ UNCHANGED <<over, abort, null, stay, result, stmt, cancelled, noabort, kept>>
GiveBack(t) == /\ pc[t] = "refused" /\ over' \in {over, FALSE}
               /\ \/ pc' = [pc EXCEPT ![t] = "run"] /\ null' = TRUE    \* the caller does not look at the failure
                  \/ pc' = [pc EXCEPT ![t] = "error"] /\ null' = null
               /\ UNCHANGED <<abort, mark, hit, stay, result, stmt, cancelled, noabort, kept>>
\* rtmem_heap_is_aborted_slow with is_told: the caller stops, or a caller above it drops the error.
Told(t) == /\ pc[t] = "run" /\ abort /\ over /\ ~noabort /\ hit' = TRUE
           /\ mark' = IF Mutant = "told_unmarked" THEN mark ELSE TRUE
           /\ \/ pc' = [pc EXCEPT ![t] = "run"] /\ null' = TRUE
              \/ pc' = [pc EXCEPT ![t] = "error"] /\ null' = null
           /\ UNCHANGED <<over, abort, stay, result, stmt, cancelled, noabort, kept>>

\* rtmem_heap_is_aborted_slow with is_told = FALSE (logtb_is_interrupted_tran () with clear = false, hjoin_ht0_build_stopped ()):
\* no mark stays. Each caller of it sets an error and stops; none goes on.
Seen(t) == /\ pc[t] = "run" /\ abort /\ over /\ ~noabort /\ hit' = TRUE
           /\ pc' = [pc EXCEPT ![t] = IF Mutant = "seen_goes_on" THEN "run" ELSE "error"]
           /\ UNCHANGED <<over, abort, mark, null, stay, result, stmt, cancelled, noabort, kept>>

WorkerEnds == /\ pc["worker"] \in {"run", "error"}
              /\ pc' = [pc EXCEPT !["worker"] = IF pc["worker"] = "run" THEN "done" ELSE "failed"]
              /\ UNCHANGED <<over, abort, mark, null, hit, stay, result, stmt, cancelled, noabort, kept>>

Joined == pc["worker"] \in {"done", "failed"}
\* rtmem_heap_set_no_abort, qexec_must_fail, log_sysop_commit: the increment.
SetNoAbort == /\ pc["leader"] = "run" /\ Joined /\ ~noabort /\ ~kept /\ pc' = [pc EXCEPT !["leader"] = "incr"]
              /\ noabort' = (Mutant # "incr_abortable")
              /\ UNCHANGED <<over, abort, mark, null, hit, stay, result, stmt, cancelled, kept>>
KeepIncr == /\ pc["leader"] = "incr"
            /\ IF (mark \/ pc["worker"] = "failed") /\ Mutant # "incr_unchecked"
               THEN pc' = [pc EXCEPT !["leader"] = "error"] /\ kept' = kept
               ELSE pc' = [pc EXCEPT !["leader"] = "run"] /\ kept' = TRUE
            /\ UNCHANGED <<over, abort, mark, null, hit, stay, result, stmt, cancelled, noabort>>
\* qexec_must_fail, before xtran_server_end_topop.
Check == /\ pc["leader"] = "run" /\ (Mutant = "check_before_join" \/ Joined)
         \* the error of a worker comes to the leader with the join, unless its caller dropped it (then the mark is there)
         /\ pc' = [pc EXCEPT !["leader"] = IF mark \/ pc["worker"] = "failed" THEN "error" ELSE "checked"]
         /\ stay' = IF Mutant = "stay_before_check" THEN TRUE ELSE stay
         /\ UNCHANGED <<over, abort, mark, null, hit, result, stmt, cancelled, noabort, kept>>
Keep == /\ pc["leader"] = "checked" /\ Joined      \* a worker that ended with an error has set the mark: IndInv
        /\ pc' = [pc EXCEPT !["leader"] = "end"] /\ stay' = TRUE /\ result' = "ok"
        /\ UNCHANGED <<over, abort, mark, null, hit, stmt, cancelled, noabort, kept>>
Fail == /\ pc["leader"] = "error" /\ Joined /\ result' = "error" /\ pc' = [pc EXCEPT !["leader"] = "end"]
        /\ UNCHANGED <<over, abort, mark, null, hit, stay, stmt, cancelled, noabort, kept>>

\* The account goes back to the thread and the next statement takes it.
NextStatement ==
  /\ pc["leader"] = "end" /\ stmt < MaxStmt /\ stmt' = stmt + 1
  /\ pc' = [t \in Threads |-> "run"] /\ abort' = FALSE /\ null' = FALSE /\ hit' = FALSE /\ stay' = FALSE
  /\ mark' = IF Mutant = "mark_kept" THEN mark ELSE FALSE
  /\ result' = "none" /\ cancelled' = FALSE /\ noabort' = FALSE /\ kept' = FALSE /\ UNCHANGED over

Next == \/ Exceed \/ Stage2 \/ Recover \/ Cancel \/ WorkerEnds \/ SetNoAbort \/ KeepIncr \/ Check \/ Keep \/ Fail \/ NextStatement
        \/ \E t \in Threads : SeeAbort(t) \/ Mark(t) \/ GiveBack(t) \/ Told(t) \/ Seen(t)
\* A statement has an end: it is not refused for ever, so what is possible again and again happens.
Fair == /\ SF_vars(Check) /\ WF_vars(Keep) /\ WF_vars(Fail) /\ SF_vars(WorkerEnds) /\ WF_vars(KeepIncr)
        /\ \A t \in Threads : WF_vars(Mark(t)) /\ WF_vars(GiveBack(t))
Spec == Init /\ [][Next]_vars /\ Fair

\* A statement that was refused memory or told to stop does not succeed.
R1_RefusedFails == result = "ok" => ~hit
\* No NULL that stands for a refused value is given to the client or stays in a table.
R2_NoWrongValue == (result = "ok" \/ (stay /\ result # "none")) => ~null
\* A statement that was not refused does not fail: the error does not reach the next statement.
R3_NoErrorWithoutCause == result = "error" => hit
\* An increment that is kept is one of a statement that succeeds.
R4_KeptSucceeds == kept => result # "error"
\* A marked statement ends.
L1_MarkedEnds == mark ~> (result # "none")

IndInv ==
  /\ pc \in [Threads -> {"run", "refuse", "refused", "error", "checked", "done", "failed", "end", "incr"}]
  /\ over \in BOOLEAN /\ abort \in BOOLEAN /\ mark \in BOOLEAN /\ null \in BOOLEAN /\ hit \in BOOLEAN /\ stay \in BOOLEAN
  /\ result \in {"none", "ok", "error"} /\ stmt \in 1..MaxStmt /\ cancelled \in BOOLEAN
  /\ pc["leader"] \notin {"done", "failed"} /\ pc["worker"] \notin {"checked", "end", "incr"}
  /\ noabort \in BOOLEAN /\ kept \in BOOLEAN
  /\ (noabort => Joined /\ pc["leader"] \in {"run", "incr", "error", "checked", "end"}) /\ (pc["leader"] = "incr" => noabort)
  /\ (kept => noabort /\ ~mark /\ pc["worker"] = "done" /\ pc["leader"] \in {"run", "checked", "end"})
  /\ (mark => hit) /\ (hit /\ ~mark => \E t \in Threads : pc[t] \in {"error", "failed"} \/ result = "error")
  /\ ((null \/ \E t \in Threads : pc[t] = "refused") => mark) /\ (null => hit) /\ (stay <=> result = "ok")
  /\ (pc["leader"] = "end") <=> (result # "none")
  /\ pc["leader"] \in {"checked", "end"} => Joined
  /\ pc["leader"] = "checked" => ~mark /\ pc["worker"] = "done"
  /\ (\E t \in Threads : pc[t] \in {"refused", "error", "failed"}) => hit
  /\ R1_RefusedFails /\ R2_NoWrongValue /\ R3_NoErrorWithoutCause /\ R4_KeptSucceeds

CInit == MaxStmt \in 1..5 /\ Mutant = "none"

W1_NoCancelledRefusalFails == ~(result = "error" /\ cancelled /\ null)
W2_NoSuccessAfterFailure == ~(stmt > 1 /\ result = "ok" /\ over)
W4_NoKeptUnderAbort == ~(kept /\ abort /\ over /\ result = "ok")
W3_NoWorkerRefused == ~(pc["worker"] = "done" /\ null /\ mark)
============================================================================
