---------------------------- MODULE SubqueryDegree ----------------------------
(* CBRD-28201. The degree parallel_query::compute_parallel_degree () (px_parallel.cpp) returns for one
   parallel operation, and what qexec_execute_mainblock_internal () (query_executor.c) makes of the
   SUBQUERY degree for one statement execution: the parallel subquery executor with one reserved worker
   (trace "parallel workers: 2") or serial execution.
   A decision table: Init picks every input class, Decide computes the result once.
   Rule = "develop" is the code of develop fcf619e9b6: a subquery without a PARALLEL hint gets
   MIN (1, parallelism). Rule = "fix" returns 0 for it while parallelism < start_degree.
   Mutant re-enables one wrong variant of the fix (MAP.md "Mutants"). *)
EXTENDS Integers

CONSTANTS PMax, HMax, PagesMax, Cores, Thresholds, Rule, Mutant
\* apalache-type: PMax Int
\* apalache-type: HMax Int
\* apalache-type: PagesMax Int
\* apalache-type: Cores Set(Int)
\* apalache-type: Thresholds Set(Int)
\* apalache-type: Rule Str
\* apalache-type: Mutant Str

VARIABLES in, deg, execd, done
\* apalache-type: in {type: Str, pages: Int, hint: Int, par: Int, cores: Int, thr: Int, sub: Int, sysop: Bool, elig: Bool, resOk: Bool}
\* apalache-type: deg Int
\* apalache-type: execd Int
\* apalache-type: done Bool

vars == <<in, deg, execd, done>>

Types == {"SCAN", "HASH_JOIN", "MERGE_JOIN", "SORT", "SUBQUERY"}
StartDegree == 2

\* @typeAlias: input = {type: Str, pages: Int, hint: Int, par: Int, cores: Int, thr: Int, sub: Int, sysop: Bool, elig: Bool, resOk: Bool};
SubqueryDegree_typedefs == TRUE

Min(a, b) == IF a < b THEN a ELSE b

\* floor (log2 x) for 1 <= x < 2^31 (TLC integers are 32-bit); the code uses __builtin_clzll
FloorLog2(x) == IF x >= 1073741824 THEN 30 ELSE
                IF x >= 536870912 THEN 29 ELSE
                IF x >= 268435456 THEN 28 ELSE
                IF x >= 134217728 THEN 27 ELSE
                IF x >= 67108864 THEN 26 ELSE
                IF x >= 33554432 THEN 25 ELSE
                IF x >= 16777216 THEN 24 ELSE
                IF x >= 8388608 THEN 23 ELSE
                IF x >= 4194304 THEN 22 ELSE
                IF x >= 2097152 THEN 21 ELSE
                IF x >= 1048576 THEN 20 ELSE
                IF x >= 524288 THEN 19 ELSE
                IF x >= 262144 THEN 18 ELSE
                IF x >= 131072 THEN 17 ELSE
                IF x >= 65536 THEN 16 ELSE
                IF x >= 32768 THEN 15 ELSE
                IF x >= 16384 THEN 14 ELSE
                IF x >= 8192 THEN 13 ELSE
                IF x >= 4096 THEN 12 ELSE
                IF x >= 2048 THEN 11 ELSE
                IF x >= 1024 THEN 10 ELSE
                IF x >= 512 THEN 9 ELSE
                IF x >= 256 THEN 8 ELSE
                IF x >= 128 THEN 7 ELSE
                IF x >= 64 THEN 6 ELSE
                IF x >= 32 THEN 5 ELSE
                IF x >= 16 THEN 4 ELSE
                IF x >= 8 THEN 3 ELSE
                IF x >= 4 THEN 2 ELSE
                IF x >= 2 THEN 1 ELSE 0

(* One parallel operation's inputs.
   type   the parallel_type argument          pages  num_pages (0 for SUBQUERY: assert)
   hint   the PARALLEL hint degree, -1 = none (xasl->parallelism; 0 also for a MERGE query's SELECT)
   par    the parallelism parameter (<= cores: assert, and prm_tune_parameters caps it)
   cores  cubthread::system_core_count ()     sysop  is_under_system_operation ()
   thr    page_threshold = MAX (the type's page threshold parameter, start_degree); 2 for SUBQUERY (unused)
   sub    SUBQUERY only: the PARALLEL hint of a block under the top-most one (-1 = none); it sets the degree of
          that block's own scans and sorts, and the parallel subquery decision must not read it (C10)
   elig   SUBQUERY only: the top-most block, not NO_PARALLEL_SUBQUERY, and an aptr that is a job
   resOk  SUBQUERY only: try_reserve_workers and make_parallel_query_executor_recursively succeed *)
\* @type: ($input) => Bool;
InputOK(i) ==
  /\ i.type \in Types
  /\ 0 <= i.pages /\ i.pages <= PagesMax
  /\ -1 <= i.hint /\ i.hint <= HMax
  /\ 0 <= i.par /\ i.par <= PMax /\ i.par <= i.cores
  /\ i.cores \in Cores
  /\ i.thr \in Thresholds
  /\ -1 <= i.sub /\ i.sub <= HMax
  /\ (i.type = "SUBQUERY" => i.pages = 0 /\ i.thr = StartDegree)
  /\ (i.type # "SUBQUERY" => ~i.elig /\ ~i.resOk /\ i.sub = -1)

Inputs == {i \in [type: Types, pages: 0..PagesMax, hint: -1..HMax, par: 0..PMax, cores: Cores,
                  thr: Thresholds, sub: -1..HMax, sysop: BOOLEAN, elig: BOOLEAN, resOk: BOOLEAN] : InputOK(i)}

\* the degree of SCAN, HASH_JOIN, MERGE_JOIN and SORT (px_parallel.cpp:173-226), the same in both rules
\* @type: ($input, Int) => Int;
GenericDegree(i, floorDeg) ==
  IF i.pages < i.thr THEN 0
  ELSE IF i.hint >= StartDegree
       THEN LET h == Min(i.hint, i.cores) IN IF i.pages < h THEN i.pages ELSE h
  ELSE IF i.hint >= 0 THEN 0
  ELSE LET d == Min(FloorLog2(i.pages \div i.thr) + StartDegree, i.par)
       IN IF d < floorDeg THEN 0 ELSE d

\* develop fcf619e9b6, px_parallel.cpp:83-227
\* @type: ($input) => Int;
DevDegree(i) ==
  IF i.cores <= StartDegree THEN 0
  ELSE IF i.sysop THEN 0
  ELSE IF i.type = "SUBQUERY"
       THEN IF i.hint < 0 THEN Min(1, i.par)
            ELSE IF i.hint >= StartDegree THEN 1
            ELSE 0
  ELSE GenericDegree(i, StartDegree)

\* the fix: a subquery without a hint gets its one worker only from parallelism >= start_degree
\* @type: ($input) => Int;
SubqueryAuto(i) ==
  IF Mutant = "degree_from_param" THEN (IF i.par >= StartDegree THEN i.par - 1 ELSE 0)
  ELSE IF Mutant = "auto_off" THEN 0
  ELSE IF i.par >= StartDegree THEN 1 ELSE 0

\* @type: ($input) => Int;
FixDegree(i) ==
  IF Mutant = "early_return" /\ i.par < StartDegree THEN 0
  ELSE IF i.cores <= StartDegree /\ Mutant # "no_core_check" THEN 0
  ELSE IF i.sysop /\ Mutant # "no_sysop_check" THEN 0
  ELSE IF i.type = "SUBQUERY"
       THEN IF i.hint < 0 THEN SubqueryAuto(i)
            ELSE IF i.hint >= StartDegree THEN 1
            ELSE IF Mutant = "hint_low_on" THEN SubqueryAuto(i)
            ELSE 0
  ELSE GenericDegree(i, IF Mutant = "generic_degree_one" THEN 1 ELSE StartDegree)

\* sub_hint_decides: a hint written inside a subquery block overrides the main query's for the decision
\* @type: ($input) => $input;
DecisionInput(i) == IF Mutant = "sub_hint_decides" /\ i.type = "SUBQUERY" /\ i.sub >= 0
                    THEN [i EXCEPT !.hint = i.sub] ELSE i

\* @type: ($input) => Int;
Degree(i) == LET j == DecisionInput(i) IN IF Rule = "develop" THEN DevDegree(j) ELSE FixDegree(j)

\* query_executor.c:26662-26700: the reservation and executed_parallelism (trace "parallel workers")
\* @type: ($input, Int) => Int;
Exec(i, d) ==
  IF i.type # "SUBQUERY" \/ ~i.elig THEN 0
  ELSE IF d > 0
       THEN IF i.resOk \/ Mutant = "reserve_fail_parallel" THEN d + 1 ELSE 0
  ELSE 0

Init ==
  /\ in \in Inputs
  /\ deg = 0
  /\ execd = 0
  /\ done = FALSE

Decide ==
  /\ ~done
  /\ LET d == Degree(in) IN
       /\ deg' = d
       /\ execd' = Exec(in, d)
  /\ done' = TRUE
  /\ UNCHANGED in

Finished == done /\ UNCHANGED vars

Next == Decide \/ Finished

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
\* Properties (MAP.md "Properties")

TypeOK ==
  /\ InputOK(in)
  /\ 0 <= deg /\ deg <= 64
  /\ 0 <= execd /\ execd <= 65
  /\ done \in BOOLEAN

\* C1: parallelism 0 or 1 and no PARALLEL hint: every operation runs single-threaded
SerialBelowStart == done /\ in.hint < 0 /\ in.par < StartDegree => deg = 0 /\ execd = 0

\* C2: a parallel subquery execution reserves exactly one worker (trace "parallel workers: 2")
OneSubqueryWorker == done /\ in.type = "SUBQUERY" => deg <= 1 /\ execd \in {0, 2}

\* C3: PARALLEL(n >= 2) on the main query turns parallel subquery execution on whatever parallelism is
HintTurnsOn ==
  done /\ in.type = "SUBQUERY" /\ in.hint >= StartDegree /\ in.cores > StartDegree /\ ~in.sysop
       /\ in.elig /\ in.resOk
  => execd = 2

\* C4: PARALLEL(0) and PARALLEL(1) turn every parallel operation off
HintLowOff == done /\ in.hint >= 0 /\ in.hint < StartDegree => deg = 0 /\ execd = 0

\* C5: two cores or fewer: off
FewCoresOff == done /\ in.cores <= StartDegree => deg = 0 /\ execd = 0

\* C6: inside a system operation: off
SysopOff == done /\ in.sysop => deg = 0 /\ execd = 0

\* C7: no worker reserved: the statement runs serially
ReserveFailSerial == done /\ in.type = "SUBQUERY" /\ ~in.resOk => execd = 0

\* C8: parallelism >= 2 and no hint: parallel subquery execution stays on
AutoOnFromStart ==
  done /\ in.type = "SUBQUERY" /\ in.hint < 0 /\ in.par >= StartDegree /\ in.cores > StartDegree
       /\ ~in.sysop /\ in.elig /\ in.resOk
  => execd = 2

\* C9: SCAN, HASH_JOIN, MERGE_JOIN and SORT get develop's degree for every input
OthersUnchanged == done /\ in.type # "SUBQUERY" => deg = DevDegree(in)

\* C10: a hint inside a subquery block does not change whether the statement's subqueries run in parallel
SubHintIgnored ==
  done /\ in.type = "SUBQUERY" =>
    LET j == [in EXCEPT !.sub = -1] IN
    LET d == Degree(j) IN
      deg = d /\ execd = Exec(j, d)

NotDoneOK == ~done => deg = 0 /\ execd = 0
DoneOK == done => deg = Degree(in) /\ execd = Exec(in, deg)

IndInv ==
  /\ TypeOK
  /\ NotDoneOK
  /\ DoneOK
  /\ SerialBelowStart
  /\ OneSubqueryWorker
  /\ HintTurnsOn
  /\ HintLowOff
  /\ FewCoresOff
  /\ SysopOff
  /\ ReserveFailSerial
  /\ AutoOnFromStart
  /\ OthersUnchanged
  /\ SubHintIgnored

-----------------------------------------------------------------------------
\* Witnesses: outcomes that must be reachable (each cfg expects its invariant violated)

NotAutoOn == ~(done /\ in.type = "SUBQUERY" /\ in.hint < 0 /\ execd = 2)
NotHintOnLowParam == ~(done /\ in.type = "SUBQUERY" /\ in.hint >= StartDegree /\ in.par < StartDegree /\ execd = 2)
NotReserveFail == ~(done /\ in.type = "SUBQUERY" /\ in.elig /\ deg = 1 /\ execd = 0)
NotScanParallel == ~(done /\ in.type = "SCAN" /\ in.hint < 0 /\ deg >= StartDegree)
=============================================================================
