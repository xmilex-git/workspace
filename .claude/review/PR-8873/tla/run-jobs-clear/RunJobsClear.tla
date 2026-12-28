---------------------------- MODULE RunJobsClear ----------------------------
(* CBRD-28503 / PR 8873: the root executor's step 6 of query_executor::run_jobs ()
   clears its transaction's interrupt flag after every job ended, while
   logtb_is_interrupted_tdes () answers TRUE past the query timeout whatever the
   flag and leaves continue_checking as it was.
   Mutant "base" is develop's loop
     while (continue_checking && is_interrupt) is_interrupt = logtb_is_interrupted_tran (clear = true);
   the head variant ("none") calls it once. *)
EXTENDS Integers, FiniteSets

CONSTANTS Me, Others, Jobs, Mutant, TimeoutPossible, KillPossible

\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: Me Str
\* apalache-type: Others Set(Str)
\* apalache-type: Jobs Set(Str)
\* apalache-type: Mutant Str
\* apalache-type: TimeoutPossible Bool
\* apalache-type: KillPossible Bool
\* apalache-type: flag Str -> Bool
\* apalache-type: num Int
\* apalache-type: timedOut Bool
\* apalache-type: mint Bool
\* apalache-type: jpc Str -> Str
\* apalache-type: lpc Str
\* apalache-type: cc Bool
\* apalache-type: isInt Bool
\* apalache-type: cleared Bool
\* apalache-type: killAfterClear Bool
\* apalache-type: lclears Int

VARIABLES flag, num, timedOut, mint, jpc, lpc, cc, isInt, cleared, killAfterClear, lclears

vars == <<flag, num, timedOut, mint, jpc, lpc, cc, isInt, cleared, killAfterClear, lclears>>

Trans == {Me} \cup Others
Raised == {t \in Trans : flag[t]}
Running == {j \in Jobs : jpc[j] # "end"}

Init ==
  /\ flag \in [Trans -> BOOLEAN]
  /\ flag[Me] = FALSE
  /\ num = Cardinality({t \in Trans : flag[t]})
  /\ timedOut = FALSE
  /\ mint = FALSE
  /\ jpc = [j \in Jobs |-> "run"]
  /\ lpc = IF Mutant = "early" THEN "early" ELSE "wait"
  /\ cc = TRUE
  /\ isInt = TRUE
  /\ cleared = FALSE
  /\ killAfterClear = FALSE
  /\ lclears = 0

(* One logtb_is_interrupted_tran (thread_p, true, &continue_checking, tran_index) of the
   leader on its own transaction: logtb_is_interrupted_tdes () clears a raised flag
   (num_interrupts--, continue_checking := num_interrupts > 0) and answers TRUE; on a clear
   flag it answers TRUE iff the query timeout passed and leaves continue_checking.
   Mutant "baddec" decrements num_interrupts on the timeout branch too. *)
LeaderCall ==
  IF flag[Me]
  THEN /\ flag' = [flag EXCEPT ![Me] = FALSE]
       /\ num' = num - 1
       /\ cc' = (num - 1 > 0)
       /\ isInt' = TRUE
       /\ lclears' = lclears + 1
  ELSE /\ isInt' = timedOut
       /\ num' = IF Mutant = "baddec" /\ timedOut THEN num - 1 ELSE num
       /\ UNCHANGED <<flag, cc, lclears>>

\* mutant "early": the clear runs before step 4's wait for the jobs
LEarly ==
  /\ lpc = "early"
  /\ LeaderCall
  /\ cleared' = TRUE
  /\ lpc' = "wait"
  /\ UNCHANGED <<timedOut, mint, jpc, killAfterClear>>

\* run_jobs () steps 4-5 end (running_jobs == 0) and step 6 reads m_interrupt
LWait ==
  /\ lpc = "wait"
  /\ Running = {}
  /\ lpc' = IF ~mint \/ Mutant = "early" THEN "done"
            ELSE IF Mutant = "base" THEN "loop"
            ELSE "clear"
  /\ UNCHANGED <<flag, num, timedOut, mint, jpc, cc, isInt, cleared, killAfterClear, lclears>>

\* head: one call
LClear ==
  /\ lpc = "clear"
  /\ IF Mutant = "noclear" THEN UNCHANGED <<flag, num, cc, isInt, lclears>> ELSE LeaderCall
  /\ cleared' = TRUE
  /\ lpc' = "done"
  /\ UNCHANGED <<timedOut, mint, jpc, killAfterClear>>

\* develop: while (continue_checking && is_interrupt) { is_interrupt = call; }
LLoop ==
  /\ lpc = "loop"
  /\ IF cc /\ isInt
     THEN /\ LeaderCall
          /\ cleared' = TRUE
          /\ lpc' = "loop"
     ELSE /\ lpc' = "done"
          /\ UNCHANGED <<flag, num, cc, isInt, cleared, lclears>>
  /\ UNCHANGED <<timedOut, mint, jpc, killAfterClear>>

LeaderStep == LEarly \/ LWait \/ LClear \/ LLoop

(* execute_job_internal (): a job ends normally, or fails (an execution error, the
   interrupt it saw, m_interrupt already set), then raises its transaction's interrupt
   (logtb_set_tran_index_interrupt, px_query_task.cpp) after setting m_interrupt, and
   only then calls sub_running_jobs (). *)
JDone(j) == /\ jpc[j] = "run" /\ jpc' = [jpc EXCEPT ![j] = "end"]
            /\ UNCHANGED <<flag, num, timedOut, mint, lpc, cc, isInt, cleared, killAfterClear, lclears>>
JFail(j) == /\ jpc[j] = "run" /\ jpc' = [jpc EXCEPT ![j] = "fail"]
            /\ UNCHANGED <<flag, num, timedOut, mint, lpc, cc, isInt, cleared, killAfterClear, lclears>>
JRaise(j) ==
  /\ jpc[j] = "fail"
  /\ mint' = TRUE
  /\ flag' = [flag EXCEPT ![Me] = TRUE]
  /\ num' = IF flag[Me] THEN num ELSE num + 1
  /\ jpc' = [jpc EXCEPT ![j] = "raised"]
  /\ UNCHANGED <<timedOut, lpc, cc, isInt, cleared, killAfterClear, lclears>>
JEnd(j) == /\ jpc[j] = "raised" /\ jpc' = [jpc EXCEPT ![j] = "end"]
           /\ UNCHANGED <<flag, num, timedOut, mint, lpc, cc, isInt, cleared, killAfterClear, lclears>>
JStep(j) == JDone(j) \/ JFail(j) \/ JRaise(j) \/ JEnd(j)

(* Environment, no fairness. *)
\* the query timeout passes (log_get_clock_msec () > tdes->query_timeout); it never un-passes
Tick == /\ TimeoutPossible /\ ~timedOut /\ lpc # "done" /\ timedOut' = TRUE
        /\ UNCHANGED <<flag, num, mint, jpc, lpc, cc, isInt, cleared, killAfterClear, lclears>>
\* another thread raises Me's flag: KILL QUERY, a CAS cancel, a px scan worker's handle_error ()
MeRaise ==
  /\ KillPossible
  /\ flag' = [flag EXCEPT ![Me] = TRUE]
  /\ num' = IF flag[Me] THEN num ELSE num + 1
  /\ killAfterClear' = (killAfterClear \/ cleared)
  /\ UNCHANGED <<timedOut, mint, jpc, lpc, cc, isInt, cleared, lclears>>
\* a job's own interrupt check (clear = true) or a later request of Me consumes Me's flag
MeClear ==
  /\ flag[Me]
  /\ (Running # {} \/ lpc = "done")
  /\ flag' = [flag EXCEPT ![Me] = FALSE]
  /\ num' = num - 1
  /\ UNCHANGED <<timedOut, mint, jpc, lpc, cc, isInt, cleared, killAfterClear, lclears>>
\* another transaction's interrupt is raised (KILL QUERY on it) or consumed by its owner
ORaise(o) == /\ ~flag[o] /\ flag' = [flag EXCEPT ![o] = TRUE] /\ num' = num + 1
             /\ UNCHANGED <<timedOut, mint, jpc, lpc, cc, isInt, cleared, killAfterClear, lclears>>
OClear(o) == /\ flag[o] /\ flag' = [flag EXCEPT ![o] = FALSE] /\ num' = num - 1
             /\ UNCHANGED <<timedOut, mint, jpc, lpc, cc, isInt, cleared, killAfterClear, lclears>>

Next ==
  \/ LeaderStep
  \/ \E j \in Jobs : JStep(j)
  \/ Tick \/ MeRaise \/ MeClear
  \/ \E o \in Others : ORaise(o) \/ OClear(o)

Spec == Init /\ [][Next]_vars /\ WF_vars(LeaderStep) /\ \A j \in Jobs : WF_vars(JStep(j))

-----------------------------------------------------------------------------
TypeOK ==
  /\ flag \in [Trans -> BOOLEAN]
  /\ num \in Int
  /\ timedOut \in BOOLEAN
  /\ mint \in BOOLEAN
  /\ jpc \in [Jobs -> {"run", "fail", "raised", "end"}]
  /\ lpc \in {"early", "wait", "clear", "loop", "done"}
  /\ cc \in BOOLEAN
  /\ isInt \in BOOLEAN
  /\ cleared \in BOOLEAN
  /\ killAfterClear \in BOOLEAN
  /\ lclears \in Int

\* C3: num_interrupts counts the raised flags (one decrement per cleared flag)
NumConsistent == num = Cardinality(Raised)

\* C2: a leader that ends step 6 after a failed job leaves its flag clear, unless a raise came after its clear
ClearedAtEnd == (lpc = "done" /\ mint) => (~flag[Me] \/ killAfterClear)

\* C4: without a query timeout develop's loop clears at most once, unless a raise came after its first call
BaseOneClear == lclears <= 1 \/ killAfterClear

\* C1
LeaderFinishes == <>(lpc = "done")

\* well-formedness and phase conjuncts of the head variant
RunningAfterWait == lpc \in {"clear", "loop", "done"} => Running = {}
RaisedHasMint == \A j \in Jobs : jpc[j] = "raised" => mint
NotClearedBefore == lpc \in {"wait", "clear"} => ~cleared
KillAfterClearNeedsClear == killAfterClear => cleared
DoneMintCleared == (lpc = "done" /\ mint) => cleared
LclearsRange == lclears >= 0 /\ lclears <= 1
NoEarlyLoop == lpc \notin {"early", "loop"}
NoClearsBeforeClear == ~cleared => lclears = 0

IndInv ==
  /\ TypeOK
  /\ NumConsistent
  /\ RunningAfterWait
  /\ RaisedHasMint
  /\ NotClearedBefore
  /\ KillAfterClearNeedsClear
  /\ DoneMintCleared
  /\ LclearsRange
  /\ NoEarlyLoop
  /\ NoClearsBeforeClear
  /\ ClearedAtEnd

\* witnesses (expected violated)
NotTimedOutDoneWithOthers == ~(lpc = "done" /\ timedOut /\ mint /\ \E o \in Others : flag[o])
NotBaseTwoClears == lclears < 2

CInit == /\ Me = "me" /\ Others = {"o1", "o2"} /\ Jobs = {"j1", "j2"}
         /\ Mutant = "none" /\ TimeoutPossible = TRUE /\ KillPossible = TRUE
=============================================================================
