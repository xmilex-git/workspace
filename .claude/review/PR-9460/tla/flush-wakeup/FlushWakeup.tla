---------------------------- MODULE FlushWakeup ----------------------------
(* PR 9460 (CBRD-29299): the handover between the threads that ask for a log
   flush and the log flush daemon, which sleeps in cubthread::waiter. One
   action is one access of shared state, or the code between two lock points.
   hw = FALSE is every other daemon: only stop () must not be lost. *)
EXTENDS Naturals

CONSTANTS Committers, Others, MaxC, MaxO, MaxTO, MaxOF, HasWorks, Mutant
ASSUME /\ Mutant \in {"none", "no_recheck", "plain_status", "early_recheck", "no_stop_check", "no_second_check",
                      "reset_outside_gc", "skip_always"}
       /\ HasWorks \subseteq BOOLEAN /\ {"S", "D", "none"} \cap (Committers \cup Others) = {}
\* apalache-type: Committers Set(Str)
\* apalache-type: Others Set(Str)
\* apalache-type: MaxC Int
\* apalache-type: MaxO Int
\* apalache-type: MaxTO Int
\* apalache-type: MaxOF Int
\* apalache-type: HasWorks Set(Bool)
\* apalache-type: hw Bool
\* apalache-type: Mutant Str
\* apalache-type: status Str
\* apalache-type: sbuf Bool
\* apalache-type: mm Str
\* apalache-type: gm Str
\* apalache-type: req Bool
\* apalache-type: stop Bool
\* apalache-type: up Bool
\* apalache-type: sig Bool
\* apalache-type: dpc Str
\* apalache-type: wpc Str -> Str
\* apalache-type: need Str -> Bool
\* apalache-type: csig Str -> Bool
\* apalache-type: cnt Str -> Int
\* apalache-type: tos Int
\* apalache-type: ofs Int
\* apalache-type: badAssert Bool
\* apalache-type: dskip Bool
VARIABLES hw,        \* the looper got a has_work function: the log flush daemon
          status,    \* waiter::m_status: RUN, SLEEP, AWAKE
          sbuf,      \* plain_status only: the SLEEP store is still in the store buffer of the daemon
          mm,        \* waiter::m_mutex holder
          gm,        \* group_commit_info.gc_mutex holder
          req,       \* log_Flush_has_been_requested
          stop,      \* looper::m_stop
          up,        \* BO_IS_SERVER_RESTARTED ()
          sig,       \* the condvar of the waiter was notified while the daemon waits on it
          dpc, wpc,  \* program counters: the daemon, each waker
          need,      \* the log record of the commit is not on disk (logpb_need_wal)
          csig,      \* the broadcast of gc_cond reached this committer
          cnt,       \* commits / requests done by each waker
          tos,       \* timeouts and spurious wakeups so far (environment)
          ofs,       \* flushes by another thread so far (environment)
          badAssert, \* ghost: an assert of goto_sleep, awake or run fails
          dskip      \* ghost: the last sleep was skipped by has_work
vars == <<hw, status, sbuf, mm, gm, req, stop, up, sig, dpc, wpc, need, csig, cnt, tos, ofs, badAssert, dskip>>

Wakers == Committers \cup Others \cup {"S"}
\* what a thread without m_mutex reads
Seen == IF sbuf THEN "RUN" ELSE status  \* dead-ok: the THEN arm belongs to mutant plain_status

Init == /\ hw \in HasWorks
        /\ status = "RUN" /\ sbuf = FALSE /\ mm = "none" /\ gm = "none"
        /\ req = FALSE /\ stop = FALSE /\ up = FALSE /\ sig = FALSE
        /\ dpc = "D_top" /\ wpc = [w \in Wakers |-> "idle"]
        /\ need = [w \in Wakers |-> FALSE] /\ csig = [w \in Wakers |-> FALSE]
        /\ cnt = [w \in Wakers |-> 0] /\ tos = 0 /\ ofs = 0
        /\ badAssert = FALSE /\ dskip = FALSE

---------------------------------------------------------------------------
(* the daemon: daemon::loop_with_context, log_flush_execute, looper::put_to_sleep, waiter::wait_for / wait_inf *)
DUnch == UNCHANGED <<stop, up, wpc, need, csig, cnt, tos, ofs>>  \* dead-ok: under D_clear, which mutant reset_outside_gc alone reaches

D_top == /\ dpc = "D_top"
         /\ dpc' = IF stop THEN "D_done" ELSE "D_exec"
         /\ UNCHANGED <<status, sbuf, mm, gm, req, sig, badAssert, dskip>> /\ DUnch
D_exec == /\ dpc = "D_exec"
          /\ dpc' = IF hw /\ up /\ req THEN "D_flush" ELSE "D_pstop"
          /\ UNCHANGED <<status, sbuf, mm, gm, req, sig, badAssert, dskip>> /\ DUnch
D_flush == /\ dpc = "D_flush"
           /\ need' = [w \in Wakers |-> FALSE]
           /\ dpc' = "D_bc"
           /\ UNCHANGED <<status, sbuf, mm, gm, req, sig, badAssert, dskip, stop, up, wpc, csig, cnt, tos, ofs>>
D_bc == /\ dpc = "D_bc" /\ gm = "none"
        /\ csig' = [w \in Wakers |-> csig[w] \/ wpc[w] = "C_sleep"]
        \* dead-ok: the ELSE arms belong to mutant reset_outside_gc
        /\ req' = IF Mutant # "reset_outside_gc" THEN FALSE ELSE req
        \* dead-ok: the ELSE arms belong to mutant reset_outside_gc
        /\ dpc' = IF Mutant # "reset_outside_gc" THEN "D_pstop" ELSE "D_clear"
        /\ UNCHANGED <<status, sbuf, mm, gm, sig, badAssert, dskip, stop, up, wpc, need, cnt, tos, ofs>>
\* dead-ok: mutant reset_outside_gc only
D_clear == /\ dpc = "D_clear" /\ req' = FALSE /\ dpc' = "D_pstop"
           /\ UNCHANGED <<status, sbuf, mm, gm, sig, badAssert, dskip>> /\ DUnch
D_pstop == /\ dpc = "D_pstop"
           /\ dpc' = IF stop THEN "D_top" ELSE "D_setup"
           /\ UNCHANGED <<status, sbuf, mm, gm, req, sig, badAssert, dskip>> /\ DUnch
\* a pending request makes the period 0: wait_for returns at once
D_setup == /\ dpc = "D_setup"
           /\ dpc' = IF hw /\ req THEN "D_top" ELSE "D_lock"
           /\ dskip' = FALSE
           /\ UNCHANGED <<status, sbuf, mm, gm, req, sig, badAssert>> /\ DUnch
\* the last round took the full period, so no time is left to sleep: wait_for (0) returns at once
D_late == /\ dpc = "D_setup" /\ dpc' = "D_top" /\ dskip' = FALSE
          /\ UNCHANGED <<status, sbuf, mm, gm, req, sig, badAssert>> /\ DUnch
D_lock == /\ dpc = "D_lock" /\ mm = "none" /\ mm' = "D"
          \* dead-ok: the THEN arm belongs to mutant early_recheck
          /\ dpc' = IF Mutant = "early_recheck" THEN "D_hwstop" ELSE "D_goto"
          /\ UNCHANGED <<status, sbuf, gm, req, sig, badAssert, dskip>> /\ DUnch
D_goto == /\ dpc = "D_goto"
          /\ status' = "SLEEP" /\ sbuf' = (Mutant = "plain_status")
          /\ badAssert' = (badAssert \/ status # "RUN")
          \* dead-ok: "D_enter" here belongs to the mutants no_recheck and early_recheck
          /\ dpc' = IF Mutant \in {"no_recheck", "early_recheck"} THEN "D_enter" ELSE "D_hwstop"
          /\ UNCHANGED <<mm, gm, req, sig, dskip>> /\ DUnch
\* has_work returned TRUE: run () follows; before goto_sleep (early_recheck) there is only the unlock
Skip == /\ dskip' = TRUE
        \* dead-ok: the THEN arm belongs to mutant early_recheck
        /\ IF Mutant = "early_recheck" THEN dpc' = "D_top" /\ mm' = "none" ELSE dpc' = "D_run" /\ UNCHANGED mm
\* dead-ok: "D_goto" here belongs to mutant early_recheck
NoSkip == dpc' = (IF Mutant = "early_recheck" THEN "D_goto" ELSE "D_enter") /\ UNCHANGED <<mm, dskip>>
D_hwstop == /\ dpc = "D_hwstop"
            /\ IF stop /\ Mutant # "no_stop_check" THEN Skip ELSE dpc' = "D_hwreq" /\ UNCHANGED <<mm, dskip>>
            /\ UNCHANGED <<status, sbuf, gm, req, sig, badAssert>> /\ DUnch
D_hwreq == /\ dpc = "D_hwreq"
           /\ IF (hw /\ req) \/ Mutant = "skip_always" THEN Skip ELSE NoSkip
           /\ UNCHANGED <<status, sbuf, gm, req, sig, badAssert>> /\ DUnch
\* condvar wait: the release of m_mutex and the sleep are one step; the release drains the store buffer
D_enter == /\ dpc = "D_enter" /\ mm' = "none" /\ sbuf' = FALSE /\ sig' = FALSE /\ dpc' = "D_wait"
           /\ UNCHANGED <<status, gm, req, badAssert, dskip>> /\ DUnch
\* a notify, or a spurious wakeup, with the predicate m_status == AWAKENING
D_woke == /\ dpc = "D_wait" /\ sig /\ mm = "none"
          /\ sig' = FALSE
          /\ IF status = "AWAKE" THEN mm' = "D" /\ dpc' = "D_run" ELSE UNCHANGED <<mm, dpc>>
          /\ UNCHANGED <<status, sbuf, gm, req, badAssert, dskip>> /\ DUnch
D_run == /\ dpc = "D_run"
         /\ status' = "RUN" /\ sbuf' = FALSE /\ mm' = "none"
         /\ badAssert' = (badAssert \/ status = "RUN")
         /\ dpc' = "D_top"
         /\ UNCHANGED <<gm, req, sig, dskip>> /\ DUnch
Daemon == D_top \/ D_exec \/ D_flush \/ D_bc \/ D_clear \/ D_pstop \/ D_setup \/ D_late \/ D_lock \/ D_goto \/ D_hwstop \/ D_hwreq
          \/ D_enter \/ D_woke \/ D_run

---------------------------------------------------------------------------
(* the wakers: log_wakeup_log_flush_daemon + waiter::wakeup, called under gc_mutex by a committer, with no lock by
   another thread, and without a request by daemon::stop_execution *)
WUnch == UNCHANGED <<dpc, stop, up, tos, ofs, dskip>>
Go(w, l) == wpc' = [wpc EXCEPT ![w] = l]
After(w) == IF w \in Committers THEN "C_wait" ELSE IF w = "S" THEN "S_join" ELSE "O_end"

K_req(w) == /\ \/ w \in Committers /\ wpc[w] = "K_req"
               \/ w \in Others /\ wpc[w] = "idle" /\ cnt[w] < MaxO
            /\ req' = TRUE /\ Go(w, "K_read")
            /\ UNCHANGED <<status, sbuf, mm, gm, sig, need, csig, cnt, badAssert>> /\ WUnch
K_read(w) == /\ wpc[w] = "K_read"
             /\ Go(w, IF Seen = "SLEEP" THEN "K_lock" ELSE After(w))
             /\ UNCHANGED <<status, sbuf, mm, gm, req, sig, need, csig, cnt, badAssert>> /\ WUnch
\* lock, check again, awake, unlock: all under m_mutex
K_lock(w) == /\ wpc[w] = "K_lock" /\ mm = "none"
             /\ IF status = "SLEEP" \/ Mutant = "no_second_check"
                THEN /\ status' = "AWAKE" /\ badAssert' = (badAssert \/ status # "SLEEP") /\ Go(w, "K_notify")
                ELSE UNCHANGED <<status, badAssert>> /\ Go(w, After(w))
             /\ UNCHANGED <<sbuf, mm, gm, req, sig, need, csig, cnt>> /\ WUnch
K_notify(w) == /\ wpc[w] = "K_notify"
               /\ sig' = (sig \/ dpc = "D_wait") /\ Go(w, After(w))
               /\ UNCHANGED <<status, sbuf, mm, gm, req, need, csig, cnt, badAssert>> /\ WUnch
O_end(w) == /\ w \in Others /\ wpc[w] = "O_end" /\ Go(w, "idle") /\ cnt' = [cnt EXCEPT ![w] = @ + 1]
            /\ UNCHANGED <<status, sbuf, mm, gm, req, sig, need, csig, badAssert>> /\ WUnch

(* the wait loop of logpb_flush_pages *)
CUnch == UNCHANGED <<status, sbuf, mm, sig, badAssert>> /\ WUnch
C_append(c) == /\ hw /\ wpc[c] = "idle" /\ cnt[c] < MaxC /\ up
               /\ need' = [need EXCEPT ![c] = TRUE] /\ Go(c, "C_while")
               /\ UNCHANGED <<gm, req, csig, cnt>> /\ CUnch
C_while(c) == /\ wpc[c] = "C_while"
              /\ IF need[c] THEN Go(c, "C_check") /\ UNCHANGED cnt
                 ELSE Go(c, "idle") /\ cnt' = [cnt EXCEPT ![c] = @ + 1]
              /\ UNCHANGED <<gm, req, need, csig>> /\ CUnch
C_check(c) == /\ wpc[c] = "C_check" /\ gm = "none"
              /\ IF need[c] THEN Go(c, "K_req") /\ gm' = c /\ UNCHANGED cnt
                 ELSE Go(c, "idle") /\ cnt' = [cnt EXCEPT ![c] = @ + 1] /\ UNCHANGED gm
              /\ UNCHANGED <<req, need, csig>> /\ CUnch
C_wait(c) == /\ wpc[c] = "C_wait"
             /\ gm' = "none" /\ csig' = [csig EXCEPT ![c] = FALSE] /\ Go(c, "C_sleep")
             /\ UNCHANGED <<req, need, cnt>> /\ CUnch
C_woke(c) == /\ wpc[c] = "C_sleep" /\ csig[c] /\ gm = "none"
             /\ csig' = [csig EXCEPT ![c] = FALSE] /\ Go(c, "C_while")
             /\ UNCHANGED <<gm, req, need, cnt>> /\ CUnch

(* daemon::stop_execution; the server stops the flush daemon after its commits *)
StopNow == /\ wpc["S"] = "idle" /\ up /\ (hw => \A c \in Committers : wpc[c] = "idle")
           /\ stop' = TRUE /\ Go("S", "K_read")
           /\ UNCHANGED <<status, sbuf, mm, gm, req, up, sig, dpc, need, csig, cnt, tos, ofs, badAssert, dskip>>
\* the count only bounds the search: a commit after the stop has no daemon to serve it
S_stop == (hw => \A c \in Committers : cnt[c] = MaxC) /\ StopNow
S_join == /\ wpc["S"] = "S_join" /\ dpc = "D_done" /\ Go("S", "S_done")
          /\ UNCHANGED <<status, sbuf, mm, gm, req, sig, need, csig, cnt, badAssert>> /\ WUnch
Waker(w) == K_req(w) \/ K_read(w) \/ K_lock(w) \/ K_notify(w) \/ O_end(w)
Committer(c) == C_append(c) \/ C_while(c) \/ C_check(c) \/ C_wait(c) \/ C_woke(c)

---------------------------------------------------------------------------
(* environment *)
EUnch == UNCHANGED <<status, sbuf, gm, req, stop, wpc, badAssert, dskip, cnt>>
Boot == /\ ~up /\ up' = TRUE /\ UNCHANGED <<mm, sig, dpc, need, csig, tos, ofs>> /\ EUnch
D_timeout == /\ tos < MaxTO /\ tos' = tos + 1 /\ dpc = "D_wait" /\ mm = "none"
             /\ mm' = "D" /\ dpc' = "D_run" /\ sig' = FALSE
             /\ UNCHANGED <<up, need, csig, ofs>> /\ EUnch
D_spurious == /\ tos < MaxTO /\ tos' = tos + 1 /\ dpc = "D_wait" /\ ~sig /\ sig' = TRUE
              /\ UNCHANGED <<up, mm, dpc, need, csig, ofs>> /\ EUnch
\* the 1 s limit of pthread_cond_timedwait on gc_cond, or a spurious wakeup of it
C_timeout(c) == /\ tos < MaxTO /\ tos' = tos + 1 /\ wpc[c] = "C_sleep" /\ ~csig[c]
                /\ csig' = [csig EXCEPT ![c] = TRUE]
                /\ UNCHANGED <<up, mm, sig, dpc, need, ofs>> /\ EUnch
\* another thread flushes the log itself (logpb_flush_pages_direct): no broadcast
OtherFlush == /\ ofs < MaxOF /\ ofs' = ofs + 1 /\ need' = [w \in Wakers |-> FALSE]
              /\ UNCHANGED <<up, mm, sig, dpc, csig, tos>> /\ EUnch
\* dead-ok: mutant plain_status only
Drain == /\ sbuf /\ sbuf' = FALSE
         /\ UNCHANGED <<status, mm, gm, req, stop, up, sig, dpc, wpc, need, csig, cnt, tos, ofs, badAssert, dskip>>
Env == D_timeout \/ D_spurious \/ (\E c \in Committers : C_timeout(c)) \/ OtherFlush \/ Drain

Terminating == dpc = "D_done" /\ wpc["S"] = "S_done" /\ UNCHANGED vars

Steps == \/ Daemon \/ Boot \/ S_stop \/ S_join \/ Env
         \/ \E w \in Wakers : Waker(w)
         \/ \E c \in Committers : Committer(c)
Next == (Steps /\ UNCHANGED hw) \/ Terminating
Spec == Init /\ [][Next]_vars
\* each thread keeps running; the environment (timeouts, spurious wakeups, other flushes) promises nothing
Fair == /\ WF_vars(Daemon /\ UNCHANGED hw) /\ WF_vars(Boot /\ UNCHANGED hw) /\ WF_vars(S_stop /\ UNCHANGED hw) /\ WF_vars(S_join /\ UNCHANGED hw)
        /\ \A w \in Wakers : WF_vars(Waker(w) /\ UNCHANGED hw)
        /\ \A c \in Committers : WF_vars(Committer(c) /\ UNCHANGED hw)
LiveSpec == Spec /\ Fair

---------------------------------------------------------------------------
(* claims *)
InWake(w) == wpc[w] \in {"K_read", "K_lock"}
\* the daemon is asleep and nothing was done yet to end the sleep
Asleep == dpc = "D_wait" /\ status = "SLEEP"
\* C1: a request is never left with a sleeping daemon and nobody on the way to wake it
NoLostRequest == ~(hw /\ Asleep /\ req /\ \A w \in Wakers : ~InWake(w))
\* C1: a committer that waits is covered by a request, by the daemon at work, or by a broadcast
WaiterCovered == \A c \in Committers : wpc[c] = "C_sleep" /\ ~csig[c] => req
\* C2: the same for the stop
NoLostStop == ~(Asleep /\ stop /\ ~InWake("S"))
\* C3: the asserts of goto_sleep, awake and run hold
AssertsHold == ~badAssert
\* C4: a sleep is skipped only for a request or a stop
SkipHasReason == dskip /\ dpc = "D_run" => (hw /\ req) \/ stop
\* C1, C2 as liveness, with no timeout to help
CommitsReturn == \A c \in Committers : wpc[c] = "C_sleep" ~> wpc[c] = "idle"
StopEnds == stop ~> dpc = "D_done"

---------------------------------------------------------------------------
(* inductive invariant *)
DLabels == {"D_top", "D_exec", "D_flush", "D_bc", "D_pstop", "D_setup", "D_lock", "D_goto", "D_hwstop", "D_hwreq",
            "D_enter", "D_wait", "D_run", "D_done"}
TypeOK == /\ hw \in BOOLEAN /\ status \in {"RUN", "SLEEP", "AWAKE"} /\ sbuf \in BOOLEAN
          /\ mm \in {"none", "D"} /\ gm \in Committers \cup {"none"}
          /\ req \in BOOLEAN /\ stop \in BOOLEAN /\ up \in BOOLEAN /\ sig \in BOOLEAN
          /\ dpc \in DLabels
          /\ wpc \in [Wakers -> {"idle", "K_req", "K_read", "K_lock", "K_notify", "O_end", "C_while", "C_check", "C_wait",
                                 "C_sleep", "S_join", "S_done"}]
          /\ need \in [Wakers -> BOOLEAN] /\ csig \in [Wakers -> BOOLEAN]
          /\ cnt \in [Wakers -> Nat] /\ tos \in Nat /\ ofs \in Nat
          /\ badAssert \in BOOLEAN /\ dskip \in BOOLEAN
NoBuffer == ~sbuf
Labels == /\ \A w \in Others : wpc[w] \in {"idle", "K_read", "K_lock", "K_notify", "O_end"}
          /\ wpc["S"] \in {"idle", "K_read", "K_lock", "K_notify", "S_join", "S_done"}
          /\ \A c \in Committers : wpc[c] \notin {"O_end", "S_join", "S_done"}
MutexHeld == mm = "D" <=> dpc \in {"D_goto", "D_hwstop", "D_hwreq", "D_enter", "D_run"}
GcHeld == \A c \in Committers : gm = c <=> wpc[c] \in {"K_req", "K_read", "K_lock", "K_notify", "C_wait"}
StatusOK == /\ dpc \in {"D_hwstop", "D_hwreq", "D_enter"} => status = "SLEEP"
            /\ dpc \in {"D_wait", "D_run"} => status # "RUN"
            /\ dpc \notin {"D_hwstop", "D_hwreq", "D_enter", "D_wait", "D_run"} => status = "RUN"
StopOK == stop <=> wpc["S"] # "idle"
CommitterReq == \A c \in Committers : wpc[c] \in {"K_read", "K_lock", "K_notify", "C_wait"} => req
\* the recheck: once the daemon passed has_work, a request or a stop has a waker that will still see SLEEPING
RequestSeen == hw /\ req /\ status = "SLEEP" /\ dpc \in {"D_enter", "D_wait"} => \E w \in Wakers : InWake(w)
StopSeen == stop /\ status = "SLEEP" /\ dpc \in {"D_hwreq", "D_enter", "D_wait"} => InWake("S")
AwakeSignalled == dpc = "D_wait" /\ status = "AWAKE" => sig \/ \E w \in Wakers : wpc[w] = "K_notify"
Exited == dpc = "D_done" => stop
SkipCleared == dskip => dpc \notin {"D_lock", "D_goto", "D_hwstop", "D_hwreq", "D_enter", "D_wait"}
OnlyFlushCommits == ~hw => \A c \in Committers : wpc[c] = "idle"
IndInv ==
  /\ TypeOK
  /\ NoBuffer
  /\ Labels
  /\ MutexHeld
  /\ GcHeld
  /\ StatusOK
  /\ StopOK
  /\ CommitterReq
  /\ WaiterCovered
  /\ RequestSeen
  /\ StopSeen
  /\ AwakeSignalled
  /\ Exited
  /\ SkipCleared
  /\ OnlyFlushCommits
  /\ AssertsHold
  /\ SkipHasReason
  /\ NoLostRequest
  /\ NoLostStop

CInit == /\ Committers = {"c1", "c2", "c3"} /\ Others = {"o1", "o2"} /\ HasWorks = BOOLEAN /\ Mutant = "none"
         /\ MaxC \in Nat /\ MaxO \in Nat /\ MaxTO \in Nat /\ MaxOF \in Nat

(* witnesses: reached states *)
\* the window of the ticket is hit: a request comes after the period decision, and the recheck sees it
NotWindowHit == ~(dskip /\ dpc = "D_run" /\ req /\ ~stop)
NotStopWindow == ~(dskip /\ dpc = "D_run" /\ stop /\ ~req)
NotAllDone == ~(dpc = "D_done" /\ wpc["S"] = "S_done" /\ \A c \in Committers : cnt[c] = MaxC)
=============================================================================
