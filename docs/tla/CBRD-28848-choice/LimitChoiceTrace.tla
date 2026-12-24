------------------------- MODULE LimitChoiceTrace -------------------------
(* Is a run that the instrumented server recorded a behavior of LimitChoice? The server logs the scan (the total, what it
   read of each session, its choice), each look of a statement that was asked to end, each statement that asked for more
   over the limit, begins and ends. It does not log each block: between two events the bytes of the sessions are set to
   what the next event says (Resize), and the clock goes on (Tick). Sizes are bytes, since is in seconds.
   A scan reads the sessions in the order of its table; the log numbers them 1..N. *)
EXTENDS LimitChoice, LimitChoiceTraceData

CONSTANT TraceLog
VARIABLES n, clock, seen, un  \* events taken; the second; the sessions that this scan has read; those whose mark the last scan took back
TVars == <<vars, n, clock, seen, un>>
Log == TraceLog
Ev == Log[n + 1]
More == n < Len(Log)

TInit == Init /\ n = 0 /\ clock = 0 /\ seen = {} /\ un = {}
Take == n' = n + 1 /\ UNCHANGED clock
Same == UNCHANGED seen

\* A second or more passed: rtmem_monotonic_sec () against abort_since_sec
Aged(f, d) == [s \in S |-> IF f[s] = 0 THEN 0 ELSE f[s] + d]
Tick == /\ More /\ clock # Ev.now /\ clock' = Ev.now
        /\ sinceI' = Aged(sinceI, Ev.now - clock) /\ sinceC' = Aged(sinceC, Ev.now - clock)
        /\ UNCHANGED <<limit, setleft, cancel, sess, kibI, kibC, req, killed, queue, kdet, scan, bad, n, seen>>
Now == More /\ clock = Ev.now
Is(a) == Now /\ Ev.a = a

SetSizes(s, x, y) == idle' = [idle EXCEPT ![s] = x] /\ call' = [call EXCEPT ![s] = y]
KeepSess == UNCHANGED <<limit, setleft, cancel, blk, conn, gone, work, big>>

TBegin == /\ Is("Begin") /\ st' = [st EXCEPT ![Ev.p] = "go"] /\ call' = [call EXCEPT ![Ev.p] = 0]
          /\ sinceC' = [sinceC EXCEPT ![Ev.p] = 0] /\ kibC' = [kibC EXCEPT ![Ev.p] = 0] /\ req' = [req EXCEPT ![Ev.p] = "none"]
          /\ KeepSess /\ UNCHANGED <<idle, sinceI, kibI, killed, queue, kdet, scan, bad>> /\ Take /\ Same
\* a statement that was told ends with the error: told = 1 iff the model has it so
TEnd == /\ Is("End") /\ (Ev.told = 1 <=> Ending(Ev.p))
        /\ st' = [st EXCEPT ![Ev.p] = "none"] /\ call' = [call EXCEPT ![Ev.p] = 0]
        /\ sinceC' = [sinceC EXCEPT ![Ev.p] = 0] /\ kibC' = [kibC EXCEPT ![Ev.p] = 0] /\ req' = [req EXCEPT ![Ev.p] = "none"]
        /\ KeepSess /\ UNCHANGED <<idle, sinceI, kibI, killed, queue, kdet, scan, bad>> /\ Take /\ Same
TCancel == Is("Cancel") /\ sc = "idle" /\ CancelAll /\ UNCHANGED <<limit, setleft, cancel, sess, scan, bad>> /\ Take /\ Same
\* rtmem_account_request_end: over the limit alone, or chosen and no smaller
Kib(b) == ((b + 1023) \div 1024) * 1024
TAsk == LET s == Ev.p IN
        /\ Is("Ask") /\ Ev.tot > Ev.lim /\ (Ev.bytes > Ev.lim \/ ((sinceC[s] # 0 \/ s \in un) /\ Kib(Ev.bytes) >= kibC[s]))
        /\ sinceC' = [sinceC EXCEPT ![s] = Max(@, 1)] /\ kibC' = [kibC EXCEPT ![s] = Kib(Ev.bytes)]
        /\ req' = [req EXCEPT ![s] = "int"]
        /\ KeepSess /\ UNCHANGED <<idle, call, st, sinceI, kibI, killed, queue, kdet, scan, bad>> /\ Take /\ Same
\* rtmem_account_must_end: of a statement that was asked (its poll, its refused block), and of one that is only marked when it
\* takes more (rtmem_check_growth). It reads its mark first and waits for the locks of a scan then: the scan may have taken
\* the mark back meanwhile (un), which comes too late for this look. The size it compares with is the one that the model noted
TLook == /\ Is("Look") /\ (sinceC[Ev.p] # 0 \/ Ev.p \in un) /\ Ev.kib * 1024 = kibC[Ev.p]
         /\ st' = [st EXCEPT ![Ev.p] = IF Ending(Ev.p) \/ req[Ev.p] # "int" THEN @ ELSE IF Kib(Ev.bytes) >= kibC[Ev.p] THEN "over" ELSE "go"]
         /\ KeepSess /\ UNCHANGED <<idle, call, marks, scan, bad>> /\ Take /\ Same
TTell == /\ Is("Tell") /\ st[Ev.p] \in {"over", "told"} /\ st' = [st EXCEPT ![Ev.p] = IF Ev.fail = 1 THEN "told" ELSE @]
         /\ KeepSess /\ UNCHANGED <<idle, call, marks, scan, bad>> /\ Take /\ Same

\* the scan: the total as logged, then one session for each Read event, with the marks that the model has for it
TTotal == /\ Is("Total") /\ sc = "idle" /\ Ev.tot > Ev.lim /\ sc' = "total" /\ i' = 1 /\ slim' = Ev.lim /\ stot' = Ev.tot /\ seen' = {}
          /\ UNCHANGED <<limit, setleft, cancel, sess, marks, szI, szC, sS, sM, sT, sA, sD, dec, bad>> /\ Take
TRead == LET s == Ev.p
             c == IF Running(s) THEN sinceC[s] ELSE 0
             age == Max(sinceI[s], c) IN
         /\ Is("Read") /\ sc \in {"total", "read"} /\ s \notin seen
         /\ Ev.tun = 0 /\ Ev.age = age /\ (Ev.told = 1 <=> Ending(s)) /\ (Ev.asked = 1 <=> Asked(s)) /\ (Ev.killed = 1 <=> killed[s])
         /\ Ev.size = Max(IF sinceI[s] # 0 THEN kibI[s] ELSE 0, IF c # 0 THEN kibC[s] ELSE 0)
         /\ sc' = "read" /\ seen' = seen \cup {s}
         /\ szI' = [szI EXCEPT ![s] = Ev.idle] /\ szC' = [szC EXCEPT ![s] = Ev.call] /\ sS' = [sS EXCEPT ![s] = age]
         /\ sM' = [sM EXCEPT ![s] = Ev.size] /\ sT' = [sT EXCEPT ![s] = Ending(s)] /\ sA' = [sA EXCEPT ![s] = Asked(s)]
         /\ sD' = [sD EXCEPT ![s] = (Ev.det = 1)]
         /\ UNCHANGED <<limit, setleft, cancel, sess, marks, i, slim, stot, dec, bad>> /\ Take
\* the choice of the model has to be the logged one, for each session of the table
TDec == /\ Is("Dec") /\ sc \in {"read", "choose"} /\ Decision(Ev.p) = Ev.d /\ sc' = "choose" /\ dec' = [dec EXCEPT ![Ev.p] = Ev.d]
        /\ UNCHANGED <<limit, setleft, cancel, sess, marks, i, slim, stot, szI, szC, sS, sM, sT, sA, sD, bad>> /\ Take /\ Same
\* the choice goes into the accounts of all sessions in the locks of the scan
TApply ==
  /\ Is("Choose") /\ sc \in {"total", "read", "choose"} /\ Ev.k = Cardinality(seen)
  /\ LET chosen(s) == dec[s] \in {"mark", "int", "kill"}
         age(s) == IF sS[s] = 0 THEN 1 ELSE sS[s]
         K(s, k) == IF dec[s] = "int" \/ sM[s] = 0 THEN Kib(SzS(s)) ELSE IF k = 0 THEN sM[s] ELSE k IN
     /\ sinceI' = [s \in S |-> IF chosen(s) /\ szI[s] > 0 THEN age(s) ELSE IF dec[s] = "killed" THEN sinceI[s] ELSE 0]
     /\ sinceC' = [s \in S |-> IF ~Running(s) THEN 0 ELSE IF chosen(s) THEN age(s) ELSE IF dec[s] = "killed" THEN sinceC[s] ELSE 0]
     /\ kibI' = [s \in S |-> IF chosen(s) THEN K(s, kibI[s]) ELSE kibI[s]]
     /\ kibC' = [s \in S |-> IF chosen(s) /\ Running(s) THEN K(s, kibC[s]) ELSE kibC[s]]
     /\ req' = [s \in S |-> IF ~Running(s) \/ dec[s] \in {"killed", "kill"} THEN req[s] ELSE IF dec[s] = "int" THEN "int"
                            ELSE IF dec[s] = "mark" THEN (IF req[s] = "none" THEN "mark" ELSE req[s]) ELSE "none"]
     /\ killed' = [s \in S |-> killed[s] \/ dec[s] = "kill"]
  /\ sc' = "idle" /\ i' = 1 /\ slim' = 0 /\ stot' = 0 /\ szI' = Zero /\ szC' = Zero /\ sS' = Zero /\ sM' = Zero /\ sT' = No /\ sA' = No
  /\ sD' = No /\ dec' = [s \in S |-> "no"] /\ seen' = {}
  /\ UNCHANGED <<limit, setleft, cancel, sess, queue, kdet, bad>> /\ Take
\* a killed session is gone: its account leaves the list
TGone == /\ Is("Gone") /\ killed' = [killed EXCEPT ![Ev.p] = FALSE] /\ sinceI' = [sinceI EXCEPT ![Ev.p] = 0]
         /\ UNCHANGED <<limit, setleft, cancel, sess, sinceC, kibI, kibC, req, queue, kdet, scan, bad>> /\ Take /\ Same

Unmarked == un' = IF sc # "idle" /\ sc' = "idle" THEN {s \in S : sinceC[s] # 0 /\ sinceC'[s] = 0} ELSE un
TNext == /\ Tick \/ TBegin \/ TEnd \/ TCancel \/ TAsk \/ TLook \/ TTell \/ TTotal \/ TRead \/ TDec \/ TApply \/ TGone
         /\ Unmarked /\ UNCHANGED ghosts
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == n < Len(Log)
=============================================================================
