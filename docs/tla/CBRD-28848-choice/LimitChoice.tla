---------------------------- MODULE LimitChoice ----------------------------
(* Which statements end near runtime_memory_limit (runtime_memory.c rtmem_periodic_check, rtmem_stage2_enforce,
   rtmem_check_growth, rtmem_must_refuse, rtmem_heap_is_aborted_slow, rtmem_recheck_cancel_aborts_if_below_limit; session.c
   session_kill_for_rtmem_limit).

   A session has an account of its own (idle: session variables) and one for its running statement (call). Bytes and marks
   of refusal change without a lock. The scan holds the lock of every bucket: it reads the total, then the accounts one
   after another, chooses, and writes its choice account by account. A statement ends through a check of its own: the total
   is read first, the bytes of its session after it. Bytes are units; one scan is one second. *)
EXTENDS Integers, FiniteSets, Sequences, TLC

CONSTANTS N, MaxSz, Min, Limits, MaxWork, MaxSet, Delay, Grace, Slots, Eighth, Inel, Env, Mutant
\* N sessions; a session of Min units or less is never chosen; Inel: sessions of utilities, never ended;
\* Eighth: 8 in the code, 2 in the model, whose sizes are small; Env: what else happens: "var" session variables, "leave" connections go and come, "incr" SELECT INCR (),
\* "torn" memory goes back while the scan is between the total and the accounts,
\* "slow" a look of two reads lasts longer than the second between two scans, "resum" a correction that is not in the code

VARIABLES
  limit, setleft, cancel,          \* the limit; how often it is still changed; a change to 0 has not yet taken the choices back
  idle, call, blk,                 \* bytes of the session, of its statement (with the block in hand), a block is in hand
  st,                              \* the statement: none, go, grown (block counted), kept (limit looked at), over (total was over), unask (it gave back), told, noab
  conn, gone,                      \* a connection holds the session; the session is destroyed
  sinceI, sinceC, kibI, kibC, req, \* abort_since_sec and the noted size of both accounts; abort_req of the statement
  killed, queue, kdet,             \* RTMEM_ACC_FLAG_KILLED, the queue of kills, whether it was chosen as disconnected
  work,                            \* changes of size left: a statement is finite
  sc, i, slim, stot, szI, szC, sS, sM, sT, sA, sD, dec,   \* the scan: phase, next account, what it read, its decision
  bad, big,                        \* ghosts: the first broken rule; a statement whose session held the limit or more alone
  picked, late                     \* ghosts: the running statement was chosen or asked, and this was not taken back; a look that a scan passed

sess == <<idle, call, blk, st, conn, gone, work, big>>
ghosts == <<picked, late>>
marks == <<sinceI, sinceC, kibI, kibC, req, killed, queue, kdet>>
scan == <<sc, i, slim, stot, szI, szC, sS, sM, sT, sA, sD, dec>>
vars == <<limit, setleft, cancel, sess, marks, scan, bad, ghosts>>

S == 1..N
Zero == [s \in S |-> 0]
No == [s \in S |-> FALSE]
RECURSIVE Sum(_, _)
Sum(f, T) == IF T = {} THEN 0 ELSE LET x == CHOOSE y \in T : TRUE IN f[x] + Sum(f, T \ {x})
Total == Sum(idle, S) + Sum(call, S)
Bytes(s) == idle[s] + call[s]
Max(a, b) == IF a > b THEN a ELSE b
Running(s) == st[s] # "none"
Ending(s) == st[s] = "told"
Asked(s) == Running(s) /\ st[s] \notin {"told", "noab"} /\ req[s] = "int"
Locked == sc # "idle"

Init ==
  /\ limit \in Limits \ {0} /\ setleft = MaxSet /\ cancel = FALSE
  /\ idle = Zero /\ call = Zero /\ blk = No /\ st = [s \in S |-> "none"] /\ conn = [s \in S |-> TRUE] /\ gone = No
  /\ work = [s \in S |-> MaxWork]
  /\ sinceI = Zero /\ sinceC = Zero /\ kibI = Zero /\ kibC = Zero /\ req = [s \in S |-> "none"]
  /\ killed = No /\ queue = {} /\ kdet = No
  /\ sc = "idle" /\ i = 1 /\ slim = 0 /\ stot = 0 /\ szI = Zero /\ szC = Zero /\ sS = Zero /\ sM = Zero /\ sT = No /\ sA = No
  /\ sD = No /\ dec = [s \in S |-> "no"] /\ bad = "none" /\ big = No /\ picked = No /\ late = No

------------------------------------------------------------------------------
\* The sessions

\* rtmem_account_alloc_and_init: a parked account is used again without a lock, with its marks cleared.
Begin(s) == /\ st[s] = "none" /\ conn[s] /\ ~gone[s] /\ work[s] > 0
            /\ st' = [st EXCEPT ![s] = "go"]
\* dead-ok: reached by mutant-marks-kept only
            /\ IF Mutant = "marks_kept" THEN UNCHANGED marks
               ELSE /\ sinceC' = [sinceC EXCEPT ![s] = 0] /\ kibC' = [kibC EXCEPT ![s] = 0] /\ req' = [req EXCEPT ![s] = "none"]
                    /\ UNCHANGED <<sinceI, kibI, killed, queue, kdet>>
            /\ big' = [big EXCEPT ![s] = limit # 0 /\ idle[s] >= limit]
            /\ UNCHANGED <<limit, setleft, cancel, idle, call, blk, conn, gone, work, scan, bad>>

\* rtmem_heap_alloc_slow: the block is counted first.
Grow(s) == /\ st[s] = "go" /\ work[s] > 0 /\ Bytes(s) < MaxSz
           /\ call' = [call EXCEPT ![s] = @ + 1] /\ blk' = [blk EXCEPT ![s] = TRUE] /\ st' = [st EXCEPT ![s] = "grown"]
           /\ work' = [work EXCEPT ![s] = @ - 1] /\ big' = [big EXCEPT ![s] = @ \/ Bytes(s) + 1 >= limit]
           /\ UNCHANGED <<limit, setleft, cancel, idle, conn, gone, marks, scan, bad>>

\* rtmem_check_growth, rtmem_account_request_end (under the lock of the bucket).
Alone(s) == Bytes(s) > limit /\ s \notin Inel
Look(s) == /\ st[s] = "grown"
           /\ IF limit # 0 /\ Total > limit /\ req[s] # "int"
                 /\ (Alone(s) \/ (sinceC[s] # 0 /\ Bytes(s) >= kibC[s]) \/ (Mutant = "allocator_chooses" /\ s \notin Inel))
              THEN /\ ~Locked
                   /\ sinceC' = [sinceC EXCEPT ![s] = Max(@, 1)] /\ kibC' = [kibC EXCEPT ![s] = Bytes(s)]
                   /\ req' = [req EXCEPT ![s] = "int"]
              ELSE UNCHANGED <<sinceC, kibC, req>>
           \* not asked to end: the block is kept at once
           /\ IF req'[s] = "int" THEN st' = [st EXCEPT ![s] = "kept"] /\ blk' = blk
              ELSE st' = [st EXCEPT ![s] = "go"] /\ blk' = [blk EXCEPT ![s] = FALSE]
           /\ UNCHANGED <<limit, setleft, cancel, idle, call, conn, gone, work, big, sinceI, kibI, killed, queue, kdet, scan, bad>>

\* rtmem_must_refuse for the block in hand, rtmem_heap_is_aborted_slow at an interrupt check: rtmem_account_must_end reads
\* the limit and the total, then the bytes of the session. The rules are judged at the first look: a choice that is taken
\* back between the two looks (the limit is turned off, memory comes back) comes too late for this statement.
SeeOver(s) == /\ st[s] \in {"kept", "go"} /\ req[s] = "int" /\ limit # 0 /\ Total > limit
              /\ st' = [st EXCEPT ![s] = "over"]
              /\ bad' = IF bad = "none" /\ ~picked[s] THEN "ended unchosen" ELSE bad
              /\ UNCHANGED <<limit, setleft, cancel, idle, call, blk, conn, gone, work, big, marks, scan>>
KeepBlock(s) == /\ st[s] = "kept" /\ ~(req[s] = "int" /\ limit # 0 /\ Total > limit)
                /\ st' = [st EXCEPT ![s] = "go"] /\ blk' = [blk EXCEPT ![s] = FALSE]
                /\ UNCHANGED <<limit, setleft, cancel, idle, call, conn, gone, work, big, marks, scan, bad>>
\* C4: only statements hold memory, every other session has one that knows that it ends, and this one is under the limit alone
LastOne(s) == /\ limit # 0 /\ setleft = MaxSet /\ (\A r \in S : idle[r] = 0 /\ ~big[r])
              /\ \A r \in S \ {s} : Ending(r)
Tell(s) == /\ st[s] = "over" /\ ~Locked      \* rtmem_account_session_bytes takes the locks
           /\ IF Bytes(s) >= kibC[s] \/ Mutant = "shrunk_ends"
              THEN /\ st' = [st EXCEPT ![s] = "told"]
                   /\ call' = [call EXCEPT ![s] = @ - (IF blk[s] THEN 1 ELSE 0)]
                   /\ bad' = IF bad # "none" THEN bad
                             ELSE IF s \in Inel THEN "ineligible ended"
                             ELSE IF Bytes(s) < kibC[s] THEN "ended after it gave back"
                             ELSE IF LastOne(s) THEN "the last one ended"
                             ELSE "none"
              ELSE /\ st' = [st EXCEPT ![s] = IF Mutant = "request_stays" THEN "go" ELSE "unask"] /\ UNCHANGED <<call, bad>>
           /\ blk' = [blk EXCEPT ![s] = FALSE]
           /\ UNCHANGED <<limit, setleft, cancel, idle, conn, gone, work, big, marks, scan>>
\* rtmem_account_must_end, its end: the session holds less, so the request is taken back, without a lock. A scan or a growth
\* can have asked anew since the look: that request is lost too, and the next scan asks again.
Unask(s) == /\ st[s] = "unask" /\ st' = [st EXCEPT ![s] = "go"] /\ req' = [req EXCEPT ![s] = "none"]
            /\ UNCHANGED <<limit, setleft, cancel, idle, call, blk, conn, gone, work, big, sinceI, sinceC, kibI, kibC, killed, queue,
                           kdet, scan, bad>>

Torn == sc \in {"idle", "choose", "apply"} \/ "torn" \in Env
Shrink(s) == /\ Torn /\ st[s] = "go" /\ call[s] > 0 /\ work[s] > 0
             /\ call' = [call EXCEPT ![s] = @ - 1] /\ work' = [work EXCEPT ![s] = @ - 1]
             /\ UNCHANGED <<limit, setleft, cancel, idle, blk, st, conn, gone, marks, scan, bad, big>>

\* rtmem_heap_set_no_abort: SELECT INCR () after its commit. It ends by itself.
\* dead-ok: reached with "incr" in Env: LimitChoice.utility
NoAbort(s) == /\ "incr" \in Env /\ st[s] = "go" /\ st' = [st EXCEPT ![s] = "noab"]
              /\ UNCHANGED <<limit, setleft, cancel, idle, call, blk, conn, gone, work, big, marks, scan, bad>>

\* The statement ends, by itself or because it was told; rtmem_account_destroy takes the lock while g_rtmem_pressure is set.
End(s) == /\ st[s] \in {"go", "told", "noab"} /\ (sc = "idle" \/ (sc = "total" /\ "torn" \in Env))
          /\ st' = [st EXCEPT ![s] = "none"] /\ call' = [call EXCEPT ![s] = 0]
\* dead-ok: reached by mutant-marks-kept only
          /\ IF Mutant = "marks_kept" THEN UNCHANGED <<sinceC, kibC, req>>      \* cleared here and at Begin
             ELSE sinceC' = [sinceC EXCEPT ![s] = 0] /\ kibC' = [kibC EXCEPT ![s] = 0] /\ req' = [req EXCEPT ![s] = "none"]
          /\ UNCHANGED <<limit, setleft, cancel, idle, blk, conn, gone, work, big, sinceI, kibI, killed, queue, kdet, scan, bad>>

\* SET @v: rtmem_session_account_is_chosen refuses what puts the session over the limit alone, or what a chosen one adds.
\* dead-ok: reached with "var" in Env: LimitChoice.sessions
SetVar(s) == /\ "var" \in Env /\ st[s] = "go" /\ work[s] > 0 /\ Bytes(s) < MaxSz
             /\ ~(limit # 0 /\ Total > limit /\ (Bytes(s) + 1 > limit \/ (sinceI[s] # 0 /\ Bytes(s) + 1 >= kibI[s])))
\* dead-ok: reached with "var" in Env: LimitChoice.sessions
             /\ idle' = [idle EXCEPT ![s] = @ + 1] /\ work' = [work EXCEPT ![s] = @ - 1]
             /\ big' = [big EXCEPT ![s] = @ \/ Bytes(s) + 1 >= limit]
             /\ UNCHANGED <<limit, setleft, cancel, call, blk, st, conn, gone, marks, scan, bad>>

\* session_state_decrease_ref_count clears tran_tag without a lock; the statement of a lost connection is interrupted before.
\* dead-ok: reached with "leave" in Env: LimitChoice.sessions
Leave(s) == /\ "leave" \in Env /\ conn[s] /\ ~gone[s] /\ st[s] = "none" /\ idle[s] > 0 /\ conn' = [conn EXCEPT ![s] = FALSE]
            /\ UNCHANGED <<limit, setleft, cancel, idle, call, blk, st, gone, work, marks, scan, bad, big>>
\* dead-ok: reached with "leave" in Env: LimitChoice.sessions
Return(s) == /\ ~conn[s] /\ ~gone[s] /\ work[s] > 0 /\ conn' = [conn EXCEPT ![s] = TRUE] /\ work' = [work EXCEPT ![s] = @ - 1]
             /\ UNCHANGED <<limit, setleft, cancel, idle, call, blk, st, gone, marks, scan, bad, big>>

------------------------------------------------------------------------------
\* The limit: rtmem_set_limit_bytes. A change to 0 takes the choices back in a second step, under the locks.
\* dead-ok: reached with a limit that changes: LimitChoice
SetLimit == /\ setleft > 0 /\ ~cancel /\ \E l \in Limits \ {limit} : limit' = l /\ cancel' = (l = 0)
\* dead-ok: reached with a limit that changes: LimitChoice
            /\ setleft' = setleft - 1 /\ UNCHANGED <<sess, marks, scan, bad>>
\* dead-ok: reached with a limit that changes: LimitChoice
CancelAll == /\ sinceI' = Zero /\ sinceC' = Zero /\ req' = [s \in S |-> "none"]
\* dead-ok: reached with a limit that changes: LimitChoice
             /\ killed' = No /\ queue' = {} /\ UNCHANGED <<kibI, kibC, kdet>>
\* dead-ok: reached with a limit that changes: LimitChoice
AfterZero == /\ cancel /\ ~Locked /\ cancel' = FALSE
\* dead-ok: the limit was set again before the second step (rtmem_recheck_cancel_aborts_if_below_limit reads it anew); SetLimit waits for cancel here
             /\ IF (limit = 0 \/ Total <= limit) /\ Mutant # "off_keeps" THEN CancelAll ELSE UNCHANGED marks
             /\ UNCHANGED <<limit, setleft, sess, scan, bad>>

------------------------------------------------------------------------------
\* The scan (one thread, the session control daemon). ScanTotal: all locks, the limit, the total.
Older(f) == [s \in S |-> IF f[s] = 0 THEN 0 ELSE IF f[s] > Grace THEN f[s] ELSE f[s] + 1]
ScanTotal ==
  /\ sc = "idle" /\ queue = {}       \* the kills of the last scan were drained before
  /\ "slow" \in Env \/ \A s \in S : ~late[s]
  /\ IF limit = 0 \/ Total <= limit
     THEN /\ (\E s \in S : sinceI[s] # 0 \/ sinceC[s] # 0 \/ req[s] # "none" \/ killed[s])
          /\ CancelAll /\ UNCHANGED <<scan>>
     ELSE /\ sc' = "total" /\ i' = 1 /\ slim' = limit /\ stot' = Total
          /\ sinceI' = Older(sinceI) /\ sinceC' = Older(sinceC)     \* a second has passed
          /\ UNCHANGED <<kibI, kibC, req, killed, queue, kdet, szI, szC, sS, sM, sT, sA, sD, dec>>
  /\ UNCHANGED <<limit, setleft, cancel, sess, bad>>

\* g_rtmem_pressure is set; then the accounts, one session after another.
ScanRead ==
  /\ sc \in {"total", "read"}
  /\ szI' = [szI EXCEPT ![i] = idle[i]] /\ szC' = [szC EXCEPT ![i] = call[i]]
  /\ LET a == sinceI[i]  c == IF Running(i) THEN sinceC[i] ELSE 0 IN
     /\ sS' = [sS EXCEPT ![i] = Max(a, c)]
     /\ sM' = [sM EXCEPT ![i] = Max(IF a # 0 THEN kibI[i] ELSE 0, IF c # 0 THEN kibC[i] ELSE 0)]
  /\ sT' = [sT EXCEPT ![i] = Ending(i)] /\ sA' = [sA EXCEPT ![i] = Asked(i)]
  /\ sD' = [sD EXCEPT ![i] = ~conn[i] /\ call[i] = 0]
  /\ IF i = N THEN sc' = (IF "resum" \in Env THEN "again" ELSE "choose") /\ i' = 1 ELSE sc' = "read" /\ i' = i + 1
  /\ UNCHANGED <<limit, setleft, cancel, sess, marks, slim, stot, dec, bad>>

\* not in the code: the total is read again after the accounts, and the smaller one counts
\* dead-ok: a correction that is not in the code: witness-torn-resum
ScanAgain == /\ sc = "again" /\ sc' = "choose" /\ stot' = (IF Total < stot THEN Total ELSE stot)
             /\ UNCHANGED <<limit, setleft, cancel, sess, marks, i, slim, szI, szC, sS, sM, sT, sA, sD, dec, bad>>

SzS(s) == szI[s] + szC[s]
\* rtmem_scan_rank: who ends, then who no connection holds, then the size; 0: it can not be chosen
Class(s) == IF sT[s] \/ sA[s] \/ killed[s] THEN 3 ELSE IF SzS(s) <= Min THEN 0 ELSE IF sD[s] THEN 2 ELSE 1
RankBefore(a, b) == \/ Class(a) > Class(b)
                    \/ Class(a) = Class(b) /\ (Class(a) = 3 \/ SzS(a) = SzS(b)) /\ a < b
                    \/ Class(a) = Class(b) /\ Class(a) # 3 /\ SzS(a) > SzS(b)
\* the slots of the table: the first Slots by rank (ties: the lower number, as one order of the buckets)
InTable(s) == Class(s) > 0 /\ Cardinality({r \in S : RankBefore(r, s)}) < Slots
GivesBack(s) == sT[s] \/ (sA[s] /\ (SzS(s) >= sM[s]))
InFlight == IF Mutant = "no_in_flight" THEN 0
            ELSE LET F == {s \in S : InTable(s) /\ (killed[s] \/ GivesBack(s))} IN
                 Sum([s \in S |-> IF killed[s] THEN SzS(s) ELSE szC[s]], F)
\* rtmem_session_beats: who no connection holds first, then the size, with an eighth more for one that is marked
Weight(s) == SzS(s) + (IF sS[s] # 0 THEN SzS(s) \div Eighth ELSE 0)
Beats(a, b) == \/ sD[a] /\ ~sD[b]
               \/ sD[a] = sD[b] /\ (Weight(a) > Weight(b) \/ (Weight(a) = Weight(b) /\ a < b))
Cands == {s \in S : InTable(s) /\ ~killed[s] /\ ~GivesBack(s) /\ SzS(s) > Min}
Covers(s) == szC[s] + (IF sD[s] THEN szI[s] ELSE szI[s] \div Eighth)
CoverBefore(s) == Sum([r \in S |-> Covers(r)], {r \in Cands : Beats(r, s)})
Remaining == stot - slim - InFlight
New(s) == s \in Cands /\ Remaining > 0 /\ CoverBefore(s) <= Remaining /\ (s \notin Inel \/ Mutant = "ends_utility")
Selected(s) == (InTable(s) /\ ~killed[s] /\ GivesBack(s)) \/ New(s)
\* sS counts from 1: 1 is the second it was chosen in, and Older has added the seconds since
Decision(s) ==
  IF killed[s] THEN "killed"
  ELSE IF ~Selected(s) THEN "no"
  ELSE IF sS[s] # 0 /\ sS[s] - 1 >= Grace /\ Mutant # "marks_only" THEN "kill"
  ELSE IF (SzS(s) > slim \/ sT[s] \/ sA[s] \/ (sS[s] # 0 /\ sS[s] - 1 >= Delay)) /\ Mutant # "marks_only" THEN "int"
  ELSE "mark"
\* a statement is chosen although what is about to come back covers the excess
Needless == \E s \in S : New(s) /\ LET F == {r \in S : sT[r] \/ killed[r]} IN
              stot - slim - Sum([r \in S |-> IF killed[r] THEN SzS(r) ELSE szC[r]], F) <= 0
ScanChoose ==
  /\ sc = "choose" /\ sc' = "apply" /\ dec' = [s \in S |-> Decision(s)]
  /\ bad' = IF bad # "none" THEN bad ELSE IF Needless THEN "chosen for what comes back" ELSE "none"
  /\ UNCHANGED <<limit, setleft, cancel, sess, marks, i, slim, stot, szI, szC, sS, sM, sT, sA, sD>>

\* The choice goes into the accounts; a statement that began since the read is one of its session.
ScanApply ==
  /\ sc = "apply"
  \* a session that has set no variable has no account of its own: its mark goes with the statement
  /\ LET d == dec[i]  chosen == d \in {"mark", "int", "kill"}
         age == IF sS[i] = 0 THEN 1 ELSE sS[i]  size == SzS(i)
         Kib(k) == IF d = "int" \/ sM[i] = 0 THEN size ELSE IF k = 0 THEN sM[i] ELSE k IN
     /\ sinceI' = [sinceI EXCEPT ![i] = IF chosen /\ idle[i] > 0 THEN age ELSE IF d = "killed" THEN @ ELSE 0]
     /\ sinceC' = [sinceC EXCEPT ![i] = IF ~Running(i) THEN @ ELSE IF chosen THEN age ELSE IF d = "killed" THEN @ ELSE 0]
     /\ kibI' = [kibI EXCEPT ![i] = IF chosen THEN Kib(@) ELSE @]
     /\ kibC' = [kibC EXCEPT ![i] = IF chosen /\ Running(i) THEN Kib(@) ELSE @]
     /\ req' = [req EXCEPT ![i] = IF ~Running(i) \/ d \in {"killed", "kill"} THEN @
                                  ELSE IF d = "int" THEN "int" ELSE IF d = "mark" THEN (IF @ = "none" THEN "mark" ELSE @) ELSE "none"]
     /\ killed' = [killed EXCEPT ![i] = @ \/ d = "kill"]
     /\ queue' = IF d = "kill" THEN queue \cup {i} ELSE queue
     /\ kdet' = [kdet EXCEPT ![i] = sD[i]]
  /\ IF i = N
     THEN /\ sc' = "idle" /\ i' = 1 /\ slim' = 0 /\ stot' = 0 /\ szI' = Zero /\ szC' = Zero /\ sS' = Zero /\ sM' = Zero
          /\ sT' = No /\ sA' = No /\ sD' = No /\ dec' = [s \in S |-> "no"]
     ELSE i' = i + 1 /\ UNCHANGED <<sc, slim, stot, szI, szC, sS, sM, sT, sA, sD, dec>>
  /\ UNCHANGED <<limit, setleft, cancel, sess, bad>>

\* session_drain_rtmem_kills, rtmem_drain_pending_kills, session_kill_for_rtmem_limit
Drain ==
  /\ sc = "idle" /\ queue # {}
  /\ IF (limit = 0 \/ Total <= limit) /\ Mutant # "kill_unchecked"
     THEN CancelAll /\ UNCHANGED <<sess, bad>>
     ELSE LET s == CHOOSE x \in queue : \A y \in queue : x <= y IN
          /\ queue' = queue \ {s}
          /\ IF conn[s] /\ kdet[s] /\ Mutant # "kill_returned"
\* dead-ok: reached with "leave" in Env: witness-came-back
             THEN /\ killed' = [killed EXCEPT ![s] = FALSE] /\ sinceI' = [sinceI EXCEPT ![s] = 0] /\ UNCHANGED <<sess, sinceC, req, bad>>
             ELSE /\ gone' = [gone EXCEPT ![s] = TRUE] /\ conn' = [conn EXCEPT ![s] = FALSE] /\ killed' = [killed EXCEPT ![s] = FALSE]
                  /\ idle' = [idle EXCEPT ![s] = 0] /\ call' = [call EXCEPT ![s] = 0] /\ blk' = [blk EXCEPT ![s] = FALSE]
                  /\ st' = [st EXCEPT ![s] = "none"] /\ sinceI' = [sinceI EXCEPT ![s] = 0] /\ sinceC' = [sinceC EXCEPT ![s] = 0]
                  /\ req' = [req EXCEPT ![s] = "none"] /\ UNCHANGED <<work, big>>
                  /\ bad' = IF bad # "none" THEN bad ELSE IF s \in Inel THEN "ineligible ended"
                            ELSE IF Total <= limit \/ limit = 0 THEN "killed under the limit"
                            ELSE IF conn[s] /\ kdet[s] THEN "killed after it came back" ELSE "none"
          /\ UNCHANGED <<kibI, kibC, kdet>>
  /\ UNCHANGED <<limit, setleft, cancel, scan>>

------------------------------------------------------------------------------
Scan == ScanTotal \/ ScanRead \/ ScanAgain \/ ScanChoose \/ ScanApply \/ Drain
Step(s) == Look(s) \/ SeeOver(s) \/ KeepBlock(s) \/ Tell(s) \/ Unask(s)
Session == \E s \in S : \/ Step(s) \/ Begin(s) \/ Grow(s) \/ Shrink(s) \/ NoAbort(s) \/ End(s) \/ SetVar(s) \/ Leave(s)
                         \/ Return(s)
\* The ghosts follow from the step. A look (two reads) lasts less than the second between two scans: no scan starts while a
\* look goes on that was there at the end of the last one.
Picked == picked' = [s \in S |-> IF st[s] = "none" \/ st'[s] = "none" \/ req'[s] = "none" THEN FALSE
                                ELSE picked[s] \/ (req'[s] = "int" /\ req[s] # "int")]
\* A scan ends when its choice is written, or when it only takes the marks back.
TakenBack == /\ sc = "idle" /\ sc' = "idle" /\ limit # 0 /\ st' = st /\ \A s \in S : req'[s] = "none" /\ sinceC'[s] = 0
             /\ \E s \in S : req[s] # "none" \/ sinceC[s] # 0
Late == late' = [s \in S |-> st'[s] = "over" /\ (late[s] \/ (sc = "apply" /\ sc' = "idle") \/ TakenBack)]
Next == (Scan \/ SetLimit \/ AfterZero \/ Session) /\ Picked /\ Late
\* A thread that was told or can not be told comes to its end; one that is asked looks. Nothing makes another statement end.
Do(A) == A /\ Picked /\ Late
Fair == /\ WF_vars(Do(Scan)) /\ WF_vars(Do(AfterZero))
        /\ \A s \in S : SF_vars(Do(Step(s))) /\ SF_vars(Do(End(s) /\ st[s] \in {"told", "noab"}))
Spec == Init /\ [][Next]_vars /\ Fair

------------------------------------------------------------------------------
TypeOK == /\ limit \in Limits /\ \A s \in S : idle[s] >= 0 /\ call[s] >= 0 /\ Bytes(s) <= MaxSz /\ (blk[s] => call[s] > 0)
\* C1 a statement ends only when a scan chose it, or it is over the limit alone, and it holds no less since
\* C2 a session is killed only while the server is over its limit, and not after its client came back; a utility never
\* C3 no statement is chosen for what another one is about to give back
\* C4 of several statements that are under the limit alone one goes on, when nothing else holds memory
Rules == bad = "none"
\* C5 a choice taken back leaves nothing: with the limit off no one can be told
OffIsOff == (limit = 0 /\ ~cancel /\ sc = "idle") => \A s \in S : req[s] # "int" /\ queue = {}
\* C6 the server gets under its limit, or nothing is left that it may end
Shielded == \E s \in Inel : Bytes(s) > Min
NothingLeft == \A s \in S \ Inel : Bytes(s) <= Min
GetsUnder == <>[](limit = 0 \/ Total <= limit \/ NothingLeft \/ Shielded)

W_Told == \A s \in S : ~Ending(s)
W_Killed == \A s \in S : ~gone[s]
W_CameBack == ~(\E s \in queue : conn[s] /\ kdet[s])
W_BeganInScan == ~(sc = "apply" /\ \E s \in S : dec[s] = "int" /\ Running(s) /\ call[s] = 0 /\ szC[s] > 0)
W_GaveBack == ~(\E s \in S : st[s] = "over" /\ Bytes(s) < kibC[s])
W_LostRequest == ~(\E s \in S : st[s] = "unask" /\ sc = "idle" /\ Bytes(s) >= kibC[s] /\ req[s] = "int")
W_OneTold == ~(\E s, r \in S : s # r /\ Ending(s) /\ Running(r) /\ ~Ending(r) /\ call[r] > 0 /\ sc = "apply" /\ dec[r] = "no")
=============================================================================
