--------------------------- MODULE PxCloneSource ---------------------------
(* PR 8968 (CBRD-28602, CBRD-28655): the XASL a parallel worker clones.
   Main thread M runs one query: a cached XASL (entry qent, fixed by M's lookup in
   xqmgr_execute_query () until the query ends) or a one-shot XASL (unpack info I,
   freed at the end of qmgr_process_query ()). M pushes its workers
   (worker_manager::push_task () counts a task at push); each worker clones the plan in
   clone_xasl () and releases it in finalize (); M waits for the count to reach 0
   (wait_workers ()) before it frees I or unfixes qent.
   R recompiles the same SQL meanwhile (xcache_insert (): E1 marked to be recompiled,
   E2 inserted with E1's time_stored, E1 marked was-recompiled). D marks entries
   deleted (xcache_drop_all (), cleanup). M's partition pruning swaps the thread's
   unpack info pointer to P while it unpacks the partition expression
   (stx_map_stream_to_func_pred ()), restores it, then frees P's stream
   (partition_load_partition_predicate ()).
   Mutant re-enables the develop behavior or removes one guard of the change. *)
EXTENDS Naturals, Integers, FiniteSets

CONSTANTS Workers, MaxPrune, Mutant
ASSUME Assm == /\ MaxPrune \in Nat
               /\ Workers \cap {"M", "R", "D"} = {}
               /\ Mutant \in {"none", "lookup", "threadptr", "count_at_start", "no_join",
                              "null_before_join", "info_after_push", "no_unfix_on_err",
                              "entry_before_clone", "no_worker_fix", "lost_pop"}
\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: Workers Set(Str)
\* apalache-type: MaxPrune Int
\* apalache-type: Mutant Str
\* apalache-type: kind Str
\* apalache-type: alive Str -> Bool
\* apalache-type: fix Str -> Int
\* apalache-type: flag Str -> Str
\* apalache-type: qent Str
\* apalache-type: mainHolds Bool
\* apalache-type: qinfo Str
\* apalache-type: infoAlive Bool
\* apalache-type: mainPtr Str
\* apalache-type: savedPtr Str
\* apalache-type: pphase Str
\* apalache-type: pAlive Bool
\* apalache-type: pruneLeft Int
\* apalache-type: pushed Str -> Bool
\* apalache-type: started Str -> Bool
\* apalache-type: active Int
\* apalache-type: interrupted Bool
\* apalache-type: held Str -> Str
\* apalache-type: src Str -> Str
\* apalache-type: rHeld Set(Str)
\* apalache-type: dLeft Int
\* apalache-type: uaf Bool
\* apalache-type: nullDeref Bool
\* apalache-type: assertFail Bool
\* apalache-type: readInSwap Bool
\* apalache-type: mainDeleted Bool
\* apalache-type: pc Str -> Str

Ents == {"E1", "E2"}

(* --algorithm PxCloneSource
variables
  kind \in {"cached", "oneshot"},
  alive = [e \in Ents |-> e = "E1"],      \* in the hash and not freed; E2 appears at R's insert
  fix = [e \in Ents |-> 0],               \* the fix count bits of xasl_id.cache_flag
  flag = [e \in Ents |-> "none"],         \* none | tbr | recompiled | deleted
  qent = "none",                          \* QMGR_QUERY_ENTRY.xasl_ent
  mainHolds = FALSE,                      \* M holds its fix of qent
  qinfo = "none",                         \* QMGR_QUERY_ENTRY.xasl_unpack_info (the change)
  infoAlive = FALSE,                      \* the one-shot unpack info I is allocated
  mainPtr = "none",                       \* M's thread_p->xasl_unpack_info_ptr
  savedPtr = "none",                      \* unpack_info_p_orig of the swap
  pphase = "idle",                        \* idle | swapped | restored (one pruning unpack)
  pAlive = FALSE,                         \* the partition expression stream P is allocated
  pruneLeft = MaxPrune,
  pushed = [w \in Workers |-> FALSE],
  started = [w \in Workers |-> FALSE],
  active = 0,                             \* worker_manager::m_active_tasks
  interrupted = FALSE,
  held = [w \in Workers |-> "none"],      \* the entry a worker has fixed (m_xasl_cache_entry)
  src = [w \in Workers |-> "none"],       \* what the worker cloned: E1 | E2 | I | P | err
  rHeld = {},                             \* entries R has fixed
  dLeft = 2,
  uaf = FALSE,                            \* ghost: a freed entry, info or stream was read
  nullDeref = FALSE,                      \* ghost: a NULL unpack info was dereferenced
  assertFail = FALSE,                     \* ghost: an assert of the change fired
  readInSwap = FALSE,                     \* witness ghost: a one-shot worker read while M was swapped
  mainDeleted = FALSE;                    \* witness ghost: M's unfix deleted its entry

define
  Findable == {e \in Ents : alive[e] /\ flag[e] \in {"none", "tbr"}}
  Flagged(e) == flag[e] \in {"recompiled", "deleted"}
  WorkerLabels == {"W_start", "W_clone", "W_get", "W_run", "W_retire", "W_unfix", "W_pop", "Done"}
  MainLabels == {"M_begin", "M_setinfo", "M_open", "M_run", "M_late", "M_prejoin", "M_join",
                 "M_null", "M_free", "M_unfix", "Done"}
  AfterJoin == {"M_null", "M_free", "M_unfix", "Done"}

  TypeOK ==
    /\ kind \in {"cached", "oneshot"}
    /\ DOMAIN alive = Ents /\ \A e \in Ents : alive[e] \in BOOLEAN
    /\ DOMAIN fix = Ents /\ \A e \in Ents : fix[e] \in Int
    /\ DOMAIN flag = Ents /\ \A e \in Ents : flag[e] \in {"none", "tbr", "recompiled", "deleted"}
    /\ qent \in {"E1", "E2", "none"} /\ mainHolds \in BOOLEAN
    /\ qinfo \in {"none", "I"} /\ infoAlive \in BOOLEAN
    /\ mainPtr \in {"none", "I", "P"} /\ savedPtr \in {"none", "I", "P"}
    /\ pphase \in {"idle", "swapped", "restored"} /\ pAlive \in BOOLEAN
    /\ pruneLeft >= 0 /\ pruneLeft <= MaxPrune
    /\ DOMAIN pushed = Workers /\ \A w \in Workers : pushed[w] \in BOOLEAN
    /\ DOMAIN started = Workers /\ \A w \in Workers : started[w] \in BOOLEAN
    /\ active \in Int /\ interrupted \in BOOLEAN
    /\ DOMAIN held = Workers /\ \A w \in Workers : held[w] \in {"E1", "E2", "none"}
    /\ DOMAIN src = Workers /\ \A w \in Workers : src[w] \in {"E1", "E2", "none", "I", "P", "err"}
    /\ rHeld \subseteq Ents /\ dLeft \in {0, 1, 2}
    /\ uaf \in BOOLEAN /\ nullDeref \in BOOLEAN /\ assertFail \in BOOLEAN
    /\ readInSwap \in BOOLEAN /\ mainDeleted \in BOOLEAN

  \* C1 (CBRD-28655): a worker clones the plan its main thread executes.
  NoWrongPlan == \A w \in Workers : src[w] \in Ents => src[w] = qent
  \* C2 (CBRD-28602): a worker never unpacks a stream other than the query's.
  NoForeignStream == \A w \in Workers : src[w] # "P"
  \* C2, C3: nothing freed is read, no NULL unpack info is dereferenced.
  NoUseAfterFree == ~uaf
  NoNullDeref == ~nullDeref
  \* C6: the asserts of the change hold (xcache_clone_fixed_entry () fix count, manager::open () info).
  NoAssert == ~assertFail
  \* C4: every fix is held by exactly one holder; no unfix without its fix.
  FixBalance == \A e \in Ents :
                  fix[e] = (IF mainHolds /\ qent = e THEN 1 ELSE 0)
                           + Cardinality({w \in Workers : held[w] = e})
                           + (IF e \in rHeld THEN 1 ELSE 0)
  AliveWhileFixed == \A e \in Ents : fix[e] > 0 => alive[e]
  \* C5: when everyone is done nothing is left fixed, a flagged entry is gone, I is freed.
  AllDone == \A p \in {"M", "R", "D"} \cup Workers : pc[p] = "Done"
  NoLeakAtEnd == AllDone => /\ \A e \in Ents : fix[e] = 0 /\ (Flagged(e) => ~alive[e])
                            /\ ~infoAlive
  \* C8 (PR text): M frees I and unfixes qent only after every pushed worker ended.
  MainUnfixLast == pc["M"] \in AfterJoin => \A w \in Workers : pushed[w] => pc[w] = "Done"
  \* C7: the query ends.
  MainFinishes == <>(pc["M"] = "Done")

  \* Witnesses (each must be reachable; its cfg expects the violation).
  NotRecompiledDuringClone == ~(\E w \in Workers : src[w] = qent /\ qent \in Ents /\ flag[qent] = "recompiled")
  NotDeletedDuringClone == ~(\E w \in Workers : src[w] = qent /\ qent \in Ents /\ flag[qent] = "deleted")
  NotReadInSwap == ~readInSwap
  NotMainDeleted == ~mainDeleted
  NotCloneErr == ~(\E w \in Workers : src[w] = "err")
end define;

\* xcache_unfix (): the last unfix of a flagged entry deletes it
macro Unfix(e) begin
  if ~alive[e] then
    uaf := TRUE;
  elsif fix[e] = 1 /\ Flagged(e) then
    alive[e] := FALSE;
  end if;
  fix[e] := fix[e] - 1;
end macro;

fair process main = "M"
begin
  M_begin:
    \* xqmgr_execute_query (): xcache_find_xasl_id_for_execute () fixes the entry;
    \* xqmgr_prepare_and_execute_query (): qmgr_process_query () unpacks the stream
    if kind = "cached" then
      if Findable # {} then
        with e \in Findable do
          fix[e] := fix[e] + 1 || qent := e || mainHolds := TRUE;
        end with;
      else
        goto Done;
      end if;
    else
      infoAlive := TRUE;
    end if;
  M_setinfo:
    \* qmgr_process_query (): set_xasl_unpack_info_ptr (), query_p->xasl_unpack_info
    if kind = "oneshot" then
      mainPtr := "I";
      if Mutant # "info_after_push" then qinfo := "I" end if;
    else
      mainPtr := "none";
    end if;
  M_open:
    \* manager::open (): a one-shot query's workers need the query's unpack info
    if kind = "oneshot" /\ qinfo = "none" then assertFail := TRUE end if;
  M_run:
    while TRUE do
      either
        \* manager::start_tasks () -> worker_manager::push_task ()
        await ~interrupted;
        with w \in {x \in Workers : ~pushed[x]} do
          pushed[w] := TRUE || active := active + 1;
        end with;
      or
        \* stx_map_stream_to_func_pred (): stx_init_xasl_unpack_info () swaps the pointer
        \* only a one-shot query's workers read the thread pointer (develop); a cached one's never do
        await kind = "oneshot" /\ pphase = "idle" /\ pruneLeft > 0;
        savedPtr := mainPtr || mainPtr := "P" || pAlive := TRUE || pphase := "swapped"
          || pruneLeft := pruneLeft - 1;
      or
        \* stx_map_stream_to_func_pred (): set_xasl_unpack_info_ptr (unpack_info_p_orig)
        await pphase = "swapped";
        mainPtr := savedPtr || pphase := "restored";
      or
        \* partition_load_partition_predicate (): pr_clear_value () frees the stream
        await pphase = "restored";
        pAlive := FALSE || pphase := "idle";
      or
        \* query interrupted or failed: no more tasks are pushed
        await ~interrupted;
        interrupted := TRUE;
      or
        await ((\A x \in Workers : pushed[x]) \/ interrupted) /\ pphase = "idle";
        goto M_late;
      end either;
    end while;
  M_late:
    if Mutant = "info_after_push" /\ kind = "oneshot" then qinfo := "I" end if;
  M_prejoin:
    if Mutant = "null_before_join" /\ kind = "oneshot" then qinfo := "none" end if;
  M_join:
    \* worker_manager::release_workers () -> wait_workers ()
    if Mutant = "count_at_start" then
      await \A w \in Workers : started[w] => pc[w] = "Done";
    elsif Mutant # "no_join" then
      await active = 0;
    end if;
  M_null:
    if kind = "oneshot" then qinfo := "none" end if;
  M_free:
    if kind = "oneshot" then infoAlive := FALSE end if;
  M_unfix:
    \* xqmgr_execute_query () end: xcache_retire_clone (), xcache_unfix ()
    if kind = "cached" then
      with e = qent do
        if ~alive[e] then
          uaf := TRUE;
        elsif fix[e] = 1 /\ Flagged(e) then
          alive[e] := FALSE || mainDeleted := TRUE;
        end if;
        fix[e] := fix[e] - 1 || mainHolds := FALSE;
      end with;
    end if;
end process;

fair process worker \in Workers
begin
  W_start:
    await pushed[self] \/ pc["M"] = "Done";
    if ~pushed[self] then
      goto Done;
    else
      started[self] := TRUE;
    end if;
  W_clone:
    if kind = "cached" then
      if Mutant = "lookup" then
        \* develop: xcache_find_xasl_id_for_execute () by the query's XASL_ID
        if Findable # {} then
          with e \in Findable do
            fix[e] := fix[e] + 1 || held[self] := e || src[self] := e;
          end with;
        else
          src[self] := "err";
        end if;
      elsif Mutant = "no_worker_fix" then
        if ~alive[qent] then uaf := TRUE end if;
        held[self] := qent || src[self] := qent;
      else
        \* xcache_clone_fixed_entry (): CAS on the cache flag of the main thread's entry
        if ~alive[qent] then uaf := TRUE end if;
        if fix[qent] = 0 then assertFail := TRUE end if;
        fix[qent] := fix[qent] + 1 || held[self] := qent;
      end if;
    else
      if Mutant = "threadptr" then
        \* develop: main_thread_p->xasl_unpack_info_ptr
        if mainPtr = "none" then
          nullDeref := TRUE;
        elsif mainPtr = "P" then
          src[self] := "P";
          if ~pAlive then uaf := TRUE end if;
        else
          src[self] := "I";
          if ~infoAlive then uaf := TRUE end if;
        end if;
      else
        \* task::clone_xasl (): m_query_entry->xasl_unpack_info
        if qinfo = "none" then
          nullDeref := TRUE;
        else
          src[self] := "I";
          if ~infoAlive then uaf := TRUE end if;
          if mainPtr = "P" then readInSwap := TRUE end if;
        end if;
      end if;
    end if;
  W_get:
    \* xcache_get_clone () (a cached clone or the entry's stream), or the end of the unpack
    if kind = "cached" /\ Mutant \notin {"lookup", "no_worker_fix"} then
      either
        if ~alive[qent] then uaf := TRUE end if;
        src[self] := qent;
      or
        \* the clone failed: xcache_clone_fixed_entry () unfixes before it returns
        src[self] := "err";
        if Mutant = "no_unfix_on_err" then
          held[self] := "none";
        elsif Mutant = "entry_before_clone" then
          Unfix(qent);
        else
          Unfix(qent);
          held[self] := "none";
        end if;
      end either;
    elsif kind = "oneshot" /\ src[self] = "I" then
      either skip; or src[self] := "err"; end either;
    end if;
  W_run:
    \* the scan reads its clone
    if src[self] \in Ents then
      if ~alive[src[self]] then uaf := TRUE end if;
    end if;
  W_retire:
    \* finalize (): xcache_retire_clone () reads the entry under its clones mutex
    if held[self] # "none" then
      if ~alive[held[self]] then uaf := TRUE end if;
    end if;
  W_unfix:
    \* finalize (): xcache_unfix ()
    if held[self] # "none" then
      with e = held[self] do
        if ~alive[e] then
          uaf := TRUE;
        elsif fix[e] = 1 /\ Flagged(e) then
          alive[e] := FALSE;
        end if;
        fix[e] := fix[e] - 1 || held[self] := "none";
      end with;
    end if;
  W_pop:
    \* task::retire () -> worker_manager::pop_task ()
    if Mutant = "lost_pop" /\ src[self] = "err" then
      skip;
    else
      active := active - 1;
    end if;
end process;

process recompiler = "R"
begin
  R_look:
    \* the session's PREPARE looks the statement up first (xqmgr_prepare_query () -> xcache_find_sha1 ())
    either
      await kind = "cached" /\ "E1" \in Findable /\ flag["E1"] = "none";
      fix["E1"] := fix["E1"] + 1 || rHeld := {"E1"};
    or
      goto R_find;
    end either;
  R_lookun:
    Unfix("E1");
    rHeld := {};
  R_find:
    \* xcache_insert (): insert_given () finds E1 and fixes it (xcache_compare_key ())
    either
      await kind = "cached" /\ "E1" \in Findable /\ flag["E1"] = "none";
      fix["E1"] := fix["E1"] + 1 || rHeld := {"E1"};
    or
      goto Done;
    end either;
  R_tbr:
    \* CAS: XCACHE_ENTRY_TO_BE_RECOMPILED
    flag["E1"] := "tbr";
  R_insert:
    \* insert_given () inserts E2 with fix count 1 and E1's time_stored
    alive["E2"] := TRUE || fix["E2"] := 1 || rHeld := rHeld \cup {"E2"};
  R_rec:
    \* CAS: XCACHE_ENTRY_WAS_RECOMPILED, keeping the fix count
    flag["E1"] := "recompiled";
  R_unfix1:
    Unfix("E1");
    rHeld := rHeld \ {"E1"};
  R_unfix2:
    Unfix("E2");
    rHeld := {};
  R_exec:
    \* the session's EXECUTE runs E2 (xqmgr_execute_query ())
    either
      await "E2" \in Findable;
      fix["E2"] := fix["E2"] + 1 || rHeld := {"E2"};
    or
      goto Done;
    end either;
  R_exun:
    Unfix("E2");
    rHeld := {};
end process;

process deleter = "D"
begin
  D_loop:
    while dLeft > 0 do
      either
        \* xcache_entry_mark_deleted (): an entry nobody fixes goes at once
        \* not E1 between R's find and its to-be-recompiled CAS: xcache_insert () asserts on a mark there (develop)
        \* only a cached query's workers fix entries; a one-shot one's never read the cache
        with e \in {x \in Ents : kind = "cached" /\ alive[x] /\ flag[x] \in {"none", "recompiled"} /\ ~(x = "E1" /\ pc["R"] = "R_tbr")} do
          if fix[e] = 0 then alive[e] := FALSE else flag[e] := "deleted" end if;
        end with;
        dLeft := dLeft - 1;
      or
        dLeft := 0;
      end either;
    end while;
end process;
end algorithm; *)
\* BEGIN TRANSLATION
VARIABLES kind, alive, fix, flag, qent, mainHolds, qinfo, infoAlive, mainPtr, 
          savedPtr, pphase, pAlive, pruneLeft, pushed, started, active, 
          interrupted, held, src, rHeld, dLeft, uaf, nullDeref, assertFail, 
          readInSwap, mainDeleted, pc

(* define statement *)
Findable == {e \in Ents : alive[e] /\ flag[e] \in {"none", "tbr"}}
Flagged(e) == flag[e] \in {"recompiled", "deleted"}
WorkerLabels == {"W_start", "W_clone", "W_get", "W_run", "W_retire", "W_unfix", "W_pop", "Done"}
MainLabels == {"M_begin", "M_setinfo", "M_open", "M_run", "M_late", "M_prejoin", "M_join",
               "M_null", "M_free", "M_unfix", "Done"}
AfterJoin == {"M_null", "M_free", "M_unfix", "Done"}

TypeOK ==
  /\ kind \in {"cached", "oneshot"}
  /\ DOMAIN alive = Ents /\ \A e \in Ents : alive[e] \in BOOLEAN
  /\ DOMAIN fix = Ents /\ \A e \in Ents : fix[e] \in Int
  /\ DOMAIN flag = Ents /\ \A e \in Ents : flag[e] \in {"none", "tbr", "recompiled", "deleted"}
  /\ qent \in {"E1", "E2", "none"} /\ mainHolds \in BOOLEAN
  /\ qinfo \in {"none", "I"} /\ infoAlive \in BOOLEAN
  /\ mainPtr \in {"none", "I", "P"} /\ savedPtr \in {"none", "I", "P"}
  /\ pphase \in {"idle", "swapped", "restored"} /\ pAlive \in BOOLEAN
  /\ pruneLeft >= 0 /\ pruneLeft <= MaxPrune
  /\ DOMAIN pushed = Workers /\ \A w \in Workers : pushed[w] \in BOOLEAN
  /\ DOMAIN started = Workers /\ \A w \in Workers : started[w] \in BOOLEAN
  /\ active \in Int /\ interrupted \in BOOLEAN
  /\ DOMAIN held = Workers /\ \A w \in Workers : held[w] \in {"E1", "E2", "none"}
  /\ DOMAIN src = Workers /\ \A w \in Workers : src[w] \in {"E1", "E2", "none", "I", "P", "err"}
  /\ rHeld \subseteq Ents /\ dLeft \in {0, 1, 2}
  /\ uaf \in BOOLEAN /\ nullDeref \in BOOLEAN /\ assertFail \in BOOLEAN
  /\ readInSwap \in BOOLEAN /\ mainDeleted \in BOOLEAN


NoWrongPlan == \A w \in Workers : src[w] \in Ents => src[w] = qent

NoForeignStream == \A w \in Workers : src[w] # "P"

NoUseAfterFree == ~uaf
NoNullDeref == ~nullDeref

NoAssert == ~assertFail

FixBalance == \A e \in Ents :
                fix[e] = (IF mainHolds /\ qent = e THEN 1 ELSE 0)
                         + Cardinality({w \in Workers : held[w] = e})
                         + (IF e \in rHeld THEN 1 ELSE 0)
AliveWhileFixed == \A e \in Ents : fix[e] > 0 => alive[e]

AllDone == \A p \in {"M", "R", "D"} \cup Workers : pc[p] = "Done"
NoLeakAtEnd == AllDone => /\ \A e \in Ents : fix[e] = 0 /\ (Flagged(e) => ~alive[e])
                          /\ ~infoAlive

MainUnfixLast == pc["M"] \in AfterJoin => \A w \in Workers : pushed[w] => pc[w] = "Done"

MainFinishes == <>(pc["M"] = "Done")


NotRecompiledDuringClone == ~(\E w \in Workers : src[w] = qent /\ qent \in Ents /\ flag[qent] = "recompiled")
NotDeletedDuringClone == ~(\E w \in Workers : src[w] = qent /\ qent \in Ents /\ flag[qent] = "deleted")
NotReadInSwap == ~readInSwap
NotMainDeleted == ~mainDeleted
NotCloneErr == ~(\E w \in Workers : src[w] = "err")


vars == << kind, alive, fix, flag, qent, mainHolds, qinfo, infoAlive, mainPtr, 
           savedPtr, pphase, pAlive, pruneLeft, pushed, started, active, 
           interrupted, held, src, rHeld, dLeft, uaf, nullDeref, assertFail, 
           readInSwap, mainDeleted, pc >>

ProcSet == {"M"} \cup (Workers) \cup {"R"} \cup {"D"}

Init == (* Global variables *)
        /\ kind \in {"cached", "oneshot"}
        /\ alive = [e \in Ents |-> e = "E1"]
        /\ fix = [e \in Ents |-> 0]
        /\ flag = [e \in Ents |-> "none"]
        /\ qent = "none"
        /\ mainHolds = FALSE
        /\ qinfo = "none"
        /\ infoAlive = FALSE
        /\ mainPtr = "none"
        /\ savedPtr = "none"
        /\ pphase = "idle"
        /\ pAlive = FALSE
        /\ pruneLeft = MaxPrune
        /\ pushed = [w \in Workers |-> FALSE]
        /\ started = [w \in Workers |-> FALSE]
        /\ active = 0
        /\ interrupted = FALSE
        /\ held = [w \in Workers |-> "none"]
        /\ src = [w \in Workers |-> "none"]
        /\ rHeld = {}
        /\ dLeft = 2
        /\ uaf = FALSE
        /\ nullDeref = FALSE
        /\ assertFail = FALSE
        /\ readInSwap = FALSE
        /\ mainDeleted = FALSE
        /\ pc = [self \in ProcSet |-> CASE self = "M" -> "M_begin"
                                        [] self \in Workers -> "W_start"
                                        [] self = "R" -> "R_look"
                                        [] self = "D" -> "D_loop"]

M_begin == /\ pc["M"] = "M_begin"
           /\ IF kind = "cached"
                 THEN /\ IF Findable # {}
                            THEN /\ \E e \in Findable:
                                      /\ fix' = [fix EXCEPT ![e] = fix[e] + 1]
                                      /\ mainHolds' = TRUE
                                      /\ qent' = e
                                 /\ pc' = [pc EXCEPT !["M"] = "M_setinfo"]
                            ELSE /\ pc' = [pc EXCEPT !["M"] = "Done"]
                                 /\ UNCHANGED << fix, qent, mainHolds >>
                      /\ UNCHANGED infoAlive
                 ELSE /\ infoAlive' = TRUE
                      /\ pc' = [pc EXCEPT !["M"] = "M_setinfo"]
                      /\ UNCHANGED << fix, qent, mainHolds >>
           /\ UNCHANGED << kind, alive, flag, qinfo, mainPtr, savedPtr, pphase, 
                           pAlive, pruneLeft, pushed, started, active, 
                           interrupted, held, src, rHeld, dLeft, uaf, 
                           nullDeref, assertFail, readInSwap, mainDeleted >>

M_setinfo == /\ pc["M"] = "M_setinfo"
             /\ IF kind = "oneshot"
                   THEN /\ mainPtr' = "I"
                        /\ IF Mutant # "info_after_push"
                              THEN /\ qinfo' = "I"
                              ELSE /\ TRUE
                                   /\ qinfo' = qinfo
                   ELSE /\ mainPtr' = "none"
                        /\ qinfo' = qinfo
             /\ pc' = [pc EXCEPT !["M"] = "M_open"]
             /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, 
                             infoAlive, savedPtr, pphase, pAlive, pruneLeft, 
                             pushed, started, active, interrupted, held, src, 
                             rHeld, dLeft, uaf, nullDeref, assertFail, 
                             readInSwap, mainDeleted >>

M_open == /\ pc["M"] = "M_open"
          /\ IF kind = "oneshot" /\ qinfo = "none"
                THEN /\ assertFail' = TRUE
                ELSE /\ TRUE
                     /\ UNCHANGED assertFail
          /\ pc' = [pc EXCEPT !["M"] = "M_run"]
          /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, qinfo, 
                          infoAlive, mainPtr, savedPtr, pphase, pAlive, 
                          pruneLeft, pushed, started, active, interrupted, 
                          held, src, rHeld, dLeft, uaf, nullDeref, readInSwap, 
                          mainDeleted >>

M_run == /\ pc["M"] = "M_run"
         /\ \/ /\ ~interrupted
               /\ \E w \in {x \in Workers : ~pushed[x]}:
                    /\ active' = active + 1
                    /\ pushed' = [pushed EXCEPT ![w] = TRUE]
               /\ pc' = [pc EXCEPT !["M"] = "M_run"]
               /\ UNCHANGED <<mainPtr, savedPtr, pphase, pAlive, pruneLeft, interrupted>>
            \/ /\ kind = "oneshot" /\ pphase = "idle" /\ pruneLeft > 0
               /\ /\ mainPtr' = "P"
                  /\ pAlive' = TRUE
                  /\ pphase' = "swapped"
                  /\ pruneLeft' = pruneLeft - 1
                  /\ savedPtr' = mainPtr
               /\ pc' = [pc EXCEPT !["M"] = "M_run"]
               /\ UNCHANGED <<pushed, active, interrupted>>
            \/ /\ pphase = "swapped"
               /\ /\ mainPtr' = savedPtr
                  /\ pphase' = "restored"
               /\ pc' = [pc EXCEPT !["M"] = "M_run"]
               /\ UNCHANGED <<savedPtr, pAlive, pruneLeft, pushed, active, interrupted>>
            \/ /\ pphase = "restored"
               /\ /\ pAlive' = FALSE
                  /\ pphase' = "idle"
               /\ pc' = [pc EXCEPT !["M"] = "M_run"]
               /\ UNCHANGED <<mainPtr, savedPtr, pruneLeft, pushed, active, interrupted>>
            \/ /\ ~interrupted
               /\ interrupted' = TRUE
               /\ pc' = [pc EXCEPT !["M"] = "M_run"]
               /\ UNCHANGED <<mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, active>>
            \/ /\ ((\A x \in Workers : pushed[x]) \/ interrupted) /\ pphase = "idle"
               /\ pc' = [pc EXCEPT !["M"] = "M_late"]
               /\ UNCHANGED <<mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, active, interrupted>>
         /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, qinfo, 
                         infoAlive, started, held, src, rHeld, dLeft, uaf, 
                         nullDeref, assertFail, readInSwap, mainDeleted >>

M_late == /\ pc["M"] = "M_late"
          /\ IF Mutant = "info_after_push" /\ kind = "oneshot"
                THEN /\ qinfo' = "I"
                ELSE /\ TRUE
                     /\ qinfo' = qinfo
          /\ pc' = [pc EXCEPT !["M"] = "M_prejoin"]
          /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, infoAlive, 
                          mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                          started, active, interrupted, held, src, rHeld, 
                          dLeft, uaf, nullDeref, assertFail, readInSwap, 
                          mainDeleted >>

M_prejoin == /\ pc["M"] = "M_prejoin"
             /\ IF Mutant = "null_before_join" /\ kind = "oneshot"
                   THEN /\ qinfo' = "none"
                   ELSE /\ TRUE
                        /\ qinfo' = qinfo
             /\ pc' = [pc EXCEPT !["M"] = "M_join"]
             /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, 
                             infoAlive, mainPtr, savedPtr, pphase, pAlive, 
                             pruneLeft, pushed, started, active, interrupted, 
                             held, src, rHeld, dLeft, uaf, nullDeref, 
                             assertFail, readInSwap, mainDeleted >>

M_join == /\ pc["M"] = "M_join"
          /\ IF Mutant = "count_at_start"
                THEN /\ \A w \in Workers : started[w] => pc[w] = "Done"
                ELSE /\ IF Mutant # "no_join"
                           THEN /\ active = 0
                           ELSE /\ TRUE
          /\ pc' = [pc EXCEPT !["M"] = "M_null"]
          /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, qinfo, 
                          infoAlive, mainPtr, savedPtr, pphase, pAlive, 
                          pruneLeft, pushed, started, active, interrupted, 
                          held, src, rHeld, dLeft, uaf, nullDeref, assertFail, 
                          readInSwap, mainDeleted >>

M_null == /\ pc["M"] = "M_null"
          /\ IF kind = "oneshot"
                THEN /\ qinfo' = "none"
                ELSE /\ TRUE
                     /\ qinfo' = qinfo
          /\ pc' = [pc EXCEPT !["M"] = "M_free"]
          /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, infoAlive, 
                          mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                          started, active, interrupted, held, src, rHeld, 
                          dLeft, uaf, nullDeref, assertFail, readInSwap, 
                          mainDeleted >>

M_free == /\ pc["M"] = "M_free"
          /\ IF kind = "oneshot"
                THEN /\ infoAlive' = FALSE
                ELSE /\ TRUE
                     /\ UNCHANGED infoAlive
          /\ pc' = [pc EXCEPT !["M"] = "M_unfix"]
          /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, qinfo, 
                          mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                          started, active, interrupted, held, src, rHeld, 
                          dLeft, uaf, nullDeref, assertFail, readInSwap, 
                          mainDeleted >>

M_unfix == /\ pc["M"] = "M_unfix"
           /\ IF kind = "cached"
                 THEN /\ LET e == qent IN
                           /\ IF ~alive[e]
                                 THEN /\ uaf' = TRUE
                                      /\ UNCHANGED << alive, mainDeleted >>
                                 ELSE /\ IF fix[e] = 1 /\ Flagged(e)
                                            THEN /\ /\ alive' = [alive EXCEPT ![e] = FALSE]
                                                    /\ mainDeleted' = TRUE
                                            ELSE /\ TRUE
                                                 /\ UNCHANGED << alive, 
                                                                 mainDeleted >>
                                      /\ uaf' = uaf
                           /\ /\ fix' = [fix EXCEPT ![e] = fix[e] - 1]
                              /\ mainHolds' = FALSE
                 ELSE /\ TRUE
                      /\ UNCHANGED << alive, fix, mainHolds, uaf, mainDeleted >>
           /\ pc' = [pc EXCEPT !["M"] = "Done"]
           /\ UNCHANGED << kind, flag, qent, qinfo, infoAlive, mainPtr, 
                           savedPtr, pphase, pAlive, pruneLeft, pushed, 
                           started, active, interrupted, held, src, rHeld, 
                           dLeft, nullDeref, assertFail, readInSwap >>

main == M_begin \/ M_setinfo \/ M_open \/ M_run \/ M_late \/ M_prejoin
           \/ M_join \/ M_null \/ M_free \/ M_unfix

W_start(self) == /\ pc[self] = "W_start"
                 /\ pushed[self] \/ pc["M"] = "Done"
                 /\ IF ~pushed[self]
                       THEN /\ pc' = [pc EXCEPT ![self] = "Done"]
                            /\ UNCHANGED started
                       ELSE /\ started' = [started EXCEPT ![self] = TRUE]
                            /\ pc' = [pc EXCEPT ![self] = "W_clone"]
                 /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, 
                                 qinfo, infoAlive, mainPtr, savedPtr, pphase, 
                                 pAlive, pruneLeft, pushed, active, 
                                 interrupted, held, src, rHeld, dLeft, uaf, 
                                 nullDeref, assertFail, readInSwap, 
                                 mainDeleted >>

W_clone(self) == /\ pc[self] = "W_clone"
                 /\ IF kind = "cached"
                       THEN /\ IF Mutant = "lookup"
                                  THEN /\ IF Findable # {}
                                             THEN /\ \E e \in Findable:
                                                       /\ fix' = [fix EXCEPT ![e] = fix[e] + 1]
                                                       /\ held' = [held EXCEPT ![self] = e]
                                                       /\ src' = [src EXCEPT ![self] = e]
                                             ELSE /\ src' = [src EXCEPT ![self] = "err"]
                                                  /\ UNCHANGED << fix, held >>
                                       /\ UNCHANGED << uaf, assertFail >>
                                  ELSE /\ IF Mutant = "no_worker_fix"
                                             THEN /\ IF ~alive[qent]
                                                        THEN /\ uaf' = TRUE
                                                        ELSE /\ TRUE
                                                             /\ uaf' = uaf
                                                  /\ /\ held' = [held EXCEPT ![self] = qent]
                                                     /\ src' = [src EXCEPT ![self] = qent]
                                                  /\ UNCHANGED << fix, 
                                                                  assertFail >>
                                             ELSE /\ IF ~alive[qent]
                                                        THEN /\ uaf' = TRUE
                                                        ELSE /\ TRUE
                                                             /\ uaf' = uaf
                                                  /\ IF fix[qent] = 0
                                                        THEN /\ assertFail' = TRUE
                                                        ELSE /\ TRUE
                                                             /\ UNCHANGED assertFail
                                                  /\ /\ fix' = [fix EXCEPT ![qent] = fix[qent] + 1]
                                                     /\ held' = [held EXCEPT ![self] = qent]
                                                  /\ src' = src
                            /\ UNCHANGED << nullDeref, readInSwap >>
                       ELSE /\ IF Mutant = "threadptr"
                                  THEN /\ IF mainPtr = "none"
                                             THEN /\ nullDeref' = TRUE
                                                  /\ UNCHANGED << src, uaf >>
                                             ELSE /\ IF mainPtr = "P"
                                                        THEN /\ src' = [src EXCEPT ![self] = "P"]
                                                             /\ IF ~pAlive
                                                                   THEN /\ uaf' = TRUE
                                                                   ELSE /\ TRUE
                                                                        /\ uaf' = uaf
                                                        ELSE /\ src' = [src EXCEPT ![self] = "I"]
                                                             /\ IF ~infoAlive
                                                                   THEN /\ uaf' = TRUE
                                                                   ELSE /\ TRUE
                                                                        /\ uaf' = uaf
                                                  /\ UNCHANGED nullDeref
                                       /\ UNCHANGED readInSwap
                                  ELSE /\ IF qinfo = "none"
                                             THEN /\ nullDeref' = TRUE
                                                  /\ UNCHANGED << src, uaf, 
                                                                  readInSwap >>
                                             ELSE /\ src' = [src EXCEPT ![self] = "I"]
                                                  /\ IF ~infoAlive
                                                        THEN /\ uaf' = TRUE
                                                        ELSE /\ TRUE
                                                             /\ uaf' = uaf
                                                  /\ IF mainPtr = "P"
                                                        THEN /\ readInSwap' = TRUE
                                                        ELSE /\ TRUE
                                                             /\ UNCHANGED readInSwap
                                                  /\ UNCHANGED nullDeref
                            /\ UNCHANGED << fix, held, assertFail >>
                 /\ pc' = [pc EXCEPT ![self] = "W_get"]
                 /\ UNCHANGED << kind, alive, flag, qent, mainHolds, qinfo, 
                                 infoAlive, mainPtr, savedPtr, pphase, pAlive, 
                                 pruneLeft, pushed, started, active, 
                                 interrupted, rHeld, dLeft, mainDeleted >>

W_get(self) == /\ pc[self] = "W_get"
               /\ IF kind = "cached" /\ Mutant \notin {"lookup", "no_worker_fix"}
                     THEN /\ \/ /\ IF ~alive[qent]
                                      THEN /\ uaf' = TRUE
                                      ELSE /\ TRUE
                                           /\ uaf' = uaf
                                /\ src' = [src EXCEPT ![self] = qent]
                                /\ UNCHANGED <<alive, fix, held>>
                             \/ /\ src' = [src EXCEPT ![self] = "err"]
                                /\ IF Mutant = "no_unfix_on_err"
                                      THEN /\ held' = [held EXCEPT ![self] = "none"]
                                           /\ UNCHANGED << alive, fix, uaf >>
                                      ELSE /\ IF Mutant = "entry_before_clone"
                                                 THEN /\ IF ~alive[qent]
                                                            THEN /\ uaf' = TRUE
                                                                 /\ alive' = alive
                                                            ELSE /\ IF fix[qent] = 1 /\ Flagged(qent)
                                                                       THEN /\ alive' = [alive EXCEPT ![qent] = FALSE]
                                                                       ELSE /\ TRUE
                                                                            /\ alive' = alive
                                                                 /\ uaf' = uaf
                                                      /\ fix' = [fix EXCEPT ![qent] = fix[qent] - 1]
                                                      /\ held' = held
                                                 ELSE /\ IF ~alive[qent]
                                                            THEN /\ uaf' = TRUE
                                                                 /\ alive' = alive
                                                            ELSE /\ IF fix[qent] = 1 /\ Flagged(qent)
                                                                       THEN /\ alive' = [alive EXCEPT ![qent] = FALSE]
                                                                       ELSE /\ TRUE
                                                                            /\ alive' = alive
                                                                 /\ uaf' = uaf
                                                      /\ fix' = [fix EXCEPT ![qent] = fix[qent] - 1]
                                                      /\ held' = [held EXCEPT ![self] = "none"]
                     ELSE /\ IF kind = "oneshot" /\ src[self] = "I"
                                THEN /\ \/ /\ TRUE
                                           /\ src' = src
                                        \/ /\ src' = [src EXCEPT ![self] = "err"]
                                ELSE /\ TRUE
                                     /\ src' = src
                          /\ UNCHANGED << alive, fix, held, uaf >>
               /\ pc' = [pc EXCEPT ![self] = "W_run"]
               /\ UNCHANGED << kind, flag, qent, mainHolds, qinfo, infoAlive, 
                               mainPtr, savedPtr, pphase, pAlive, pruneLeft, 
                               pushed, started, active, interrupted, rHeld, 
                               dLeft, nullDeref, assertFail, readInSwap, 
                               mainDeleted >>

W_run(self) == /\ pc[self] = "W_run"
               /\ IF src[self] \in Ents
                     THEN /\ IF ~alive[src[self]]
                                THEN /\ uaf' = TRUE
                                ELSE /\ TRUE
                                     /\ uaf' = uaf
                     ELSE /\ TRUE
                          /\ uaf' = uaf
               /\ pc' = [pc EXCEPT ![self] = "W_retire"]
               /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, qinfo, 
                               infoAlive, mainPtr, savedPtr, pphase, pAlive, 
                               pruneLeft, pushed, started, active, interrupted, 
                               held, src, rHeld, dLeft, nullDeref, assertFail, 
                               readInSwap, mainDeleted >>

W_retire(self) == /\ pc[self] = "W_retire"
                  /\ IF held[self] # "none"
                        THEN /\ IF ~alive[held[self]]
                                   THEN /\ uaf' = TRUE
                                   ELSE /\ TRUE
                                        /\ uaf' = uaf
                        ELSE /\ TRUE
                             /\ uaf' = uaf
                  /\ pc' = [pc EXCEPT ![self] = "W_unfix"]
                  /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, 
                                  qinfo, infoAlive, mainPtr, savedPtr, pphase, 
                                  pAlive, pruneLeft, pushed, started, active, 
                                  interrupted, held, src, rHeld, dLeft, 
                                  nullDeref, assertFail, readInSwap, 
                                  mainDeleted >>

W_unfix(self) == /\ pc[self] = "W_unfix"
                 /\ IF held[self] # "none"
                       THEN /\ LET e == held[self] IN
                                 /\ IF ~alive[e]
                                       THEN /\ uaf' = TRUE
                                            /\ alive' = alive
                                       ELSE /\ IF fix[e] = 1 /\ Flagged(e)
                                                  THEN /\ alive' = [alive EXCEPT ![e] = FALSE]
                                                  ELSE /\ TRUE
                                                       /\ alive' = alive
                                            /\ uaf' = uaf
                                 /\ /\ fix' = [fix EXCEPT ![e] = fix[e] - 1]
                                    /\ held' = [held EXCEPT ![self] = "none"]
                       ELSE /\ TRUE
                            /\ UNCHANGED << alive, fix, held, uaf >>
                 /\ pc' = [pc EXCEPT ![self] = "W_pop"]
                 /\ UNCHANGED << kind, flag, qent, mainHolds, qinfo, infoAlive, 
                                 mainPtr, savedPtr, pphase, pAlive, pruneLeft, 
                                 pushed, started, active, interrupted, src, 
                                 rHeld, dLeft, nullDeref, assertFail, 
                                 readInSwap, mainDeleted >>

W_pop(self) == /\ pc[self] = "W_pop"
               /\ IF Mutant = "lost_pop" /\ src[self] = "err"
                     THEN /\ TRUE
                          /\ UNCHANGED active
                     ELSE /\ active' = active - 1
               /\ pc' = [pc EXCEPT ![self] = "Done"]
               /\ UNCHANGED << kind, alive, fix, flag, qent, mainHolds, qinfo, 
                               infoAlive, mainPtr, savedPtr, pphase, pAlive, 
                               pruneLeft, pushed, started, interrupted, held, 
                               src, rHeld, dLeft, uaf, nullDeref, assertFail, 
                               readInSwap, mainDeleted >>

worker(self) == W_start(self) \/ W_clone(self) \/ W_get(self)
                   \/ W_run(self) \/ W_retire(self) \/ W_unfix(self)
                   \/ W_pop(self)

R_look == /\ pc["R"] = "R_look"
          /\ \/ /\ kind = "cached" /\ "E1" \in Findable /\ flag["E1"] = "none"
                /\ /\ fix' = [fix EXCEPT !["E1"] = fix["E1"] + 1]
                   /\ rHeld' = {"E1"}
                /\ pc' = [pc EXCEPT !["R"] = "R_lookun"]
             \/ /\ pc' = [pc EXCEPT !["R"] = "R_find"]
                /\ UNCHANGED <<fix, rHeld>>
          /\ UNCHANGED << kind, alive, flag, qent, mainHolds, qinfo, infoAlive, 
                          mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                          started, active, interrupted, held, src, dLeft, uaf, 
                          nullDeref, assertFail, readInSwap, mainDeleted >>

R_lookun == /\ pc["R"] = "R_lookun"
            /\ IF ~alive["E1"]
                  THEN /\ uaf' = TRUE
                       /\ alive' = alive
                  ELSE /\ IF fix["E1"] = 1 /\ Flagged("E1")
                             THEN /\ alive' = [alive EXCEPT !["E1"] = FALSE]
                             ELSE /\ TRUE
                                  /\ alive' = alive
                       /\ uaf' = uaf
            /\ fix' = [fix EXCEPT !["E1"] = fix["E1"] - 1]
            /\ rHeld' = {}
            /\ pc' = [pc EXCEPT !["R"] = "R_find"]
            /\ UNCHANGED << kind, flag, qent, mainHolds, qinfo, infoAlive, 
                            mainPtr, savedPtr, pphase, pAlive, pruneLeft, 
                            pushed, started, active, interrupted, held, src, 
                            dLeft, nullDeref, assertFail, readInSwap, 
                            mainDeleted >>

R_find == /\ pc["R"] = "R_find"
          /\ \/ /\ kind = "cached" /\ "E1" \in Findable /\ flag["E1"] = "none"
                /\ /\ fix' = [fix EXCEPT !["E1"] = fix["E1"] + 1]
                   /\ rHeld' = {"E1"}
                /\ pc' = [pc EXCEPT !["R"] = "R_tbr"]
             \/ /\ pc' = [pc EXCEPT !["R"] = "Done"]
                /\ UNCHANGED <<fix, rHeld>>
          /\ UNCHANGED << kind, alive, flag, qent, mainHolds, qinfo, infoAlive, 
                          mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                          started, active, interrupted, held, src, dLeft, uaf, 
                          nullDeref, assertFail, readInSwap, mainDeleted >>

R_tbr == /\ pc["R"] = "R_tbr"
         /\ flag' = [flag EXCEPT !["E1"] = "tbr"]
         /\ pc' = [pc EXCEPT !["R"] = "R_insert"]
         /\ UNCHANGED << kind, alive, fix, qent, mainHolds, qinfo, infoAlive, 
                         mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                         started, active, interrupted, held, src, rHeld, dLeft, 
                         uaf, nullDeref, assertFail, readInSwap, mainDeleted >>

R_insert == /\ pc["R"] = "R_insert"
            /\ /\ alive' = [alive EXCEPT !["E2"] = TRUE]
               /\ fix' = [fix EXCEPT !["E2"] = 1]
               /\ rHeld' = (rHeld \cup {"E2"})
            /\ pc' = [pc EXCEPT !["R"] = "R_rec"]
            /\ UNCHANGED << kind, flag, qent, mainHolds, qinfo, infoAlive, 
                            mainPtr, savedPtr, pphase, pAlive, pruneLeft, 
                            pushed, started, active, interrupted, held, src, 
                            dLeft, uaf, nullDeref, assertFail, readInSwap, 
                            mainDeleted >>

R_rec == /\ pc["R"] = "R_rec"
         /\ flag' = [flag EXCEPT !["E1"] = "recompiled"]
         /\ pc' = [pc EXCEPT !["R"] = "R_unfix1"]
         /\ UNCHANGED << kind, alive, fix, qent, mainHolds, qinfo, infoAlive, 
                         mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                         started, active, interrupted, held, src, rHeld, dLeft, 
                         uaf, nullDeref, assertFail, readInSwap, mainDeleted >>

R_unfix1 == /\ pc["R"] = "R_unfix1"
            /\ IF ~alive["E1"]
                  THEN /\ uaf' = TRUE
                       /\ alive' = alive
                  ELSE /\ IF fix["E1"] = 1 /\ Flagged("E1")
                             THEN /\ alive' = [alive EXCEPT !["E1"] = FALSE]
                             ELSE /\ TRUE
                                  /\ alive' = alive
                       /\ uaf' = uaf
            /\ fix' = [fix EXCEPT !["E1"] = fix["E1"] - 1]
            /\ rHeld' = rHeld \ {"E1"}
            /\ pc' = [pc EXCEPT !["R"] = "R_unfix2"]
            /\ UNCHANGED << kind, flag, qent, mainHolds, qinfo, infoAlive, 
                            mainPtr, savedPtr, pphase, pAlive, pruneLeft, 
                            pushed, started, active, interrupted, held, src, 
                            dLeft, nullDeref, assertFail, readInSwap, 
                            mainDeleted >>

R_unfix2 == /\ pc["R"] = "R_unfix2"
            /\ IF ~alive["E2"]
                  THEN /\ uaf' = TRUE
                       /\ alive' = alive
                  ELSE /\ IF fix["E2"] = 1 /\ Flagged("E2")
                             THEN /\ alive' = [alive EXCEPT !["E2"] = FALSE]
                             ELSE /\ TRUE
                                  /\ alive' = alive
                       /\ uaf' = uaf
            /\ fix' = [fix EXCEPT !["E2"] = fix["E2"] - 1]
            /\ rHeld' = {}
            /\ pc' = [pc EXCEPT !["R"] = "R_exec"]
            /\ UNCHANGED << kind, flag, qent, mainHolds, qinfo, infoAlive, 
                            mainPtr, savedPtr, pphase, pAlive, pruneLeft, 
                            pushed, started, active, interrupted, held, src, 
                            dLeft, nullDeref, assertFail, readInSwap, 
                            mainDeleted >>

R_exec == /\ pc["R"] = "R_exec"
          /\ \/ /\ "E2" \in Findable
                /\ /\ fix' = [fix EXCEPT !["E2"] = fix["E2"] + 1]
                   /\ rHeld' = {"E2"}
                /\ pc' = [pc EXCEPT !["R"] = "R_exun"]
             \/ /\ pc' = [pc EXCEPT !["R"] = "Done"]
                /\ UNCHANGED <<fix, rHeld>>
          /\ UNCHANGED << kind, alive, flag, qent, mainHolds, qinfo, infoAlive, 
                          mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                          started, active, interrupted, held, src, dLeft, uaf, 
                          nullDeref, assertFail, readInSwap, mainDeleted >>

R_exun == /\ pc["R"] = "R_exun"
          /\ IF ~alive["E2"]
                THEN /\ uaf' = TRUE
                     /\ alive' = alive
                ELSE /\ IF fix["E2"] = 1 /\ Flagged("E2")
                           THEN /\ alive' = [alive EXCEPT !["E2"] = FALSE]
                           ELSE /\ TRUE
                                /\ alive' = alive
                     /\ uaf' = uaf
          /\ fix' = [fix EXCEPT !["E2"] = fix["E2"] - 1]
          /\ rHeld' = {}
          /\ pc' = [pc EXCEPT !["R"] = "Done"]
          /\ UNCHANGED << kind, flag, qent, mainHolds, qinfo, infoAlive, 
                          mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                          started, active, interrupted, held, src, dLeft, 
                          nullDeref, assertFail, readInSwap, mainDeleted >>

recompiler == R_look \/ R_lookun \/ R_find \/ R_tbr \/ R_insert \/ R_rec
                 \/ R_unfix1 \/ R_unfix2 \/ R_exec \/ R_exun

D_loop == /\ pc["D"] = "D_loop"
          /\ IF dLeft > 0
                THEN /\ \/ /\ \E e \in {x \in Ents : kind = "cached" /\ alive[x] /\ flag[x] \in {"none", "recompiled"} /\ ~(x = "E1" /\ pc["R"] = "R_tbr")}:
                                IF fix[e] = 0
                                   THEN /\ alive' = [alive EXCEPT ![e] = FALSE]
                                        /\ flag' = flag
                                   ELSE /\ flag' = [flag EXCEPT ![e] = "deleted"]
                                        /\ alive' = alive
                           /\ dLeft' = dLeft - 1
                        \/ /\ dLeft' = 0
                           /\ UNCHANGED <<alive, flag>>
                     /\ pc' = [pc EXCEPT !["D"] = "D_loop"]
                ELSE /\ pc' = [pc EXCEPT !["D"] = "Done"]
                     /\ UNCHANGED << alive, flag, dLeft >>
          /\ UNCHANGED << kind, fix, qent, mainHolds, qinfo, infoAlive, 
                          mainPtr, savedPtr, pphase, pAlive, pruneLeft, pushed, 
                          started, active, interrupted, held, src, rHeld, uaf, 
                          nullDeref, assertFail, readInSwap, mainDeleted >>

deleter == D_loop

(* Allow infinite stuttering to prevent deadlock on termination. *)
Terminating == /\ \A self \in ProcSet: pc[self] = "Done"
               /\ UNCHANGED vars

Next == main \/ recompiler \/ deleter
           \/ (\E self \in Workers: worker(self))
           \/ Terminating

Spec == /\ Init /\ [][Next]_vars
        /\ WF_vars(main)
        /\ \A self \in Workers : WF_vars(worker(self))

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION

(* The inductive invariant: every safety claim is a conjunct (P64), with the
   well-formedness the protocol keeps by label. *)
RLabels == {"R_look", "R_lookun", "R_find", "R_tbr", "R_insert", "R_rec", "R_unfix1", "R_unfix2", "R_exec", "R_exun", "Done"}
Pushers == {"M_run", "M_late", "M_prejoin", "M_join", "M_null", "M_free", "M_unfix", "Done"}
IndPc == /\ DOMAIN pc = {"M", "R", "D"} \cup Workers
         /\ pc["M"] \in MainLabels /\ pc["R"] \in RLabels /\ pc["D"] \in {"D_loop", "Done"}
         /\ \A w \in Workers : pc[w] \in WorkerLabels
IndActive == active = Cardinality({w \in Workers : pushed[w] /\ pc[w] # "Done"})
IndWorkerStart == \A w \in Workers :
                    /\ started[w] => pushed[w]
                    /\ pushed[w] => pc["M"] \in Pushers
                    /\ ~pushed[w] => (pc[w] \in {"W_start", "Done"} /\ ~started[w] /\ held[w] = "none" /\ src[w] = "none")
                    /\ (~pushed[w] /\ pc[w] = "Done") => pc["M"] = "Done"
                    /\ (pushed[w] /\ pc[w] # "W_start") => started[w]
                    /\ (pushed[w] /\ pc[w] = "W_start") => ~started[w] /\ held[w] = "none" /\ src[w] = "none"
IndWorkerCached == kind = "cached" => \A w \in Workers :
                    /\ pc[w] = "W_clone" => held[w] = "none" /\ src[w] = "none"
                    /\ pc[w] = "W_get" => held[w] = qent /\ src[w] = "none"
                    /\ pc[w] \in {"W_run", "W_retire", "W_unfix"} =>
                         \/ held[w] = qent /\ src[w] = qent
                         \/ held[w] = "none" /\ src[w] = "err"
                    /\ pc[w] \in {"W_pop", "Done"} => held[w] = "none"
                    /\ src[w] \in {"none", "err"} \cup {qent}
IndWorkerOneShot == kind = "oneshot" => \A w \in Workers :
                    /\ held[w] = "none"
                    /\ pc[w] \in {"W_start", "W_clone"} => src[w] = "none"
                    /\ (pushed[w] /\ pc[w] \notin {"W_start", "W_clone"}) => src[w] \in {"I", "err"}
                    /\ ~pushed[w] => src[w] = "none"
IndMain == /\ kind = "oneshot" => qent = "none" /\ ~mainHolds /\ fix["E1"] + fix["E2"] = Cardinality(rHeld)
           /\ kind = "cached" => qinfo = "none" /\ ~infoAlive /\ mainPtr \in {"none", "P"}
           /\ pc["M"] = "M_begin" => /\ ~mainHolds /\ qent = "none" /\ ~infoAlive /\ qinfo = "none"
                                     /\ mainPtr = "none" /\ pphase = "idle" /\ pruneLeft = MaxPrune
                                     /\ ~interrupted
           /\ (kind = "cached" /\ pc["M"] \notin {"M_begin", "Done"}) => mainHolds /\ qent \in Ents
           /\ (kind = "cached" /\ pc["M"] = "Done") => ~mainHolds
           /\ (kind = "cached" /\ pc["M"] = "Done" /\ qent = "none") => \A w \in Workers : ~pushed[w]
           /\ (kind = "oneshot" /\ pc["M"] \in {"M_setinfo", "M_open", "M_run", "M_late", "M_prejoin", "M_join", "M_null", "M_free"}) => infoAlive
           /\ (kind = "oneshot" /\ pc["M"] \in {"M_unfix", "Done"}) => ~infoAlive
           /\ kind = "cached" => pphase = "idle" /\ ~pAlive /\ pruneLeft = MaxPrune
           /\ (kind = "oneshot" /\ pc["M"] \in {"M_open", "M_run", "M_late", "M_prejoin", "M_join", "M_null"}) => qinfo = "I"
           /\ (kind = "oneshot" /\ pc["M"] \in {"M_begin", "M_setinfo", "M_free", "M_unfix", "Done"}) => qinfo = "none"
           /\ pc["M"] \in {"M_begin", "M_setinfo"} => mainPtr = "none"
           /\ (kind = "oneshot" /\ pc["M"] \notin {"M_begin", "M_setinfo"} /\ pphase = "idle") => mainPtr = "I"
           /\ pc["M"] \in AfterJoin => active = 0
           /\ pc["M"] \in {"M_begin", "M_setinfo", "M_open"} => \A w \in Workers : ~pushed[w]
IndPrune == /\ pphase # "idle" => pc["M"] = "M_run"
            /\ pphase = "idle" => ~pAlive /\ mainPtr # "P"
            /\ pphase = "swapped" => pAlive /\ mainPtr = "P"
                                     /\ savedPtr = (IF kind = "oneshot" THEN "I" ELSE "none")
            /\ pphase = "restored" => pAlive /\ mainPtr = savedPtr
                                      /\ savedPtr = (IF kind = "oneshot" THEN "I" ELSE "none")
            /\ pruneLeft <= MaxPrune
IndRecompiler == /\ pc["R"] \in {"R_look", "R_lookun", "R_find", "R_tbr", "R_insert"} => ~alive["E2"] /\ fix["E2"] = 0 /\ flag["E2"] = "none"
                 /\ pc["R"] = "R_look" => rHeld = {} /\ flag["E1"] \in {"none", "deleted"}
                 /\ pc["R"] = "R_lookun" => rHeld = {"E1"} /\ flag["E1"] \in {"none", "deleted"} /\ alive["E1"]
                 /\ pc["R"] = "R_exec" => rHeld = {}
                 /\ pc["R"] = "R_exun" => rHeld = {"E2"} /\ alive["E2"]
                 /\ (pc["R"] = "Done" /\ ~alive["E2"]) => fix["E2"] = 0
                 /\ pc["R"] = "R_find" => rHeld = {} /\ flag["E1"] \in {"none", "deleted"}
                 /\ pc["R"] = "R_tbr" => rHeld = {"E1"} /\ flag["E1"] = "none" /\ alive["E1"] /\ kind = "cached"
                 /\ pc["R"] = "R_insert" => rHeld = {"E1"} /\ flag["E1"] = "tbr" /\ alive["E1"]
                 /\ pc["R"] = "R_rec" => rHeld = {"E1", "E2"} /\ flag["E1"] = "tbr" /\ alive["E1"]
                 /\ pc["R"] = "R_unfix1" => rHeld = {"E1", "E2"} /\ flag["E1"] \in {"recompiled", "deleted"} /\ alive["E1"]
                 /\ pc["R"] = "R_unfix2" => rHeld = {"E2"} /\ flag["E1"] \in {"recompiled", "deleted"}
                 /\ pc["R"] = "Done" => rHeld = {}
                 /\ flag["E1"] = "tbr" => pc["R"] \in {"R_insert", "R_rec"}
                 /\ flag["E1"] = "recompiled" => pc["R"] \in {"R_unfix1", "R_unfix2", "R_exec", "R_exun", "Done"}
                 /\ flag["E2"] \in {"none", "deleted"}
                 /\ (alive["E2"] \/ fix["E2"] > 0 \/ flag["E2"] # "none") => pc["R"] \in {"R_rec", "R_unfix1", "R_unfix2", "R_exec", "R_exun", "Done"}
                 /\ (kind = "oneshot") => pc["R"] \in {"R_look", "R_find", "Done"} /\ rHeld = {} /\ ~alive["E2"]
                                           /\ flag["E1"] = "none" /\ alive["E1"] /\ fix["E1"] = 0 /\ fix["E2"] = 0
IndEntries == \A e \in Ents :
                /\ fix[e] >= 0
                /\ (Flagged(e) /\ fix[e] = 0) => ~alive[e]
                /\ (~alive[e]) => fix[e] = 0
                /\ mainHolds => alive[qent] /\ qent \in Ents
IndDeleter == /\ pc["D"] = "Done" => dLeft = 0
IndInv ==
  /\ TypeOK
  /\ IndPc
  /\ IndActive
  /\ IndWorkerStart
  /\ IndWorkerCached
  /\ IndWorkerOneShot
  /\ IndMain
  /\ IndPrune
  /\ IndRecompiler
  /\ IndEntries
  /\ IndDeleter
  /\ FixBalance
  /\ AliveWhileFixed
  /\ MainUnfixLast
  /\ NoWrongPlan
  /\ NoForeignStream
  /\ NoUseAfterFree
  /\ NoNullDeref
  /\ NoAssert
  /\ NoLeakAtEnd
=============================================================================
