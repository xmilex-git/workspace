------------------------------ MODULE PxCancel ------------------------------
(* One cancel of a statement and the threads of its parallel sections (CBRD-29448).
   The opener runs a section with Workers; the worker Nest opens an inner section with the workers Inner.
   A look is logtb_is_interrupted_tdes () with clear = true. `intr` is tdes->interrupt, `kept` is
   lock_group::m_interrupted, `sections` is lock_group::m_sections. Mutant selects a known wrong variant. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Workers, Inner, Nest, Opener, User, Units, MaxCancel, Mutant
\* apalache-type: Workers Set(Str)
\* apalache-type: Inner Set(Str)
\* apalache-type: Nest Str
\* apalache-type: Opener Str
\* apalache-type: User Str
\* apalache-type: Units Int
\* apalache-type: MaxCancel Int
\* apalache-type: Mutant Str
\* apalache-type: intr Bool
\* apalache-type: kept Bool
\* apalache-type: sections Int
\* apalache-type: started Bool
\* apalache-type: innerOpen Bool
\* apalache-type: innerErr Str
\* apalache-type: left Str -> Int
\* apalache-type: res Str -> Str
\* apalache-type: ended Bool
\* apalache-type: jobs Bool
\* apalache-type: err Str
\* apalache-type: live Bool
\* apalache-type: cancels Int
\* apalache-type: ranOn Bool
\* apalache-type: lost Bool
\* apalache-type: stale Bool
\* apalache-type: fresh Bool
\* apalache-type: pc Str -> Str
ASSUME Assm == /\ Nest \in Workers
               /\ Mutant \in {"none", "first_clears", "never_clears", "always_clears", "clears_before_join",
                              "inner_clears", "clears_unanswered", "cancel_hides_error", "no_done_on_cancel",
                              "nested_clears", "mark_stays", "closes_first"}

(* --algorithm PxCancel
variables
  jobs \in BOOLEAN,                \* the outer section runs subquery jobs (run_jobs ()), else one scan
  intr = FALSE,
  kept = FALSE,
  sections = 0,
  started = FALSE,                \* the opener pushed the tasks of the outer section
  innerOpen = FALSE,              \* the nested opener pushed the tasks of the inner section
  innerErr = "none",              \* the first error of the inner section: the nested opener's
  left = [w \in Workers \cup Inner |-> Units],     \* looks still to come of the worker's page (a subquery per row)
  res = [w \in Workers \cup Inner |-> "run"],      \* run, ok, intr (ER_INTERRUPTED) or real (an error of its own)
  ended = FALSE,                  \* the opener ended the scan early (JOB_ENDED): LIMIT, EXISTS
  err = "none",                   \* the opener's error
  live = FALSE,                   \* ghost: a cancel came while the outer section was open and is not answered yet
  cancels = 0,
  ranOn = FALSE,                  \* ghost: a thread of an open section looked after the cancel and went on
  lost = FALSE,                   \* ghost: the statement went on after a cancel, with no error
  stale = FALSE,                  \* ghost: a cancel that ended the statement was found again after it
  fresh = FALSE;                  \* ghost: a cancel came after the last section closed

define
  All == Workers \cup Inner
  TypeOK == /\ jobs \in BOOLEAN /\ intr \in BOOLEAN /\ kept \in BOOLEAN /\ sections \in 0..2 /\ started \in BOOLEAN
            /\ innerOpen \in BOOLEAN /\ ended \in BOOLEAN /\ live \in BOOLEAN
            /\ left \in [All -> 0..Units]
            /\ res \in [All -> {"run", "ok", "intr", "real"}]
            /\ err \in {"none", "intr", "real"} /\ innerErr \in {"none", "intr", "real"}
            /\ cancels \in 0..MaxCancel /\ ranOn \in BOOLEAN /\ lost \in BOOLEAN /\ stale \in BOOLEAN
            /\ fresh \in BOOLEAN
  \* section_end () of release_workers (), its workers joined: does this close clear the interrupt?
  \* Only the last one, when a look found it, and with an error for the closing thread to report.
  Clears(failed) == /\ sections = 1 \/ Mutant = "inner_clears"
                    /\ kept \/ Mutant = "always_clears"
                    /\ failed \/ Mutant \in {"clears_unanswered", "always_clears"}
                    /\ Mutant # "never_clears"
  EveryLookStops == ~ranOn
  NoLostCancel == ~lost
  NoStaleCancel == ~stale
  RealErrorStays == pc[Opener] = "O_next" /\ (\E w \in Workers : res[w] = "real") /\ ~ended => err = "real"
  \* lock_group::abort_reason () refuses each lock request while kept holds: only while there is an interrupt
  NoRefusalWithoutInterrupt == kept => intr
  Finishes == <>(pc[Opener] = "Done")
  \* witnesses: each must be reachable
  NotAllStopped == ~(\A w \in All : res[w] = "intr")
  NotEarlyAnswered == ~(pc[Opener] = "Done" /\ ended /\ err = "intr")
  NotLateCancel == ~(pc[Opener] = "Done" /\ fresh /\ err = "intr" /\ \A w \in All : res[w] = "ok")
end define;

\* the look of a thread of an open section: seen is what it returns
macro section_look() begin
  if intr then
    if Mutant = "first_clears" then
      intr := FALSE;
    else
      kept := TRUE;
    end if;
    res[self] := "intr";
  else
    if live then ranOn := TRUE end if;
    left[self] := left[self] - 1;
    if left[self] = 0 then res[self] := "ok" end if;
  end if;
end macro;

\* the first error of the workers becomes the opener's, unless it ended the scan early
macro take_error() begin
  if ~ended then
    if (\E w \in Workers : res[w] = "real")
       /\ (Mutant = "cancel_hides_error" => \A w \in Workers : res[w] # "intr") then
      err := "real";
    elsif \E w \in Workers : res[w] = "intr" then
      err := "intr";
    end if;
  end if;
end macro;

fair process worker \in Workers \ {Nest}
begin
  W_start:
    await started;
  \* dead-ok: `intr' = FALSE` of `mutant-develop` only; `ranOn' = TRUE` is the ghost of C1's violation, dead because C1 holds
  W_look:
    while res[self] = "run" do
      either
        section_look ();
      or
        res[self] := "real";              \* an error of its own; only a job raises the interrupt for its siblings
        if jobs then intr := TRUE end if;
      end either;
    end while;
end process;

fair process nested = Nest
begin
  N_start:
    await started;
  N_open:
    sections := sections + 1;
    innerOpen := TRUE;
  N_join:
    await \A w \in Inner : res[w] # "run";
  \* task_manager::clear_interrupt () and run_jobs () step 6 below an outer section: an error of its own raised the
  \* interrupt and is answered here; a cancel is for the outer section too. A cancel that comes after the own error and
  \* before this step cannot be told from it, and goes with it (as on develop): live ends. The mark goes too
  \* (lock_group::clear_interrupt ()): the function may handle the error and go on, and the mark refuses its locks.
  N_clear:
    if innerErr = "real" then
      intr := FALSE;
      live := FALSE;
      if Mutant # "mark_stays" then kept := FALSE end if;
    elsif innerErr = "intr" /\ Mutant = "nested_clears" then
      intr := FALSE;
    end if;
  \* dead-ok: a nested close is never the last (the opener joins this thread first): `intr' = FALSE` is `mutant-inner-clears` only
  N_close:
    if Clears (innerErr # "none") then intr := FALSE end if;
    if sections = 1 then kept := FALSE end if;
    sections := sections - 1;
  \* execute_job_internal (): a job reports the error and raises the interrupt for its siblings; below a scan nobody does
  N_report:
    res[Nest] := IF innerErr = "none" THEN "ok" ELSE innerErr;
    if jobs /\ innerErr # "none" then intr := TRUE end if;
end process;

fair process inner \in Inner
begin
  I_start:
    await innerOpen;
  \* dead-ok: `intr' = FALSE` of `mutant-develop` only; `ranOn' = TRUE` is the ghost of C1's violation, dead because C1 holds
  I_look:
    while res[self] = "run" do
      either
        section_look ();
      or
        res[self] := "real";              \* task_manager::handle_error (): the error first, then the interrupt
        intr := TRUE;
      end either;
      if innerErr = "none" /\ res[self] \in {"intr", "real"} then innerErr := res[self] end if;
    end while;
end process;

fair process opener = Opener
begin
  O_open:
    sections := sections + 1;
    started := TRUE;
  O_wait:
    either
      skip;                               \* reads the result once every worker is done
    or
      await ~jobs;
      ended := TRUE;                      \* LIMIT, EXISTS: it has its rows
    end either;
  O_join:
    if Mutant # "clears_before_join" then
      await \A w \in Workers : res[w] # "run" /\ (Mutant = "no_done_on_cancel" => res[w] # "intr");
    end if;
  \* the opener takes the error of a worker into its own context (parallel_scan::manager::next (), the statistics scan)
  O_take:
    if Mutant # "closes_first" then take_error () end if;
  \* dead-ok: the opener's close is always the last (px_worker_manager.cpp release_workers () after wait_workers ()): no other branch for kept
  O_close:
    \* a worker found the interrupt of an inner error, and no look found a cancel that came after it: the end of the
    \* statement clears that one (qexec_execute_query ()), as one that comes after the close
    if err = "intr" /\ intr /\ ~kept then fresh := TRUE end if;
    if Clears (err # "none") \/ (jobs /\ \E w \in Workers : res[w] = "real") then
      intr := FALSE;                      \* the section's end, or run_jobs () step 6
    end if;
    if err # "none" then live := FALSE end if;     \* answered by the error
    if sections = 1 then kept := FALSE end if;
    sections := sections - 1;
    \* dead-ok: `mutant-closes-first` only: the statistics scan before the correction
    if Mutant = "closes_first" then take_error () end if;
  \* the opener's next look: the cleanup of a failed statement, or more rows of one that goes on
  \* dead-ok: `stale' = TRUE` and `lost' = TRUE`: the ghosts of the violations of C2 and C3; dead because both hold
  O_look:
    if intr then
      intr := FALSE;
      if err # "none" then
        if err = "intr" /\ ~fresh then stale := TRUE end if;
      else
        err := "intr";
      end if;
    elsif live /\ err = "none" then
      lost := TRUE;
    end if;
  O_next:
    skip;
end process;

\* KILL QUERY, killtran, the client's ^C: logtb_set_tran_index_interrupt (). No fairness: it may never come.
process user = User
begin
  U_cancel:
    while cancels < MaxCancel do
      either
        await sections > 0;
        intr := TRUE;
        live := TRUE;
        cancels := cancels + 1;
      or
        await pc[Opener] = "O_look";
        intr := TRUE;
        fresh := TRUE;
        cancels := cancels + 1;
      or
        await pc[Opener] = "Done";
        goto Done;
      end either;
    end while;
end process;
end algorithm; *)
\* BEGIN TRANSLATION
VARIABLES jobs, intr, kept, sections, started, innerOpen, innerErr, left, res, 
          ended, err, live, cancels, ranOn, lost, stale, fresh, pc

(* define statement *)
All == Workers \cup Inner
TypeOK == /\ jobs \in BOOLEAN /\ intr \in BOOLEAN /\ kept \in BOOLEAN /\ sections \in 0..2 /\ started \in BOOLEAN
          /\ innerOpen \in BOOLEAN /\ ended \in BOOLEAN /\ live \in BOOLEAN
          /\ left \in [All -> 0..Units]
          /\ res \in [All -> {"run", "ok", "intr", "real"}]
          /\ err \in {"none", "intr", "real"} /\ innerErr \in {"none", "intr", "real"}
          /\ cancels \in 0..MaxCancel /\ ranOn \in BOOLEAN /\ lost \in BOOLEAN /\ stale \in BOOLEAN
          /\ fresh \in BOOLEAN


Clears(failed) == /\ sections = 1 \/ Mutant = "inner_clears"
                  /\ kept \/ Mutant = "always_clears"
                  /\ failed \/ Mutant \in {"clears_unanswered", "always_clears"}
                  /\ Mutant # "never_clears"
EveryLookStops == ~ranOn
NoLostCancel == ~lost
NoStaleCancel == ~stale
RealErrorStays == pc[Opener] = "O_next" /\ (\E w \in Workers : res[w] = "real") /\ ~ended => err = "real"

NoRefusalWithoutInterrupt == kept => intr
Finishes == <>(pc[Opener] = "Done")

NotAllStopped == ~(\A w \in All : res[w] = "intr")
NotEarlyAnswered == ~(pc[Opener] = "Done" /\ ended /\ err = "intr")
NotLateCancel == ~(pc[Opener] = "Done" /\ fresh /\ err = "intr" /\ \A w \in All : res[w] = "ok")


vars == << jobs, intr, kept, sections, started, innerOpen, innerErr, left, 
           res, ended, err, live, cancels, ranOn, lost, stale, fresh, pc >>

ProcSet == (Workers \ {Nest}) \cup {Nest} \cup (Inner) \cup {Opener} \cup {User}

Init == (* Global variables *)
        /\ jobs \in BOOLEAN
        /\ intr = FALSE
        /\ kept = FALSE
        /\ sections = 0
        /\ started = FALSE
        /\ innerOpen = FALSE
        /\ innerErr = "none"
        /\ left = [w \in Workers \cup Inner |-> Units]
        /\ res = [w \in Workers \cup Inner |-> "run"]
        /\ ended = FALSE
        /\ err = "none"
        /\ live = FALSE
        /\ cancels = 0
        /\ ranOn = FALSE
        /\ lost = FALSE
        /\ stale = FALSE
        /\ fresh = FALSE
        /\ pc = [self \in ProcSet |-> CASE self \in Workers \ {Nest} -> "W_start"
                                        [] self = Nest -> "N_start"
                                        [] self \in Inner -> "I_start"
                                        [] self = Opener -> "O_open"
                                        [] self = User -> "U_cancel"]

W_start(self) == /\ pc[self] = "W_start"
                 /\ started
                 /\ pc' = [pc EXCEPT ![self] = "W_look"]
                 /\ UNCHANGED << jobs, intr, kept, sections, started, 
                                 innerOpen, innerErr, left, res, ended, err, 
                                 live, cancels, ranOn, lost, stale, fresh >>

W_look(self) == /\ pc[self] = "W_look"
                /\ IF res[self] = "run"
                      THEN /\ \/ /\ IF intr
                                       THEN /\ IF Mutant = "first_clears"
                                                  THEN /\ intr' = FALSE
                                                       /\ kept' = kept
                                                  ELSE /\ kept' = TRUE
                                                       /\ intr' = intr
                                            /\ res' = [res EXCEPT ![self] = "intr"]
                                            /\ UNCHANGED << left, ranOn >>
                                       ELSE /\ IF live
                                                  THEN /\ ranOn' = TRUE
                                                  ELSE /\ TRUE
                                                       /\ ranOn' = ranOn
                                            /\ left' = [left EXCEPT ![self] = left[self] - 1]
                                            /\ IF left'[self] = 0
                                                  THEN /\ res' = [res EXCEPT ![self] = "ok"]
                                                  ELSE /\ TRUE
                                                       /\ res' = res
                                            /\ UNCHANGED << intr, kept >>
                              \/ /\ res' = [res EXCEPT ![self] = "real"]
                                 /\ IF jobs
                                       THEN /\ intr' = TRUE
                                       ELSE /\ TRUE
                                            /\ intr' = intr
                                 /\ UNCHANGED <<kept, left, ranOn>>
                           /\ pc' = [pc EXCEPT ![self] = "W_look"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "Done"]
                           /\ UNCHANGED << intr, kept, left, res, ranOn >>
                /\ UNCHANGED << jobs, sections, started, innerOpen, innerErr, 
                                ended, err, live, cancels, lost, stale, fresh >>

worker(self) == W_start(self) \/ W_look(self)

N_start == /\ pc[Nest] = "N_start"
           /\ started
           /\ pc' = [pc EXCEPT ![Nest] = "N_open"]
           /\ UNCHANGED << jobs, intr, kept, sections, started, innerOpen, 
                           innerErr, left, res, ended, err, live, cancels, 
                           ranOn, lost, stale, fresh >>

N_open == /\ pc[Nest] = "N_open"
          /\ sections' = sections + 1
          /\ innerOpen' = TRUE
          /\ pc' = [pc EXCEPT ![Nest] = "N_join"]
          /\ UNCHANGED << jobs, intr, kept, started, innerErr, left, res, 
                          ended, err, live, cancels, ranOn, lost, stale, fresh >>

N_join == /\ pc[Nest] = "N_join"
          /\ \A w \in Inner : res[w] # "run"
          /\ pc' = [pc EXCEPT ![Nest] = "N_clear"]
          /\ UNCHANGED << jobs, intr, kept, sections, started, innerOpen, 
                          innerErr, left, res, ended, err, live, cancels, 
                          ranOn, lost, stale, fresh >>

N_clear == /\ pc[Nest] = "N_clear"
           /\ IF innerErr = "real"
                 THEN /\ intr' = FALSE
                      /\ live' = FALSE
                      /\ IF Mutant # "mark_stays"
                            THEN /\ kept' = FALSE
                            ELSE /\ TRUE
                                 /\ kept' = kept
                 ELSE /\ IF innerErr = "intr" /\ Mutant = "nested_clears"
                            THEN /\ intr' = FALSE
                            ELSE /\ TRUE
                                 /\ intr' = intr
                      /\ UNCHANGED << kept, live >>
           /\ pc' = [pc EXCEPT ![Nest] = "N_close"]
           /\ UNCHANGED << jobs, sections, started, innerOpen, innerErr, left, 
                           res, ended, err, cancels, ranOn, lost, stale, fresh >>

N_close == /\ pc[Nest] = "N_close"
           /\ IF Clears (innerErr # "none")
                 THEN /\ intr' = FALSE
                 ELSE /\ TRUE
                      /\ intr' = intr
           /\ IF sections = 1
                 THEN /\ kept' = FALSE
                 ELSE /\ TRUE
                      /\ kept' = kept
           /\ sections' = sections - 1
           /\ pc' = [pc EXCEPT ![Nest] = "N_report"]
           /\ UNCHANGED << jobs, started, innerOpen, innerErr, left, res, 
                           ended, err, live, cancels, ranOn, lost, stale, 
                           fresh >>

N_report == /\ pc[Nest] = "N_report"
            /\ res' = [res EXCEPT ![Nest] = IF innerErr = "none" THEN "ok" ELSE innerErr]
            /\ IF jobs /\ innerErr # "none"
                  THEN /\ intr' = TRUE
                  ELSE /\ TRUE
                       /\ intr' = intr
            /\ pc' = [pc EXCEPT ![Nest] = "Done"]
            /\ UNCHANGED << jobs, kept, sections, started, innerOpen, innerErr, 
                            left, ended, err, live, cancels, ranOn, lost, 
                            stale, fresh >>

nested == N_start \/ N_open \/ N_join \/ N_clear \/ N_close \/ N_report

I_start(self) == /\ pc[self] = "I_start"
                 /\ innerOpen
                 /\ pc' = [pc EXCEPT ![self] = "I_look"]
                 /\ UNCHANGED << jobs, intr, kept, sections, started, 
                                 innerOpen, innerErr, left, res, ended, err, 
                                 live, cancels, ranOn, lost, stale, fresh >>

I_look(self) == /\ pc[self] = "I_look"
                /\ IF res[self] = "run"
                      THEN /\ \/ /\ IF intr
                                       THEN /\ IF Mutant = "first_clears"
                                                  THEN /\ intr' = FALSE
                                                       /\ kept' = kept
                                                  ELSE /\ kept' = TRUE
                                                       /\ intr' = intr
                                            /\ res' = [res EXCEPT ![self] = "intr"]
                                            /\ UNCHANGED << left, ranOn >>
                                       ELSE /\ IF live
                                                  THEN /\ ranOn' = TRUE
                                                  ELSE /\ TRUE
                                                       /\ ranOn' = ranOn
                                            /\ left' = [left EXCEPT ![self] = left[self] - 1]
                                            /\ IF left'[self] = 0
                                                  THEN /\ res' = [res EXCEPT ![self] = "ok"]
                                                  ELSE /\ TRUE
                                                       /\ res' = res
                                            /\ UNCHANGED << intr, kept >>
                              \/ /\ res' = [res EXCEPT ![self] = "real"]
                                 /\ intr' = TRUE
                                 /\ UNCHANGED <<kept, left, ranOn>>
                           /\ IF innerErr = "none" /\ res'[self] \in {"intr", "real"}
                                 THEN /\ innerErr' = res'[self]
                                 ELSE /\ TRUE
                                      /\ UNCHANGED innerErr
                           /\ pc' = [pc EXCEPT ![self] = "I_look"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "Done"]
                           /\ UNCHANGED << intr, kept, innerErr, left, res, 
                                           ranOn >>
                /\ UNCHANGED << jobs, sections, started, innerOpen, ended, err, 
                                live, cancels, lost, stale, fresh >>

inner(self) == I_start(self) \/ I_look(self)

O_open == /\ pc[Opener] = "O_open"
          /\ sections' = sections + 1
          /\ started' = TRUE
          /\ pc' = [pc EXCEPT ![Opener] = "O_wait"]
          /\ UNCHANGED << jobs, intr, kept, innerOpen, innerErr, left, res, 
                          ended, err, live, cancels, ranOn, lost, stale, fresh >>

O_wait == /\ pc[Opener] = "O_wait"
          /\ \/ /\ TRUE
                /\ ended' = ended
             \/ /\ ~jobs
                /\ ended' = TRUE
          /\ pc' = [pc EXCEPT ![Opener] = "O_join"]
          /\ UNCHANGED << jobs, intr, kept, sections, started, innerOpen, 
                          innerErr, left, res, err, live, cancels, ranOn, lost, 
                          stale, fresh >>

O_join == /\ pc[Opener] = "O_join"
          /\ IF Mutant # "clears_before_join"
                THEN /\ \A w \in Workers : res[w] # "run" /\ (Mutant = "no_done_on_cancel" => res[w] # "intr")
                ELSE /\ TRUE
          /\ pc' = [pc EXCEPT ![Opener] = "O_take"]
          /\ UNCHANGED << jobs, intr, kept, sections, started, innerOpen, 
                          innerErr, left, res, ended, err, live, cancels, 
                          ranOn, lost, stale, fresh >>

O_take == /\ pc[Opener] = "O_take"
          /\ IF Mutant # "closes_first"
                THEN /\ IF ~ended
                           THEN /\ IF (\E w \in Workers : res[w] = "real")
                                      /\ (Mutant = "cancel_hides_error" => \A w \in Workers : res[w] # "intr")
                                      THEN /\ err' = "real"
                                      ELSE /\ IF \E w \in Workers : res[w] = "intr"
                                                 THEN /\ err' = "intr"
                                                 ELSE /\ TRUE
                                                      /\ err' = err
                           ELSE /\ TRUE
                                /\ err' = err
                ELSE /\ TRUE
                     /\ err' = err
          /\ pc' = [pc EXCEPT ![Opener] = "O_close"]
          /\ UNCHANGED << jobs, intr, kept, sections, started, innerOpen, 
                          innerErr, left, res, ended, live, cancels, ranOn, 
                          lost, stale, fresh >>

O_close == /\ pc[Opener] = "O_close"
           /\ IF err = "intr" /\ intr /\ ~kept
                 THEN /\ fresh' = TRUE
                 ELSE /\ TRUE
                      /\ fresh' = fresh
           /\ IF Clears (err # "none") \/ (jobs /\ \E w \in Workers : res[w] = "real")
                 THEN /\ intr' = FALSE
                 ELSE /\ TRUE
                      /\ intr' = intr
           /\ IF err # "none"
                 THEN /\ live' = FALSE
                 ELSE /\ TRUE
                      /\ live' = live
           /\ IF sections = 1
                 THEN /\ kept' = FALSE
                 ELSE /\ TRUE
                      /\ kept' = kept
           /\ sections' = sections - 1
           /\ IF Mutant = "closes_first"
                 THEN /\ IF ~ended
                            THEN /\ IF (\E w \in Workers : res[w] = "real")
                                       /\ (Mutant = "cancel_hides_error" => \A w \in Workers : res[w] # "intr")
                                       THEN /\ err' = "real"
                                       ELSE /\ IF \E w \in Workers : res[w] = "intr"
                                                  THEN /\ err' = "intr"
                                                  ELSE /\ TRUE
                                                       /\ err' = err
                            ELSE /\ TRUE
                                 /\ err' = err
                 ELSE /\ TRUE
                      /\ err' = err
           /\ pc' = [pc EXCEPT ![Opener] = "O_look"]
           /\ UNCHANGED << jobs, started, innerOpen, innerErr, left, res, 
                           ended, cancels, ranOn, lost, stale >>

O_look == /\ pc[Opener] = "O_look"
          /\ IF intr
                THEN /\ intr' = FALSE
                     /\ IF err # "none"
                           THEN /\ IF err = "intr" /\ ~fresh
                                      THEN /\ stale' = TRUE
                                      ELSE /\ TRUE
                                           /\ stale' = stale
                                /\ err' = err
                           ELSE /\ err' = "intr"
                                /\ stale' = stale
                     /\ lost' = lost
                ELSE /\ IF live /\ err = "none"
                           THEN /\ lost' = TRUE
                           ELSE /\ TRUE
                                /\ lost' = lost
                     /\ UNCHANGED << intr, err, stale >>
          /\ pc' = [pc EXCEPT ![Opener] = "O_next"]
          /\ UNCHANGED << jobs, kept, sections, started, innerOpen, innerErr, 
                          left, res, ended, live, cancels, ranOn, fresh >>

O_next == /\ pc[Opener] = "O_next"
          /\ TRUE
          /\ pc' = [pc EXCEPT ![Opener] = "Done"]
          /\ UNCHANGED << jobs, intr, kept, sections, started, innerOpen, 
                          innerErr, left, res, ended, err, live, cancels, 
                          ranOn, lost, stale, fresh >>

opener == O_open \/ O_wait \/ O_join \/ O_take \/ O_close \/ O_look
             \/ O_next

U_cancel == /\ pc[User] = "U_cancel"
            /\ IF cancels < MaxCancel
                  THEN /\ \/ /\ sections > 0
                             /\ intr' = TRUE
                             /\ live' = TRUE
                             /\ cancels' = cancels + 1
                             /\ pc' = [pc EXCEPT ![User] = "U_cancel"]
                             /\ fresh' = fresh
                          \/ /\ pc[Opener] = "O_look"
                             /\ intr' = TRUE
                             /\ fresh' = TRUE
                             /\ cancels' = cancels + 1
                             /\ pc' = [pc EXCEPT ![User] = "U_cancel"]
                             /\ live' = live
                          \/ /\ pc[Opener] = "Done"
                             /\ pc' = [pc EXCEPT ![User] = "Done"]
                             /\ UNCHANGED <<intr, live, cancels, fresh>>
                  ELSE /\ pc' = [pc EXCEPT ![User] = "Done"]
                       /\ UNCHANGED << intr, live, cancels, fresh >>
            /\ UNCHANGED << jobs, kept, sections, started, innerOpen, innerErr, 
                            left, res, ended, err, ranOn, lost, stale >>

user == U_cancel

(* Allow infinite stuttering to prevent deadlock on termination. *)
Terminating == /\ \A self \in ProcSet: pc[self] = "Done"
               /\ UNCHANGED vars

Next == nested \/ opener \/ user
           \/ (\E self \in Workers \ {Nest}: worker(self))
           \/ (\E self \in Inner: inner(self))
           \/ Terminating

Spec == /\ Init /\ [][Next]_vars
        /\ \A self \in Workers \ {Nest} : WF_vars(worker(self))
        /\ WF_vars(nested)
        /\ \A self \in Inner : WF_vars(inner(self))
        /\ WF_vars(opener)

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION

\* ---- the inductive invariant (step 6) ----
Open == pc[Opener] \in {"O_wait", "O_join", "O_take", "O_close"}
Closed == pc[Opener] \in {"O_look", "O_next", "Done"}
Taken == pc[Opener] = "O_close" \/ Closed
NestOpen == pc[Nest] \in {"N_join", "N_clear", "N_close"}
PcOK == /\ pc \in [ProcSet -> {"W_start", "W_look", "N_start", "N_open", "N_join", "N_clear", "N_close", "N_report", "I_start",
                              "I_look", "O_open", "O_wait", "O_join", "O_take", "O_close", "O_look", "O_next", "U_cancel", "Done"}]
        /\ \A w \in Workers \ {Nest} : pc[w] \in {"W_start", "W_look", "Done"}
        /\ pc[Nest] \in {"N_start", "N_open", "N_join", "N_clear", "N_close", "N_report", "Done"}
        /\ \A w \in Inner : pc[w] \in {"I_start", "I_look", "Done"}
        /\ pc[Opener] \in {"O_open", "O_wait", "O_join", "O_take", "O_close", "O_look", "O_next", "Done"}
        /\ pc[User] \in {"U_cancel", "Done"}
SectionsOK == sections = (IF Open THEN 1 ELSE 0) + (IF NestOpen THEN 1 ELSE 0)
StartedOK == /\ started <=> pc[Opener] # "O_open"
             /\ ~started => pc[Nest] = "N_start" /\ \A w \in Workers \ {Nest} : pc[w] = "W_start"
             /\ innerOpen <=> pc[Nest] \in {"N_join", "N_clear", "N_close", "N_report", "Done"}
             /\ ~innerOpen => \A w \in Inner : pc[w] = "I_start"
WorkersOK == /\ \A w \in All : pc[w] \in {"W_start", "I_start"} => res[w] = "run"
             /\ \A w \in All \ {Nest} : pc[w] = "Done" => res[w] # "run"
             /\ \A w \in All : res[w] = "run" => left[w] >= 1
             /\ res[Nest] = "run" <=> pc[Nest] # "Done"
             /\ pc[Nest] = "Done" => res[Nest] = (IF innerErr = "none" THEN "ok" ELSE innerErr)
             /\ innerErr = "none" <=> \A w \in Inner : res[w] \in {"run", "ok"}
             /\ innerErr # "none" => \E w \in Inner : res[w] = innerErr
JoinOK == /\ pc[Nest] \in {"N_clear", "N_close", "N_report", "Done"} => \A w \in Inner : res[w] # "run"
          /\ (pc[Opener] \in {"O_take", "O_close"} \/ Closed) => \A w \in Workers : res[w] # "run"
EndedOK == /\ jobs => ~ended
           /\ pc[Opener] \in {"O_open", "O_wait"} => ~ended
ErrOK == /\ ~(Taken) => err = "none"
         /\ pc[Opener] \in {"O_close", "O_look"} /\ ended => err = "none"
         /\ Taken /\ ~ended /\ (\E w \in Workers : res[w] = "real") => err = "real"
         /\ pc[Opener] \in {"O_close", "O_look"} /\ err = "none" /\ ~ended => \A w \in Workers : res[w] = "ok"
CancelOK == /\ live /\ (Open \/ pc[Opener] = "O_look") => intr
            /\ live => pc[Opener] # "O_open"
            /\ fresh => Closed
            /\ pc[Opener] = "O_look" /\ err = "intr" /\ intr => fresh
KeptOK == kept => Open
IndInv ==
  /\ TypeOK
  /\ PcOK
  /\ SectionsOK
  /\ StartedOK
  /\ WorkersOK
  /\ JoinOK
  /\ EndedOK
  /\ ErrOK
  /\ CancelOK
  /\ KeptOK
  /\ EveryLookStops
  /\ NoLostCancel
  /\ NoStaleCancel
  /\ RealErrorStays
  /\ NoRefusalWithoutInterrupt
CInit == /\ Workers = {"w1", "w2", "n"} /\ Inner = {"x1", "x2"} /\ Nest = "n" /\ Opener = "L" /\ User = "u"
         /\ Units = 2 /\ MaxCancel = 2 /\ Mutant = "none"
=============================================================================
