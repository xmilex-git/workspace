---------------------------- MODULE ClassHierWalk ----------------------------
EXTENDS Integers, FiniteSets

CONSTANTS
  \* @type: Int;
  NC,
  \* @type: Int;
  NR,
  \* @type: Int;
  NK,
  \* @type: Int;
  NExec,
  \* @type: Bool;
  AllowIndex,
  \* @type: Str;
  Mutant

VARIABLES
  \* @type: Str;
  kind,
  \* @type: Int -> Bool;
  hasHeap,
  \* @type: Str;
  access,
  \* @type: Bool;
  hasMemo,
  \* @type: Bool;
  hasPartsFirst,
  \* @type: Int -> Int;
  outerKey,
  \* @type: Int -> (Int -> Bool);
  matchMat,
  \* @type: Int;
  firstSpec,
  \* @type: Int;
  currSpec,
  \* @type: Int -> Str;
  specStatus,
  \* @type: Int -> Bool;
  singleFetched,
  \* @type: Bool;
  spec1Latch,
  \* @type: Int -> Int;
  klRem,
  \* @type: Int -> Bool;
  covClosed,
  \* @type: Int -> Bool;
  btsStarted,
  \* @type: Bool;
  covAssertFail,
  \* @type: Bool;
  btsAssertFail,
  \* @type: Bool;
  dupEmit,
  \* @type: Set(Int);
  memoDom,
  \* @type: Int -> Set(Int);
  memoVal,
  \* @type: Bool;
  memoDropped,
  \* @type: Set({ e: Int, r: Int, c: Int });
  emitted,
  \* @type: Int -> Bool;
  classDone,
  \* @type: Set(Int);
  replayTodo,
  \* @type: Int;
  execNo,
  \* @type: Int;
  rowIdx,
  \* @type: Bool;
  reentry,
  \* @type: Str;
  phase

Classes == 1..NC
Rows == 1..NR
Keys == 1..NK
Execs == 1..NExec
Kinds == {"semi", "anti", "follow"}
Accesses == IF AllowIndex
            THEN {"heap", "index_kl", "index_cov", "index_bts"}
            ELSE {"heap"}
Statuses == {"UNSTARTED", "STARTED", "ENDED"}
Phases == {"open", "enter", "loop", "memo_replay", "row_done", "exec_done"}
EmitDom == [e: Execs, r: Rows, c: 0..NC]
EmptyClassSet == {c \in Classes : FALSE}
EmptyKeySet == {k \in Keys : FALSE}
EmptyMemo == [k \in Keys |-> EmptyClassSet]
EmptyEmitSet == {rec \in EmitDom : FALSE}

ConfigVars == <<kind, hasHeap, access, hasMemo, hasPartsFirst, outerKey, matchMat, firstSpec>>

\* @type: (Int -> Bool) => Int;
FirstNonEmpty(hh) ==
  CHOOSE c \in Classes : hh[c] /\ \A j \in Classes : j < c => ~hh[j]

\* @type: (Int, Int -> Bool) => Int;
NextNonEmptyAfter(c, hh) ==
  IF Mutant = "no_empty_skip" THEN
    IF c < NC THEN c + 1 ELSE 0
  ELSE IF \E j \in Classes : j > c /\ hh[j] THEN
    CHOOSE j \in Classes : j > c /\ hh[j] /\ \A m \in Classes : (c < m /\ m < j) => ~hh[m]
  ELSE 0

\* @type: (Int) => Set(Int);
MatchedClasses(k) == {c \in Classes : hasHeap[c] /\ matchMat[c][k]}
\* @type: (Int) => Bool;
AnyMatched(k) == \E c \in Classes : hasHeap[c] /\ matchMat[c][k]

FixKL == Mutant \in {"none", "no_latch_clear", "memo_each_class", "no_null_reentry_guard",
                     "no_empty_skip", "no_cov_reset", "no_bts_reset"}
FixCov == Mutant \in {"none", "no_latch_clear", "memo_each_class", "no_null_reentry_guard",
                      "no_empty_skip", "no_kl_reset", "no_bts_reset"}
FixBts == Mutant \in {"none", "no_latch_clear", "memo_each_class", "no_null_reentry_guard",
                      "no_empty_skip", "no_kl_reset", "no_cov_reset"}

\* @type: (Int, Int, Int) => { e: Int, r: Int, c: Int };
EmitRec(e, r, c) == [e |-> e, r |-> r, c |-> c]

\* @type: (Int, Int, Int) => Bool;
Emit(e, r, c) ==
  LET rec == EmitRec(e, r, c) IN
  /\ dupEmit' = (dupEmit \/ (rec \in emitted))
  /\ emitted' = emitted \cup {rec}

\* @type: (Int) => Bool;
CleanIdxFor(c) ==
  /\ klRem[c] = 1
  /\ ~covClosed[c]
  /\ ~btsStarted[c]

TypeOK ==
  /\ kind \in Kinds
  /\ hasHeap \in [Classes -> BOOLEAN]
  /\ \E c \in Classes : hasHeap[c]
  /\ firstSpec \in Classes
  /\ (Mutant = "no_empty_skip" => firstSpec = 1)
  /\ (Mutant # "no_empty_skip" => firstSpec = FirstNonEmpty(hasHeap))
  /\ access \in Accesses
  /\ hasMemo \in BOOLEAN
  /\ hasPartsFirst \in BOOLEAN
  /\ outerKey \in [Rows -> Keys]
  /\ matchMat \in [Classes -> [Keys -> BOOLEAN]]
  /\ currSpec \in 0..NC
  /\ specStatus \in [Classes -> Statuses]
  /\ singleFetched \in [Classes -> BOOLEAN]
  /\ spec1Latch \in BOOLEAN
  /\ klRem \in [Classes -> 0..1]
  /\ covClosed \in [Classes -> BOOLEAN]
  /\ btsStarted \in [Classes -> BOOLEAN]
  /\ covAssertFail \in BOOLEAN
  /\ btsAssertFail \in BOOLEAN
  /\ dupEmit \in BOOLEAN
  /\ memoDom \in SUBSET Keys
  /\ memoVal \in [Keys -> SUBSET Classes]
  /\ memoDropped \in BOOLEAN
  /\ emitted \in SUBSET EmitDom
  /\ classDone \in [Classes -> BOOLEAN]
  /\ replayTodo \in SUBSET Classes
  /\ execNo \in Execs
  /\ rowIdx \in Rows
  /\ reentry \in BOOLEAN
  /\ phase \in Phases

Init ==
  \E knd \in Kinds,
     hh \in {f \in [Classes -> BOOLEAN] : \E c \in Classes : f[c]},
     acc \in Accesses,
     hm \in BOOLEAN,
     hpf \in BOOLEAN,
     ok \in [Rows -> Keys],
     mm \in [Classes -> [Keys -> BOOLEAN]] :
    /\ kind = knd
    /\ hasHeap = hh
    /\ access = acc
    /\ hasMemo = hm
    /\ hasPartsFirst = hpf
    /\ outerKey = ok
    /\ matchMat = mm
    /\ firstSpec = IF Mutant = "no_empty_skip" THEN 1 ELSE FirstNonEmpty(hh)
    /\ currSpec = 0
    /\ specStatus = [c \in Classes |-> "UNSTARTED"]
    /\ singleFetched = [c \in Classes |-> FALSE]
    /\ spec1Latch = FALSE
    /\ klRem = [c \in Classes |-> 1]
    /\ covClosed = [c \in Classes |-> FALSE]
    /\ btsStarted = [c \in Classes |-> FALSE]
    /\ covAssertFail = FALSE
    /\ btsAssertFail = FALSE
    /\ dupEmit = FALSE
    /\ memoDom = EmptyKeySet
    /\ memoVal = EmptyMemo
    /\ memoDropped = FALSE
    /\ emitted = EmptyEmitSet
    /\ classDone = [c \in Classes |-> FALSE]
    /\ replayTodo = EmptyClassSet
    /\ execNo = 1
    /\ rowIdx = 1
    /\ reentry = FALSE
    /\ phase = "open"

OpenScan ==
  /\ phase = "open"
  /\ currSpec' = firstSpec
  /\ specStatus' = [c \in Classes |-> IF c = firstSpec THEN "STARTED" ELSE "UNSTARTED"]
  /\ singleFetched' = [c \in Classes |-> FALSE]
  /\ spec1Latch' = FALSE
  /\ klRem' = [c \in Classes |-> 1]
  /\ covClosed' = [c \in Classes |-> FALSE]
  /\ btsStarted' = [c \in Classes |-> FALSE]
  /\ classDone' = [c \in Classes |-> FALSE]
  /\ replayTodo' = EmptyClassSet
  /\ phase' = "enter"
  /\ UNCHANGED <<ConfigVars, covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped,
                 emitted, execNo, rowIdx, reentry>>

ReentryGuardOrAdvance ==
  LET k == outerKey[rowIdx] IN
  /\ phase = "enter"
  /\ IF reentry THEN
       IF kind \in {"semi", "anti"} THEN
         IF Mutant = "no_null_reentry_guard" /\ currSpec = 0 THEN
           /\ currSpec' = firstSpec
           /\ specStatus' = [specStatus EXCEPT ![firstSpec] = "STARTED"]
           /\ singleFetched' = [singleFetched EXCEPT ![firstSpec] = FALSE]
           /\ klRem' = [klRem EXCEPT ![firstSpec] = IF FixKL THEN 1 ELSE @]
           /\ covClosed' = [covClosed EXCEPT ![firstSpec] = IF FixCov THEN FALSE ELSE @]
           /\ btsStarted' = [btsStarted EXCEPT ![firstSpec] = IF FixBts THEN FALSE ELSE @]
           /\ phase' = "loop"
           /\ UNCHANGED <<spec1Latch, covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped,
                          emitted, classDone, replayTodo, reentry>>
         ELSE
           /\ phase' = "row_done"
           /\ UNCHANGED <<currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                        covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                        classDone, replayTodo, reentry>>
       ELSE
         /\ phase' = IF currSpec = 0 THEN "row_done" ELSE "loop"
         /\ UNCHANGED <<currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                      covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                      classDone, replayTodo, reentry>>
     ELSE
       IF hasMemo /\ ~memoDropped /\ k \in memoDom THEN
         LET hits == memoVal[k] IN
         IF kind = "semi" THEN
           IF hits # EmptyClassSet THEN
             /\ Emit(execNo, rowIdx, 0)
             /\ spec1Latch' = TRUE
             /\ singleFetched' = IF currSpec # 0 THEN [singleFetched EXCEPT ![currSpec] = TRUE] ELSE singleFetched
             /\ reentry' = TRUE
             /\ phase' = "enter"
             /\ UNCHANGED <<currSpec, specStatus, klRem, covClosed, btsStarted,
                          covAssertFail, btsAssertFail, memoDom, memoVal, memoDropped, classDone, replayTodo>>
           ELSE
             /\ spec1Latch' = TRUE
             /\ singleFetched' = IF currSpec # 0 THEN [singleFetched EXCEPT ![currSpec] = TRUE] ELSE singleFetched
             /\ phase' = "row_done"
             /\ UNCHANGED <<currSpec, specStatus, klRem, covClosed, btsStarted,
                          covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                          classDone, replayTodo, reentry>>
         ELSE IF kind = "anti" THEN
           IF hits = EmptyClassSet THEN
             /\ Emit(execNo, rowIdx, 0)
             /\ spec1Latch' = TRUE
             /\ singleFetched' = IF currSpec # 0 THEN [singleFetched EXCEPT ![currSpec] = TRUE] ELSE singleFetched
             /\ reentry' = TRUE
             /\ phase' = "enter"
             /\ UNCHANGED <<currSpec, specStatus, klRem, covClosed, btsStarted,
                          covAssertFail, btsAssertFail, memoDom, memoVal, memoDropped, classDone, replayTodo>>
           ELSE
             /\ spec1Latch' = TRUE
             /\ singleFetched' = IF currSpec # 0 THEN [singleFetched EXCEPT ![currSpec] = TRUE] ELSE singleFetched
             /\ phase' = "row_done"
             /\ UNCHANGED <<currSpec, specStatus, klRem, covClosed, btsStarted,
                          covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                          classDone, replayTodo, reentry>>
         ELSE
           IF hits = EmptyClassSet THEN
             /\ phase' = "row_done"
             /\ UNCHANGED <<currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                          covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                          classDone, replayTodo, reentry>>
           ELSE
             /\ replayTodo' = hits
             /\ phase' = "memo_replay"
             /\ UNCHANGED <<currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                          covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                          classDone, reentry>>
       ELSE
         /\ IF Mutant = "no_latch_clear" /\ currSpec # 0 /\ singleFetched[currSpec] /\ kind \in {"semi", "anti"} THEN
              /\ phase' = "row_done"
            ELSE
              /\ phase' = "loop"
         /\ UNCHANGED <<currSpec, specStatus, klRem, covClosed, btsStarted, singleFetched,
                        spec1Latch, covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped,
                        emitted, classDone, replayTodo, reentry>>
  /\ UNCHANGED <<ConfigVars, execNo, rowIdx>>

MemoReplayStep ==
  /\ phase = "memo_replay"
  /\ \E c \in replayTodo :
       /\ Emit(execNo, rowIdx, c)
       /\ replayTodo' = replayTodo \ {c}
       /\ classDone' = [classDone EXCEPT ![c] = TRUE]
       /\ phase' = IF replayTodo \ {c} = EmptyClassSet THEN "row_done" ELSE "memo_replay"
  /\ UNCHANGED <<ConfigVars, currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                 covAssertFail, btsAssertFail, memoDom, memoVal, memoDropped, execNo, rowIdx, reentry>>

LoopStep ==
  LET k == outerKey[rowIdx]
      c == currSpec IN
  /\ phase = "loop"
  /\ c # 0
  /\ LET rawMatch == hasHeap[c] /\ matchMat[c][k] /\ ~classDone[c]
         hitCovBug == (access = "index_cov" /\ covClosed[c] /\ rawMatch)
         hitBtsBug == (access = "index_bts" /\ btsStarted[c])
         hitKlBug  == (access = "index_kl" /\ klRem[c] = 0)
         effMatch  == rawMatch /\ ~hitKlBug /\ ~hitBtsBug /\ ~hitCovBug IN
     IF hitCovBug THEN
       /\ covAssertFail' = TRUE
       /\ phase' = "row_done"
       /\ UNCHANGED <<ConfigVars, currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                      btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted, classDone, replayTodo,
                      execNo, rowIdx, reentry>>
     ELSE IF hitBtsBug THEN
       /\ btsAssertFail' = TRUE
       /\ phase' = "row_done"
       /\ UNCHANGED <<ConfigVars, currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                      covAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted, classDone, replayTodo,
                      execNo, rowIdx, reentry>>
     ELSE IF effMatch THEN
       /\ IF kind = "semi" THEN
            /\ Emit(execNo, rowIdx, 0)
            /\ singleFetched' = [singleFetched EXCEPT ![c] = TRUE]
            /\ klRem' = IF access = "index_kl" THEN [klRem EXCEPT ![c] = 0] ELSE klRem
            /\ covClosed' = IF access = "index_cov" THEN [covClosed EXCEPT ![c] = TRUE] ELSE covClosed
            /\ btsStarted' = IF access = "index_bts" THEN [btsStarted EXCEPT ![c] = TRUE] ELSE btsStarted
            /\ IF hasMemo /\ ~memoDropped THEN
                 /\ memoDom' = memoDom \cup {k}
                 /\ memoVal' = [memoVal EXCEPT ![k] = {c}]
               ELSE
                 UNCHANGED <<memoDom, memoVal>>
            /\ reentry' = TRUE
            /\ phase' = "enter"
            /\ UNCHANGED <<spec1Latch, classDone>>
          ELSE IF kind = "anti" THEN
            /\ singleFetched' = [singleFetched EXCEPT ![c] = TRUE]
            /\ klRem' = IF access = "index_kl" THEN [klRem EXCEPT ![c] = 0] ELSE klRem
            /\ covClosed' = IF access = "index_cov" THEN [covClosed EXCEPT ![c] = TRUE] ELSE covClosed
            /\ btsStarted' = IF access = "index_bts" THEN [btsStarted EXCEPT ![c] = TRUE] ELSE btsStarted
            /\ IF hasMemo /\ ~memoDropped THEN
                 /\ memoDom' = memoDom \cup {k}
                 /\ memoVal' = [memoVal EXCEPT ![k] = {c}]
               ELSE
                 UNCHANGED <<memoDom, memoVal>>
            /\ phase' = "row_done"
            /\ UNCHANGED <<dupEmit, emitted, spec1Latch, classDone, reentry>>
          ELSE
            /\ Emit(execNo, rowIdx, c)
            /\ classDone' = [classDone EXCEPT ![c] = TRUE]
            /\ klRem' = IF access = "index_kl" THEN [klRem EXCEPT ![c] = 0] ELSE klRem
            /\ covClosed' = IF access = "index_cov" THEN [covClosed EXCEPT ![c] = TRUE] ELSE covClosed
            /\ reentry' = TRUE
            /\ phase' = "enter"
            /\ UNCHANGED <<singleFetched, spec1Latch, btsStarted, memoDom, memoVal>>
       /\ UNCHANGED <<ConfigVars, currSpec, specStatus, covAssertFail, btsAssertFail, memoDropped, replayTodo,
                      execNo, rowIdx>>
     ELSE
       IF Mutant = "base" THEN
         /\ IF kind = "anti" THEN
              /\ emitted' = emitted \cup {EmitRec(execNo, rowIdx, 0)}
              /\ dupEmit' = dupEmit
              /\ spec1Latch' = TRUE
              /\ singleFetched' = [singleFetched EXCEPT ![c] = TRUE]
              /\ reentry' = TRUE
              /\ phase' = "enter"
            ELSE
              /\ phase' = "row_done"
              /\ UNCHANGED <<dupEmit, emitted, spec1Latch, singleFetched, reentry>>
         /\ UNCHANGED <<ConfigVars, currSpec, specStatus, klRem, covClosed, btsStarted,
                        covAssertFail, btsAssertFail, memoDom, memoVal, memoDropped, classDone, replayTodo,
                        execNo, rowIdx>>
       ELSE
         LET nextC == NextNonEmptyAfter(c, hasHeap)
             closedStatus == [specStatus EXCEPT ![c] = "ENDED"]
             endedKl  == IF FixKL  THEN [klRem EXCEPT ![c] = 1] ELSE klRem
             endedCov == IF FixCov THEN [covClosed EXCEPT ![c] = FALSE] ELSE covClosed
             endedBts == IF FixBts THEN [btsStarted EXCEPT ![c] = FALSE] ELSE btsStarted IN
         IF nextC # 0 THEN
           /\ IF Mutant = "memo_each_class" /\ hasMemo /\ ~memoDropped THEN
                /\ memoDom' = memoDom \cup {k}
                /\ memoVal' = [memoVal EXCEPT ![k] = EmptyClassSet]
              ELSE
                UNCHANGED <<memoDom, memoVal>>
           /\ specStatus' = [closedStatus EXCEPT ![nextC] = "STARTED"]
           /\ currSpec' = nextC
           /\ singleFetched' = [singleFetched EXCEPT ![nextC] = FALSE]
           /\ klRem' = [endedKl EXCEPT ![nextC] = IF FixKL THEN 1 ELSE @]
           /\ covClosed' = [endedCov EXCEPT ![nextC] = IF FixCov THEN FALSE ELSE @]
           /\ btsStarted' = [endedBts EXCEPT ![nextC] = IF FixBts THEN FALSE ELSE @]
           /\ phase' = "loop"
           /\ UNCHANGED <<ConfigVars, spec1Latch, covAssertFail, btsAssertFail, dupEmit, memoDropped,
                          emitted, classDone, replayTodo, execNo, rowIdx, reentry>>
         ELSE
           /\ currSpec' = 0
           /\ specStatus' = closedStatus
           /\ klRem' = endedKl
           /\ covClosed' = endedCov
           /\ btsStarted' = endedBts
           /\ IF hasMemo /\ ~memoDropped THEN
                /\ memoDom' = memoDom \cup {k}
                /\ memoVal' = [memoVal EXCEPT ![k] = MatchedClasses(k)]
              ELSE
                UNCHANGED <<memoDom, memoVal>>
           /\ IF kind = "anti" THEN
                /\ Emit(execNo, rowIdx, 0)
                /\ spec1Latch' = TRUE
                /\ singleFetched' = [singleFetched EXCEPT ![c] = TRUE]
                /\ reentry' = TRUE
                /\ phase' = "enter"
              ELSE
                /\ phase' = "row_done"
                /\ UNCHANGED <<dupEmit, emitted, spec1Latch, singleFetched, reentry>>
           /\ UNCHANGED <<ConfigVars, covAssertFail, btsAssertFail, memoDropped, classDone, replayTodo, execNo, rowIdx>>

ResetRow ==
  /\ phase = "row_done"
  /\ rowIdx < NR
  /\ rowIdx' = rowIdx + 1
  /\ reentry' = FALSE
  /\ classDone' = [c \in Classes |-> FALSE]
  /\ replayTodo' = EmptyClassSet
  /\ spec1Latch' = IF Mutant = "no_latch_clear" THEN spec1Latch ELSE FALSE
  /\ IF Mutant = "base" THEN
       /\ IF currSpec # 0 THEN
            /\ singleFetched' = [singleFetched EXCEPT ![currSpec] = FALSE]
            /\ klRem' = [klRem EXCEPT ![currSpec] = 1]
            /\ covClosed' = [covClosed EXCEPT ![currSpec] = FALSE]
            /\ btsStarted' = [btsStarted EXCEPT ![currSpec] = FALSE]
          ELSE
            UNCHANGED <<singleFetched, klRem, covClosed, btsStarted>>
       /\ UNCHANGED <<currSpec, specStatus>>
     ELSE IF currSpec = firstSpec /\ ~hasPartsFirst /\ specStatus[firstSpec] = "STARTED" THEN
       /\ singleFetched' = IF Mutant = "no_latch_clear"
                           THEN singleFetched
                           ELSE [singleFetched EXCEPT ![firstSpec] = FALSE]
       /\ klRem' = [klRem EXCEPT ![firstSpec] = 1]
       /\ covClosed' = [covClosed EXCEPT ![firstSpec] = FALSE]
       /\ btsStarted' = [btsStarted EXCEPT ![firstSpec] = FALSE]
       /\ UNCHANGED <<currSpec, specStatus>>
     ELSE
       LET stAfterEnd == IF currSpec # 0 THEN [specStatus EXCEPT ![currSpec] = "ENDED"] ELSE specStatus
           klAfterEnd == IF currSpec # 0 /\ FixKL THEN [klRem EXCEPT ![currSpec] = 1] ELSE klRem
           covAfterEnd == IF currSpec # 0 /\ FixCov THEN [covClosed EXCEPT ![currSpec] = FALSE] ELSE covClosed
           btsAfterEnd == IF currSpec # 0 /\ FixBts THEN [btsStarted EXCEPT ![currSpec] = FALSE] ELSE btsStarted IN
       /\ currSpec' = firstSpec
       /\ specStatus' = [stAfterEnd EXCEPT ![firstSpec] = "STARTED"]
       /\ singleFetched' = IF Mutant = "no_latch_clear"
                           THEN singleFetched
                           ELSE [singleFetched EXCEPT ![firstSpec] = FALSE]
       /\ klRem' = [klAfterEnd EXCEPT ![firstSpec] = IF FixKL THEN 1 ELSE @]
       /\ covClosed' = [covAfterEnd EXCEPT ![firstSpec] = IF FixCov THEN FALSE ELSE @]
       /\ btsStarted' = [btsAfterEnd EXCEPT ![firstSpec] = IF FixBts THEN FALSE ELSE @]
  /\ phase' = "enter"
  /\ UNCHANGED <<ConfigVars, covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped,
                 emitted, execNo>>

FinishExec ==
  /\ phase = "row_done"
  /\ rowIdx = NR
  /\ phase' = "exec_done"
  /\ UNCHANGED <<ConfigVars, currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                 covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                 classDone, replayTodo, execNo, rowIdx, reentry>>

ReopenExec ==
  /\ phase = "exec_done"
  /\ execNo < NExec
  /\ execNo' = execNo + 1
  /\ rowIdx' = 1
  /\ reentry' = FALSE
  /\ classDone' = [c \in Classes |-> FALSE]
  /\ replayTodo' = EmptyClassSet
  /\ currSpec' = firstSpec
  /\ specStatus' = [c \in Classes |-> IF c = firstSpec THEN "STARTED" ELSE "UNSTARTED"]
  /\ singleFetched' = [c \in Classes |-> FALSE]
  /\ spec1Latch' = FALSE
  /\ klRem' = [c \in Classes |-> 1]
  /\ covClosed' = [c \in Classes |-> FALSE]
  /\ btsStarted' = [c \in Classes |-> FALSE]
  /\ phase' = "enter"
  /\ UNCHANGED <<ConfigVars, covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted>>

MemoDrop ==
  /\ hasMemo
  /\ ~memoDropped
  /\ phase \in {"enter", "row_done"}
  /\ ~reentry
  /\ memoDropped' = TRUE
  /\ memoDom' = EmptyKeySet
  /\ memoVal' = EmptyMemo
  /\ UNCHANGED <<ConfigVars, currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                 covAssertFail, btsAssertFail, dupEmit, emitted, classDone, replayTodo,
                 execNo, rowIdx, reentry, phase>>

DoneStutter ==
  /\ (phase = "exec_done" /\ execNo = NExec)
  /\ UNCHANGED <<ConfigVars, currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                 covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                 classDone, replayTodo, execNo, rowIdx, reentry, phase>>

Next ==
  \/ OpenScan
  \/ ReentryGuardOrAdvance
  \/ MemoReplayStep
  \/ LoopStep
  \/ ResetRow
  \/ FinishExec
  \/ ReopenExec
  \/ MemoDrop
  \/ DoneStutter

Spec == Init /\ [][Next]_<<ConfigVars, currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
                            covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted,
                            classDone, replayTodo, execNo, rowIdx, reentry, phase>>

(* ---- Safety Claims ---- *)

InvNoIndexAssert == ~covAssertFail /\ ~btsAssertFail

\* @type: (Int, Int) => Bool;
RowCompleted(e, r) ==
  \/ e < execNo
  \/ (e = execNo /\ r < rowIdx)
  \/ (e = execNo /\ r = rowIdx /\ phase \in {"row_done", "exec_done"})

InvOutputExact ==
  \A e \in Execs : e <= execNo =>
    \A r \in Rows :
      LET k == outerKey[r] IN
      RowCompleted(e, r) =>
        IF kind = "semi" THEN (EmitRec(e, r, 0) \in emitted <=> AnyMatched(k))
        ELSE IF kind = "anti" THEN (EmitRec(e, r, 0) \in emitted <=> ~AnyMatched(k))
        ELSE \A c \in Classes : (EmitRec(e, r, c) \in emitted <=> (hasHeap[c] /\ matchMat[c][k]))

InvNoDupEmit == ~dupEmit

InvMemoSound ==
  \A k \in memoDom :
    IF kind \in {"semi", "anti"}
    THEN (memoVal[k] # EmptyClassSet) <=> AnyMatched(k)
    ELSE memoVal[k] = MatchedClasses(k)

InvReentryIdempotent ==
  (~covAssertFail /\ ~btsAssertFail) =>
    \A e \in Execs : \A r \in Rows : \A c \in 0..NC :
      (EmitRec(e, r, c) \in emitted) =>
        /\ (e < execNo \/ (e = execNo /\ r <= rowIdx))
        /\ IF kind = "semi" THEN (c = 0 /\ AnyMatched(outerKey[r]))
           ELSE IF kind = "anti" THEN (c = 0 /\ ~AnyMatched(outerKey[r]))
           ELSE (c \in Classes /\ hasHeap[c] /\ matchMat[c][outerKey[r]])

InvClassOrderAndEmptySkip ==
  /\ currSpec = 0 \/ (currSpec >= firstSpec /\ currSpec <= NC /\ hasHeap[currSpec])
  /\ \A c \in Classes : (specStatus[c] = "STARTED") <=> (currSpec # 0 /\ c = currSpec)
  /\ \A c \in Classes : ~hasHeap[c] => specStatus[c] = "UNSTARTED"

IndInv ==
  /\ TypeOK
  /\ InvNoIndexAssert
  /\ InvOutputExact
  /\ InvNoDupEmit
  /\ InvMemoSound
  /\ InvReentryIdempotent
  /\ InvClassOrderAndEmptySkip
  /\ \A k \in Keys : k \notin memoDom => memoVal[k] = EmptyClassSet
  /\ (~hasMemo) => (memoDom = EmptyKeySet /\ ~memoDropped)
  /\ (phase # "memo_replay") => (replayTodo = EmptyClassSet)
  /\ (kind \in {"semi", "anti"}) => (\A c \in Classes : ~classDone[c])
  /\ (kind = "follow") => (\A c \in Classes : ~btsStarted[c] /\ ~singleFetched[c])
  /\ (access = "heap") => (\A c \in Classes : CleanIdxFor(c))
  /\ (access = "index_kl") => (\A c \in Classes : ~covClosed[c] /\ ~btsStarted[c])
  /\ (access = "index_cov") => (\A c \in Classes : klRem[c] = 1 /\ ~btsStarted[c])
  /\ (access = "index_bts") => (\A c \in Classes : klRem[c] = 1 /\ ~covClosed[c])
  /\ (phase = "open") =>
       /\ currSpec = 0
       /\ \A c \in Classes : specStatus[c] = "UNSTARTED" /\ ~singleFetched[c] /\ CleanIdxFor(c) /\ ~classDone[c]
       /\ ~spec1Latch
       /\ memoDom = EmptyKeySet
       /\ ~memoDropped
       /\ emitted = EmptyEmitSet
       /\ replayTodo = EmptyClassSet
       /\ execNo = 1
       /\ rowIdx = 1
       /\ ~reentry
  /\ (phase # "open" /\ FixKL /\ FixCov /\ FixBts) =>
       /\ \A c \in Classes : (c # currSpec) => CleanIdxFor(c)
       /\ (currSpec # 0 /\ ~singleFetched[currSpec] /\ ~classDone[currSpec]) => CleanIdxFor(currSpec)
  /\ (phase = "enter" /\ ~reentry /\ Mutant \notin {"base", "no_latch_clear"}) =>
       /\ currSpec = firstSpec
       /\ ~spec1Latch
       /\ ~singleFetched[firstSpec]
       /\ replayTodo = EmptyClassSet
       /\ \A c \in Classes : ~classDone[c]
       /\ (FixKL /\ FixCov /\ FixBts) => \A c \in Classes : CleanIdxFor(c)
  /\ (phase = "memo_replay") =>
       /\ kind = "follow"
       /\ ~reentry
       /\ currSpec = firstSpec
       /\ \A c \in Classes : ~singleFetched[c]
       /\ replayTodo # EmptyClassSet
       /\ replayTodo \cup {c \in Classes : classDone[c]} = MatchedClasses(outerKey[rowIdx])
       /\ replayTodo \cap {c \in Classes : classDone[c]} = EmptyClassSet
       /\ \A c \in Classes : classDone[c] <=> (EmitRec(execNo, rowIdx, c) \in emitted)
       /\ (FixKL /\ FixCov /\ FixBts) => \A c \in Classes : CleanIdxFor(c)
  /\ (phase \in {"enter", "loop"} /\ reentry) =>
       /\ IF kind \in {"semi", "anti"} THEN
            /\ Mutant # "no_null_reentry_guard" => phase = "enter"
            /\ EmitRec(execNo, rowIdx, 0) \in emitted
            /\ IF kind = "semi" THEN currSpec # 0 /\ singleFetched[currSpec] /\ AnyMatched(outerKey[rowIdx])
               ELSE (currSpec = 0 \/ singleFetched[currSpec]) /\ spec1Latch /\ ~AnyMatched(outerKey[rowIdx])
          ELSE
            /\ replayTodo = EmptyClassSet
            /\ \E c \in Classes : classDone[c]
            /\ \A c \in Classes : classDone[c] <=> (EmitRec(execNo, rowIdx, c) \in emitted)
            /\ (phase = "enter") => (currSpec # 0 /\ classDone[currSpec])
            /\ IF currSpec = 0 THEN
                 \A j \in Classes : hasHeap[j] => ((EmitRec(execNo, rowIdx, j) \in emitted) <=> matchMat[j][outerKey[rowIdx]])
               ELSE
                 /\ \A j \in Classes : j < currSpec /\ hasHeap[j] =>
                      ((EmitRec(execNo, rowIdx, j) \in emitted) <=> matchMat[j][outerKey[rowIdx]])
                 /\ \A j \in Classes : j > currSpec => ~classDone[j]
                 /\ \A j \in Classes : j > currSpec => EmitRec(execNo, rowIdx, j) \notin emitted
  /\ (phase = "enter" /\ reentry /\ kind = "anti" /\ ~hasMemo) => (currSpec = 0)
  /\ (phase = "loop") =>
       /\ currSpec # 0
       /\ IF kind \in {"semi", "anti"} THEN
            /\ ~reentry
            /\ \A j \in Classes : (j < currSpec /\ hasHeap[j]) => ~matchMat[j][outerKey[rowIdx]]
            /\ ~singleFetched[currSpec]
          ELSE
            /\ ~singleFetched[currSpec]
            /\ (EmitRec(execNo, rowIdx, currSpec) \in emitted) <=> classDone[currSpec]
            /\ \A j \in Classes : (j < currSpec /\ hasHeap[j]) =>
                 ((EmitRec(execNo, rowIdx, j) \in emitted) <=> matchMat[j][outerKey[rowIdx]])
            /\ \A j \in Classes : j > currSpec => ~classDone[j]
            /\ \A j \in Classes : j > currSpec => EmitRec(execNo, rowIdx, j) \notin emitted
  /\ (phase = "row_done") => (replayTodo = EmptyClassSet)
  /\ (phase = "exec_done") => (rowIdx = NR /\ replayTodo = EmptyClassSet)
  /\ (phase \in {"enter", "loop"} /\ ~reentry) =>
       /\ \A c \in 0..NC : EmitRec(execNo, rowIdx, c) \notin emitted
       /\ \A c \in Classes : ~classDone[c]
       /\ replayTodo = EmptyClassSet

Fairness ==
  WF_<<ConfigVars, currSpec, specStatus, singleFetched, spec1Latch, klRem, covClosed, btsStarted,
       covAssertFail, btsAssertFail, dupEmit, memoDom, memoVal, memoDropped, emitted, classDone,
       replayTodo, execNo, rowIdx, reentry, phase>>(
    OpenScan \/ ReentryGuardOrAdvance \/ MemoReplayStep \/ LoopStep \/ ResetRow \/ FinishExec \/ ReopenExec
  )

FairSpec == Spec /\ Fairness
Terminates == <> (phase = "exec_done" /\ execNo = NExec)

CInit ==
  /\ NC = 2
  /\ NR = 2
  /\ NK = 2
  /\ NExec = 1
  /\ AllowIndex = TRUE
  /\ Mutant = "none"

NoWitAntiSurvive == ~(kind = "anti" /\ phase = "exec_done" /\ \E r \in Rows : EmitRec(execNo, r, 0) \in emitted)
NoWitSemiSecondClass == ~(kind = "semi" /\ firstSpec < NC /\ hasHeap[firstSpec] /\ hasHeap[NC] /\
                          phase = "enter" /\ reentry /\ currSpec = NC)
NoWitFollowMultiClass == ~(kind = "follow" /\ phase = "exec_done" /\
                           \E r \in Rows : \E c1, c2 \in Classes :
                             c1 < c2 /\ EmitRec(execNo, r, c1) \in emitted /\ EmitRec(execNo, r, c2) \in emitted)
NoWitEmptyFirstClass == ~(~hasHeap[1] /\ firstSpec > 1 /\ phase = "exec_done")
NoWitMemoHit == ~(hasMemo /\ ~memoDropped /\ phase = "enter" /\ ~reentry /\ outerKey[rowIdx] \in memoDom /\
                  rowIdx > 1)
NoWitMemoDropped == ~(memoDropped /\ phase = "exec_done")
NoWitFastPath == ~(Mutant = "none" /\ ~hasPartsFirst /\ currSpec = firstSpec /\ phase = "row_done" /\
                   rowIdx < NR /\ specStatus[firstSpec] = "STARTED")
NoWitReopen == ~(execNo = 2 /\ phase = "exec_done")

=============================================================================
