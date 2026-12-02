-------------------------------- MODULE TxEnd --------------------------------
(* The request layer of PR 8653 (CBRD-26793, CBRD-28180) at 802149e07: the execution token
   (tx_exec_token, logtb_exec_begin () / _end () / _yield () / _resume ()), the transaction end while a
   parallel section is open (xtran_end_is_refused_or_aborted (), lock_group_defer_abort ()), and the
   deadlock victim whose first thread is a PL callback request or a parallel pool thread
   (lock_suspend_internal (), tran_defer_abort_to_pl_caller ()).

   R1 is a client request of transaction T (SELECT f () ... over a parallel scan, or CALL f ()). It may open a
   parallel section (its pool threads, W), and f () sends callbacks to the client, one per round: one the
   client replies to (R1 waits in css_receive_data_from_client_with_timeout ()), or one with no reply
   (CHANGE_RIGHTS, CBRD-27782). While handling a callback the client sends requests of T, one at a time (R2):
   the SQL of f () for a reply callback, the db_user fetch for a no-reply one. A request of R2 reads, commits,
   rolls back, or is made the first thread of a deadlock victim. W may be made the first thread of a deadlock
   victim too. *)
EXTENDS Naturals

CONSTANTS Mutant, Sections, Outcomes, CallbackKinds, WorkerVictim, Nested, MaxRounds, MaxReqs, MaxDataWaits

\* apalache-type: Mutant Str
\* apalache-type: Sections Set(Bool)
\* apalache-type: Outcomes Set(Str)
\* apalache-type: CallbackKinds Set(Str)
\* apalache-type: WorkerVictim Set(Bool)
\* apalache-type: Nested Bool
\* apalache-type: MaxRounds Int
\* apalache-type: MaxReqs Int
\* apalache-type: MaxDataWaits Int

Mutants == {"none", "no_token", "no_yield", "pre_change_callback_victim", "no_defer_in_section",
            "no_commit_refusal", "pre_change_worker_victim", "no_deferred_check", "double_abort"}
ASSUME Mutant \in Mutants /\ MaxRounds \in Nat /\ MaxReqs \in Nat

VARIABLES token, pc1, pc2, pcw, section, cbKind, clientCb, rounds, reqs, dwaits, outcome, wVictim, victim, deferred,
          interrupt, aborted, committed, replyErr, r1Err, twoRunning, abortUnderWorker, abortUnderCallback,
          commitUnderWorker

\* apalache-type: token Str
\* apalache-type: pc1 Str
\* apalache-type: pc2 Str
\* apalache-type: pcw Str
\* apalache-type: section Bool
\* apalache-type: cbKind Str
\* apalache-type: clientCb Str
\* apalache-type: rounds Int
\* apalache-type: reqs Int
\* apalache-type: dwaits Int
\* apalache-type: outcome Str
\* apalache-type: wVictim Bool
\* apalache-type: victim Bool
\* apalache-type: deferred Bool
\* apalache-type: interrupt Bool
\* apalache-type: aborted Int
\* apalache-type: committed Bool
\* apalache-type: replyErr Bool
\* apalache-type: r1Err Bool
\* apalache-type: twoRunning Bool
\* apalache-type: abortUnderWorker Bool
\* apalache-type: abortUnderCallback Bool
\* apalache-type: commitUnderWorker Bool

vars == <<token, pc1, pc2, pcw, section, cbKind, clientCb, rounds, reqs, dwaits, outcome, wVictim, victim, deferred,
          interrupt, aborted, committed, replyErr, r1Err, twoRunning, abortUnderWorker, abortUnderCallback,
          commitUnderWorker>>
r1v == <<pc1, section, cbKind, rounds, dwaits, r1Err>>
r2v == <<pc2, reqs, outcome, victim, replyErr>>
endv == <<deferred, interrupt, aborted, committed, abortUnderWorker, abortUnderCallback, commitUnderWorker>>

(* the steps a request runs server work in, holding the token *)
R1Running == pc1 \in {"open", "call", "end"}
R2Running == pc2 \in {"run", "rollback", "victimWait", "reply"}
WorkerRunning == pcw = "run"
(* the callback's SQL statement still runs, with its system operation open: in its read, or a first victim still
   inside lock_suspend_internal () *)
CallbackStmtOpen == pc2 = "victimWait" \/ (pc2 = "run" /\ outcome \in {"read", "victim"})

(* a transaction abort: log_abort () through xtran_server_abort (); its end clears the deferral
   (logtb_clear_tdes ()); ghosts record what still ran under it *)
DoAbort ==
  /\ aborted' = aborted + 1
  /\ deferred' = FALSE
  /\ abortUnderWorker' = (abortUnderWorker \/ WorkerRunning)
  /\ abortUnderCallback' = (abortUnderCallback \/ CallbackStmtOpen)

Init ==
  /\ token = "none" /\ pc1 = "begin" /\ pc2 = "idle" /\ pcw = "none" /\ section = FALSE /\ cbKind = "none"
  /\ clientCb = "none" /\ rounds = 0 /\ reqs = 0 /\ dwaits = 0
  /\ outcome = "none" /\ wVictim = FALSE /\ victim = FALSE /\ deferred = FALSE /\ interrupt = FALSE
  /\ aborted = 0 /\ committed = FALSE /\ replyErr = FALSE /\ r1Err = FALSE
  /\ twoRunning = FALSE /\ abortUnderWorker = FALSE /\ abortUnderCallback = FALSE /\ commitUnderWorker = FALSE

Own == IF Mutant = "no_token" THEN TRUE ELSE token = "none"
Take(r) == token' = IF Mutant = "no_token" THEN token ELSE r
Give == token' = IF Mutant = "no_token" THEN token ELSE "none"

(* ---- R1 ---- *)
(* net_server_request (): logtb_exec_begin () *)
R1Begin ==
  /\ pc1 = "begin" /\ Own /\ Take("R1") /\ pc1' = "open"
  /\ UNCHANGED <<section, cbKind, rounds, dwaits, r1Err, r2v, pcw, clientCb, wVictim, endv, twoRunning>>

(* R1 reads the rest of its own request from the client (css_receive_data_from_client_with_timeout ()): it gives
   the token up meanwhile, and the client, busy sending, sends no other request *)
R1DataYield ==
  /\ pc1 = "open" /\ dwaits < MaxDataWaits
  /\ Give /\ pc1' = "dwait" /\ dwaits' = dwaits + 1
  /\ UNCHANGED <<section, cbKind, rounds, r1Err, r2v, pcw, clientCb, wVictim, endv, twoRunning>>
R1DataResume ==
  /\ pc1 = "dwait" /\ Own /\ Take("R1")
  /\ pc1' = "open"
  /\ UNCHANGED <<section, cbKind, rounds, dwaits, r1Err, r2v, pcw, clientCb, wVictim, endv, twoRunning>>

(* worker_manager::try_reserve_workers (): lock_group_section_begin (), or a serial plan *)
R1Open(s) ==
  /\ pc1 = "open" /\ s \in Sections
  /\ section' = s /\ pcw' = IF s THEN "run" ELSE "none"
  /\ \E v \in WorkerVictim : wVictim' = (s /\ v)
  /\ pc1' = "call"
  /\ UNCHANGED <<token, cbKind, rounds, dwaits, r1Err, r2v, clientCb, endv, twoRunning>>

(* f () sends a callback: xs_callback_send () before a reply wait, or xs_callback_send_no_receive () *)
R1Call(k) ==
  /\ pc1 = "call" /\ rounds < MaxRounds /\ clientCb = "none" /\ pc2 = "idle" /\ k \in CallbackKinds
  /\ cbKind' = k /\ clientCb' = k /\ rounds' = rounds + 1 /\ reqs' = 0
  /\ pc1' = IF k = "reply" THEN "yield" ELSE "call"
  /\ UNCHANGED <<token, section, dwaits, r1Err, pc2, outcome, victim, replyErr, pcw, wVictim, endv, twoRunning>>

(* css_receive_data_from_client_with_timeout (): logtb_exec_yield () *)
R1Yield ==
  /\ pc1 = "yield"
  /\ IF Mutant = "no_yield" THEN UNCHANGED token ELSE Give
  /\ pc1' = "wait"
  /\ UNCHANGED <<section, cbKind, rounds, dwaits, r1Err, r2v, pcw, clientCb, wVictim, endv, twoRunning>>

(* the reply comes once the client has handled the callback; before the change an interrupt the victim set ended
   the wait too, unless the call was nested (CBRD-28180) *)
R1Reply ==
  /\ pc1 = "wait"
  /\ \/ clientCb = "none"
     \/ Mutant = "pre_change_callback_victim" /\ interrupt /\ ~Nested
  /\ \E caught \in BOOLEAN : r1Err' = (r1Err \/ (replyErr /\ ~caught) \/ interrupt)
  /\ pc1' = "resume"
  /\ UNCHANGED <<token, section, cbKind, rounds, dwaits, r2v, pcw, clientCb, wVictim, endv, twoRunning>>

(* logtb_exec_resume (); then the next row's call, or the end of the scan *)
R1Resume ==
  /\ pc1 = "resume" /\ (Mutant = "no_yield" \/ Own)
  /\ IF Mutant = "no_yield" THEN UNCHANGED token ELSE Take("R1")
  /\ pc1' = "call"
  /\ UNCHANGED <<section, cbKind, rounds, dwaits, r1Err, r2v, pcw, clientCb, wVictim, endv, twoRunning>>

(* the scan ends: release_workers () joins the workers, then lock_group_section_end () *)
R1Close ==
  /\ pc1 = "call" /\ pcw \in {"none", "done"}
  /\ section' = FALSE /\ pc1' = "end"
  /\ UNCHANGED <<token, cbKind, rounds, dwaits, r1Err, r2v, pcw, clientCb, wVictim, endv, twoRunning>>

(* the statement ends: executor::execute () fails on a deferred abort (logtb_fail_if_abort_deferred ()), and the
   error reply aborts (return_error_to_client (), need_to_abort_tran ()); then logtb_exec_end () *)
AbortAtR1End ==
  /\ r1Err \/ wVictim \/ (deferred /\ Mutant # "no_deferred_check")
  /\ victim \/ wVictim \/ deferred
  /\ aborted = 0
R1End ==
  /\ pc1 = "end"
  /\ IF AbortAtR1End THEN DoAbort ELSE UNCHANGED <<aborted, deferred, abortUnderWorker, abortUnderCallback>>
  /\ Give /\ pc1' = "done"
  /\ UNCHANGED <<section, cbKind, rounds, dwaits, r1Err, r2v, pcw, clientCb, wVictim, interrupt, committed,
                 commitUnderWorker, twoRunning>>

(* ---- the client: a request of T while it handles a callback, then its reply (or nothing) ---- *)
R2Send ==
  /\ pc2 = "idle" /\ clientCb # "none" /\ reqs < MaxReqs
  /\ pc2' = "begin" /\ reqs' = reqs + 1
  /\ UNCHANGED <<token, r1v, outcome, victim, replyErr, pcw, clientCb, wVictim, endv, twoRunning>>

(* the callback handled: the reply goes to R1, or nothing for a no-reply callback *)
ClientDone ==
  /\ clientCb # "none" /\ pc2 = "idle"
  /\ clientCb' = "none"
  /\ UNCHANGED <<token, r1v, r2v, pcw, wVictim, endv, twoRunning>>

(* net_server_request (): logtb_exec_begin () *)
R2Begin(o) ==
  /\ pc2 = "begin" /\ Own /\ Take("R2")
  /\ o \in IF clientCb = "reply" /\ aborted = 0 THEN Outcomes ELSE {"read"}
  /\ outcome' = o
  /\ pc2' = "run"
  /\ twoRunning' = (twoRunning \/ R1Running)
  /\ UNCHANGED <<r1v, reqs, victim, replyErr, pcw, clientCb, wVictim, endv>>

(* the request: xtran_server_commit (), xtran_server_abort (), or lock_suspend_internal () of a first victim *)
R2Run ==
  /\ pc2 = "run"
  /\ IF outcome = "read"
       THEN /\ pc2' = "reply" /\ UNCHANGED <<token, victim, replyErr, endv>>
     ELSE IF outcome = "commit"
       THEN /\ UNCHANGED <<token, victim>>
            /\ IF section /\ Mutant # "no_commit_refusal"
                 THEN /\ replyErr' = TRUE /\ pc2' = "reply" /\ UNCHANGED endv
               ELSE IF deferred
                 THEN /\ DoAbort /\ replyErr' = TRUE /\ pc2' = "reply"
                      /\ UNCHANGED <<interrupt, committed, commitUnderWorker>>
               ELSE /\ committed' = TRUE /\ commitUnderWorker' = (commitUnderWorker \/ WorkerRunning)
                    /\ pc2' = "reply"
                    /\ UNCHANGED <<replyErr, deferred, interrupt, aborted, abortUnderWorker, abortUnderCallback>>
     ELSE IF outcome = "rollback"
       THEN /\ UNCHANGED <<token, victim>>
            /\ IF section /\ Mutant # "no_defer_in_section"
                 THEN /\ deferred' = TRUE /\ interrupt' = TRUE /\ replyErr' = TRUE /\ pc2' = "reply"
                      /\ UNCHANGED <<aborted, committed, abortUnderWorker, abortUnderCallback, commitUnderWorker>>
               ELSE /\ pc2' = "rollback" /\ UNCHANGED <<replyErr, endv>>
     ELSE  \* "victim": its lock wait ends with LOCK_RESUMED_ABORTED, the first of T
       /\ victim' = TRUE /\ replyErr' = TRUE
       /\ IF Mutant = "pre_change_callback_victim"
            THEN /\ interrupt' = TRUE /\ pc2' = "victimWait" /\ Give
            ELSE /\ pc2' = "reply" /\ UNCHANGED <<interrupt, token>>
       /\ UNCHANGED <<deferred, aborted, committed, abortUnderWorker, abortUnderCallback, commitUnderWorker>>
  /\ UNCHANGED <<r1v, reqs, outcome, pcw, clientCb, wVictim, twoRunning>>

(* the ROLLBACK the PL issues with no section open undoes at once *)
R2Rollback ==
  /\ pc2 = "rollback"
  /\ DoAbort /\ replyErr' = TRUE /\ pc2' = "reply"
  /\ UNCHANGED <<token, r1v, reqs, outcome, victim, pcw, clientCb, wVictim, interrupt, committed,
                 commitUnderWorker, twoRunning>>

(* before the change: the first victim waits until no other request thread of T runs, then takes the token back *)
R2VictimWait ==
  /\ pc2 = "victimWait" /\ pc1 = "done" /\ Own /\ Take("R2")
  /\ pc2' = "reply"
  /\ UNCHANGED <<r1v, reqs, outcome, victim, replyErr, pcw, clientCb, wVictim, endv, twoRunning>>

(* the reply: need_to_abort_tran () on an error; a PL callback leaves a victim's abort to its caller
   (tran_server_unilaterally_abort_tran (), tran_defer_abort_to_pl_caller ()); then logtb_exec_end () *)
R2Reply ==
  /\ pc2 = "reply"
  /\ IF victim /\ aborted = 0 /\ ~deferred
       THEN IF Mutant = "pre_change_callback_victim"
              THEN DoAbort
              ELSE /\ deferred' = TRUE /\ UNCHANGED <<aborted, abortUnderWorker, abortUnderCallback>>
     ELSE IF Mutant = "double_abort" /\ outcome = "commit" /\ aborted = 1 /\ ~committed
       THEN DoAbort  \* return_error_to_client () aborting again what the commit aborted (commit 20)
       ELSE UNCHANGED <<deferred, aborted, abortUnderWorker, abortUnderCallback>>
  /\ Give /\ pc2' = "idle"
  /\ UNCHANGED <<r1v, reqs, outcome, victim, replyErr, pcw, clientCb, wVictim, interrupt, committed,
                 commitUnderWorker, twoRunning>>

(* ---- W: the pool threads of R1's section ---- *)
(* their tasks end; as the first thread of a victim a pool thread skips the sibling wait (thread_is_px_worker ()),
   and before the change it waited for R1, which joins it *)
WEnd ==
  /\ pcw = "run"
  /\ IF wVictim /\ Mutant = "pre_change_worker_victim" THEN pc1 = "done" ELSE TRUE
  /\ pcw' = "done"
  /\ UNCHANGED <<token, r1v, r2v, clientCb, wVictim, endv, twoRunning>>

AllDone == pc1 = "done" /\ pc2 = "idle" /\ clientCb = "none" /\ pcw \in {"none", "done"}
Terminated == AllDone /\ UNCHANGED vars

Next ==
  \/ R1Begin \/ R1DataYield \/ R1DataResume \/ (\E s \in Sections : R1Open(s)) \/ (\E k \in CallbackKinds : R1Call(k)) \/ R1Yield \/ R1Reply
  \/ R1Resume \/ R1Close \/ R1End
  \/ R2Send \/ ClientDone \/ (\E o \in Outcomes : R2Begin(o)) \/ R2Run \/ R2Rollback \/ R2VictimWait \/ R2Reply
  \/ WEnd \/ Terminated

Spec == Init /\ [][Next]_vars /\ WF_vars(Next /\ ~Terminated)

(* ---------------- properties ---------------- *)
(* E1: one request of T runs at a time *)
OneRunner == ~twoRunning /\ ~(R1Running /\ R2Running)
(* D1: no commit while the section's workers run *)
NoCommitUnderWorker == ~commitUnderWorker
(* D2: no abort while the section's workers run *)
NoAbortUnderWorker == ~abortUnderWorker
(* D3: no abort while the callback's statement is still open (log_abort () under its system operation) *)
NoAbortUnderCallback == ~abortUnderCallback
(* D4: an abort left to the caller or the opener is done once, and not lost (the client sends no further
   ROLLBACK or COMMIT once its statement's transaction is aborted: R2Begin) *)
AbortedOnce == aborted <= 1
DeferredAbortDone == AllDone => ~deferred
(* E2, D5: every request ends (no wait between the requests and the workers of T is left) *)
Ends == <>AllDone

PC1 == {"begin", "open", "dwait", "call", "yield", "wait", "resume", "end", "done"}
PC2 == {"idle", "begin", "run", "rollback", "victimWait", "reply"}
TypeOK ==
  /\ token \in {"none", "R1", "R2"} /\ pc1 \in PC1 /\ pc2 \in PC2 /\ pcw \in {"none", "run", "done"}
  /\ cbKind \in {"none", "reply", "noreply"} /\ clientCb \in {"none", "reply", "noreply"}
  /\ outcome \in {"none", "read", "commit", "rollback", "victim"}
  /\ rounds \in 0..MaxRounds /\ reqs \in 0..MaxReqs /\ dwaits \in 0..MaxDataWaits
  /\ section \in BOOLEAN /\ wVictim \in BOOLEAN /\ victim \in BOOLEAN /\ deferred \in BOOLEAN
  /\ interrupt \in BOOLEAN /\ committed \in BOOLEAN /\ replyErr \in BOOLEAN /\ r1Err \in BOOLEAN
  /\ twoRunning \in BOOLEAN /\ abortUnderWorker \in BOOLEAN /\ abortUnderCallback \in BOOLEAN
  /\ commitUnderWorker \in BOOLEAN /\ aborted \in 0..1

(* the correct variant's phases *)
Phases ==
  /\ pc1 \in {"begin", "open", "dwait"} => (pc2 = "idle" /\ clientCb = "none" /\ pcw = "none" /\ ~section /\ rounds = 0)
  /\ pc1 = "dwait" => token # "R1"
  /\ pc1 = "begin" => token # "R1"
  /\ pc1 \in {"open", "call", "end"} => token = "R1"
  /\ pc1 = "yield" => (token = "R1" /\ cbKind = "reply" /\ clientCb # "noreply" /\ pc2 \in {"idle", "begin"})
  /\ pc1 \in {"begin", "open", "dwait"} => (~victim /\ ~committed /\ aborted = 0 /\ ~deferred /\ ~replyErr
                                  /\ outcome = "none" /\ reqs = 0 /\ cbKind = "none" /\ ~r1Err /\ ~wVictim
                                  /\ ~interrupt /\ ~twoRunning /\ ~abortUnderWorker /\ ~abortUnderCallback
                                  /\ ~commitUnderWorker)
  /\ pc1 \in {"wait", "resume"} => (token # "R1" /\ cbKind = "reply")
  /\ pc1 = "resume" => clientCb = "none"
  /\ pc1 = "done" => token # "R1"
  /\ pc2 \in {"run", "rollback", "reply"} => token = "R2"
  /\ token = "R2" => pc2 \in {"run", "rollback", "reply"}
  /\ token = "R1" => pc1 \in {"open", "call", "yield", "end"}
  /\ pc2 # "victimWait"
  /\ pc2 # "idle" => clientCb # "none"
  /\ (pc2 \in {"run", "rollback", "reply"} /\ clientCb = "noreply") => outcome = "read"
  /\ pc2 \in {"run", "rollback", "reply"} => outcome # "none"
  /\ clientCb = "reply" => pc1 \in {"yield", "wait"}
  /\ pc2 = "rollback" => (outcome = "rollback" /\ ~section /\ aborted = 0)
  /\ (pc2 = "run" /\ outcome # "read") => aborted = 0
  /\ (pc2 = "reply" /\ outcome = "rollback") => (aborted = 1 \/ deferred)
  /\ (pc2 = "reply" /\ outcome = "commit") => (committed \/ replyErr)
  /\ pcw = "run" => (section /\ pc1 \in {"call", "yield", "wait", "resume"})
  /\ section => (pcw # "none" /\ pc1 \in {"call", "yield", "wait", "resume"})
  /\ pc1 \in {"end", "done"} => ~section
  /\ wVictim => pcw # "none"
  /\ committed => ~section
  /\ deferred => aborted = 0
  /\ (pc2 = "reply" /\ outcome = "victim") => (victim /\ replyErr)
  /\ (pc2 = "reply" /\ outcome = "rollback") => replyErr

IndInv ==
  /\ TypeOK
  /\ Phases
  /\ OneRunner
  /\ NoCommitUnderWorker
  /\ NoAbortUnderWorker
  /\ NoAbortUnderCallback
  /\ AbortedOnce

CInit ==
  /\ Mutant = "none" /\ Sections = {TRUE, FALSE} /\ Outcomes = {"read", "commit", "rollback", "victim"}
  /\ CallbackKinds = {"reply", "noreply"} /\ WorkerVictim = {TRUE, FALSE} /\ Nested \in BOOLEAN
  /\ MaxRounds \in Nat /\ MaxReqs \in Nat /\ MaxDataWaits \in Nat

NotDeferredAbortDone == ~(AllDone /\ aborted = 1 /\ victim)
NotCommitRefused == ~(outcome = "commit" /\ replyErr /\ ~committed /\ aborted = 0 /\ pc2 = "idle")
=============================================================================
