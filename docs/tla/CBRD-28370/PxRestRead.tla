----------------------------- MODULE PxRestRead -----------------------------
(* A parallel heap scan worker's row loop (CBRD-28370): for each qualified row
   the worker reads the rest attributes into its own attribute cache, fetches
   the output values from that cache and hands the row to its result handler.
   A failed read leaves the cache as the previous row left it (or never read).
   Mutant selects a known wrong variant; "ignore_ret" is the code before the
   fix, which goes on to the fetch after a failed read. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Workers, Leader, NRows, Mutant
ASSUME Assm == /\ Leader \notin Workers
               /\ NRows \in Nat /\ NRows >= 1
               /\ Mutant \in {"none", "ignore_ret", "no_handoff", "continue_after_error", "retry_on_error"}

\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: Workers Set(Str)
\* apalache-type: Leader Str
\* apalache-type: NRows Int
\* apalache-type: Mutant Str
\* apalache-type: bad Str -> Set(Int)
\* apalache-type: started Bool
\* apalache-type: interrupted Bool
\* apalache-type: cur Str -> Int
\* apalache-type: cache Str -> Int
\* apalache-type: failed Str -> Bool
\* apalache-type: holder Str -> Str
\* apalache-type: done Str -> Bool
\* apalache-type: emitted Set({w: Str, row: Int, vals: Int})
\* apalache-type: fatal Bool
\* apalache-type: afterErr Bool
\* apalache-type: qerr Str
\* apalache-type: pc Str -> Str

(* --algorithm PxRestRead
variables
  bad \in [Workers -> SUBSET (1..NRows)],  \* rows whose rest-attribute read fails
  started = FALSE,
  interrupted = FALSE,                     \* the scan's interrupt code is set
  cur = [w \in Workers |-> 0],             \* the worker's current row (0: none yet)
  cache = [w \in Workers |-> 0],           \* the row whose values the attribute cache holds (0: never read)
  failed = [w \in Workers |-> FALSE],      \* ghost: a read of this worker failed
  holder = [w \in Workers |-> "none"],     \* the worker's error holder
  done = [w \in Workers |-> FALSE],
  emitted = {},                            \* rows handed to the result handlers, with the values they carried
  fatal = FALSE,                           \* ghost: a fetch read a cache slot that was never read (server abort)
  afterErr = FALSE,                        \* ghost: a worker handed a row over after its read failed
  qerr = "none";                           \* the error the query reports

define
  TypeOK == /\ DOMAIN bad = Workers /\ DOMAIN cur = Workers /\ DOMAIN cache = Workers
            /\ DOMAIN failed = Workers /\ DOMAIN holder = Workers /\ DOMAIN done = Workers
            /\ started \in BOOLEAN /\ interrupted \in BOOLEAN
            /\ \A w \in Workers : /\ \A r \in bad[w] : r >= 1 /\ r <= NRows
                                  /\ cur[w] >= 0 /\ cur[w] <= NRows
                                  /\ cache[w] >= 0 /\ cache[w] <= NRows
                                  /\ failed[w] \in BOOLEAN /\ done[w] \in BOOLEAN
                                  /\ holder[w] \in {"none", "err"}
            /\ \A e \in emitted : /\ e.w \in Workers /\ e.row >= 1 /\ e.row <= NRows
                                  /\ e.vals >= 0 /\ e.vals <= NRows
            /\ fatal \in BOOLEAN /\ afterErr \in BOOLEAN
            /\ qerr \in {"none", "err"}
  \* C1: no fetch reads an attribute cache slot that was never read.
  NoUninitFetch == ~fatal
  \* C2: every row handed over carries its own values.
  NoStaleRow == \A e \in emitted : e.vals = e.row
  \* C3: the finished query reports an error iff a read failed.
  NoLostError == pc[Leader] = "Done" => (qerr = "err" <=> \E w \in Workers : failed[w])
  \* C4: a worker hands no row over after its read failed.
  NoRowAfterError == ~afterErr
  \* C5: the query finishes.
  QueryFinishes == <>(pc[Leader] = "Done")
  \* Witness predicates (each must be reachable; its witness cfg expects a violation).
  NotFirstRowError == ~(pc[Leader] = "Done" /\ qerr = "err" /\ emitted = {})
  NotLaterRowError == ~(pc[Leader] = "Done" /\ qerr = "err" /\ emitted # {})
  NotAllRows == ~(pc[Leader] = "Done" /\ qerr = "none"
                  /\ \A w \in Workers : \A r \in 1..NRows : [w |-> w, row |-> r, vals |-> r] \in emitted)
end define;

fair process worker \in Workers
begin
  W_wait:
    await started;
  W_next:
    \* the next slot of the worker's pages; or its pages ended or the scan was told to stop
    either
      goto W_done;
    or
      await cur[self] < NRows;
      cur[self] := cur[self] + 1;
    end either;
  W_filter:
    \* the data filter: the row qualifies or the loop goes to the next slot
    either
      goto W_next;
    or
      skip;
    end either;
  \* dead-ok: the `goto W_read` of `mutant-retry-on-error` only.
  W_read:
    \* heap_attrinfo_read_dbvalues into the worker's attribute cache
    if cur[self] \in bad[self] then
      failed[self] := TRUE;
      if Mutant = "retry_on_error" then
        goto W_read;
      elsif Mutant # "ignore_ret" then
        goto W_err;
      end if;
    else
      cache[self] := cur[self];
    end if;
  \* dead-ok: fatal' = TRUE`, the ghost of C1; dead because C1 holds.
  W_fetch:
    \* fetch_val_list from the cache, then the row goes to the result handler
    if cache[self] = 0 then
      fatal := TRUE;
      goto W_done;
    else
      emitted := emitted \cup {[w |-> self, row |-> cur[self], vals |-> cache[self]]};
      if failed[self] then afterErr := TRUE end if;
      goto W_next;
    end if;
  \* dead-ok: W_err` without the holder and the interrupt, `mutant-no-handoff` only.
  W_err:
    \* drain_slot_oids on S_ERROR: the error moves to the holder, the interrupt is set
    if Mutant # "no_handoff" then
      holder[self] := "err";
      interrupted := TRUE;
    end if;
    if Mutant = "continue_after_error" then
      goto W_next;
    end if;
  W_done:
    done[self] := TRUE;
end process;

fair process leader = Leader
begin
  L_spawn:
    started := TRUE;
  L_join:
    await \A w \in Workers : done[w];
  L_adopt:
    if \E w \in Workers : holder[w] = "err" then qerr := "err" end if;
end process;
end algorithm; *)
\* BEGIN TRANSLATION
VARIABLES bad, started, interrupted, cur, cache, failed, holder, done, 
          emitted, fatal, afterErr, qerr, pc

(* define statement *)
TypeOK == /\ DOMAIN bad = Workers /\ DOMAIN cur = Workers /\ DOMAIN cache = Workers
          /\ DOMAIN failed = Workers /\ DOMAIN holder = Workers /\ DOMAIN done = Workers
          /\ started \in BOOLEAN /\ interrupted \in BOOLEAN
          /\ \A w \in Workers : /\ \A r \in bad[w] : r >= 1 /\ r <= NRows
                                /\ cur[w] >= 0 /\ cur[w] <= NRows
                                /\ cache[w] >= 0 /\ cache[w] <= NRows
                                /\ failed[w] \in BOOLEAN /\ done[w] \in BOOLEAN
                                /\ holder[w] \in {"none", "err"}
          /\ \A e \in emitted : /\ e.w \in Workers /\ e.row >= 1 /\ e.row <= NRows
                                /\ e.vals >= 0 /\ e.vals <= NRows
          /\ fatal \in BOOLEAN /\ afterErr \in BOOLEAN
          /\ qerr \in {"none", "err"}

NoUninitFetch == ~fatal

NoStaleRow == \A e \in emitted : e.vals = e.row

NoLostError == pc[Leader] = "Done" => (qerr = "err" <=> \E w \in Workers : failed[w])

NoRowAfterError == ~afterErr

QueryFinishes == <>(pc[Leader] = "Done")

NotFirstRowError == ~(pc[Leader] = "Done" /\ qerr = "err" /\ emitted = {})
NotLaterRowError == ~(pc[Leader] = "Done" /\ qerr = "err" /\ emitted # {})
NotAllRows == ~(pc[Leader] = "Done" /\ qerr = "none"
                /\ \A w \in Workers : \A r \in 1..NRows : [w |-> w, row |-> r, vals |-> r] \in emitted)


vars == << bad, started, interrupted, cur, cache, failed, holder, done, 
           emitted, fatal, afterErr, qerr, pc >>

ProcSet == (Workers) \cup {Leader}

Init == (* Global variables *)
        /\ bad \in [Workers -> SUBSET (1..NRows)]
        /\ started = FALSE
        /\ interrupted = FALSE
        /\ cur = [w \in Workers |-> 0]
        /\ cache = [w \in Workers |-> 0]
        /\ failed = [w \in Workers |-> FALSE]
        /\ holder = [w \in Workers |-> "none"]
        /\ done = [w \in Workers |-> FALSE]
        /\ emitted = {}
        /\ fatal = FALSE
        /\ afterErr = FALSE
        /\ qerr = "none"
        /\ pc = [self \in ProcSet |-> CASE self \in Workers -> "W_wait"
                                        [] self = Leader -> "L_spawn"]

W_wait(self) == /\ pc[self] = "W_wait"
                /\ started
                /\ pc' = [pc EXCEPT ![self] = "W_next"]
                /\ UNCHANGED << bad, started, interrupted, cur, cache, failed, 
                                holder, done, emitted, fatal, afterErr, qerr >>

W_next(self) == /\ pc[self] = "W_next"
                /\ \/ /\ pc' = [pc EXCEPT ![self] = "W_done"]
                      /\ cur' = cur
                   \/ /\ cur[self] < NRows
                      /\ cur' = [cur EXCEPT ![self] = cur[self] + 1]
                      /\ pc' = [pc EXCEPT ![self] = "W_filter"]
                /\ UNCHANGED << bad, started, interrupted, cache, failed, 
                                holder, done, emitted, fatal, afterErr, qerr >>

W_filter(self) == /\ pc[self] = "W_filter"
                  /\ \/ /\ pc' = [pc EXCEPT ![self] = "W_next"]
                     \/ /\ TRUE
                        /\ pc' = [pc EXCEPT ![self] = "W_read"]
                  /\ UNCHANGED << bad, started, interrupted, cur, cache, 
                                  failed, holder, done, emitted, fatal, 
                                  afterErr, qerr >>

W_read(self) == /\ pc[self] = "W_read"
                /\ IF cur[self] \in bad[self]
                      THEN /\ failed' = [failed EXCEPT ![self] = TRUE]
                           /\ IF Mutant = "retry_on_error"
                                 THEN /\ pc' = [pc EXCEPT ![self] = "W_read"]
                                 ELSE /\ IF Mutant # "ignore_ret"
                                            THEN /\ pc' = [pc EXCEPT ![self] = "W_err"]
                                            ELSE /\ pc' = [pc EXCEPT ![self] = "W_fetch"]
                           /\ cache' = cache
                      ELSE /\ cache' = [cache EXCEPT ![self] = cur[self]]
                           /\ pc' = [pc EXCEPT ![self] = "W_fetch"]
                           /\ UNCHANGED failed
                /\ UNCHANGED << bad, started, interrupted, cur, holder, done, 
                                emitted, fatal, afterErr, qerr >>

W_fetch(self) == /\ pc[self] = "W_fetch"
                 /\ IF cache[self] = 0
                       THEN /\ fatal' = TRUE
                            /\ pc' = [pc EXCEPT ![self] = "W_done"]
                            /\ UNCHANGED << emitted, afterErr >>
                       ELSE /\ emitted' = (emitted \cup {[w |-> self, row |-> cur[self], vals |-> cache[self]]})
                            /\ IF failed[self]
                                  THEN /\ afterErr' = TRUE
                                  ELSE /\ TRUE
                                       /\ UNCHANGED afterErr
                            /\ pc' = [pc EXCEPT ![self] = "W_next"]
                            /\ fatal' = fatal
                 /\ UNCHANGED << bad, started, interrupted, cur, cache, failed, 
                                 holder, done, qerr >>

W_err(self) == /\ pc[self] = "W_err"
               /\ IF Mutant # "no_handoff"
                     THEN /\ holder' = [holder EXCEPT ![self] = "err"]
                          /\ interrupted' = TRUE
                     ELSE /\ TRUE
                          /\ UNCHANGED << interrupted, holder >>
               /\ IF Mutant = "continue_after_error"
                     THEN /\ pc' = [pc EXCEPT ![self] = "W_next"]
                     ELSE /\ pc' = [pc EXCEPT ![self] = "W_done"]
               /\ UNCHANGED << bad, started, cur, cache, failed, done, emitted, 
                               fatal, afterErr, qerr >>

W_done(self) == /\ pc[self] = "W_done"
                /\ done' = [done EXCEPT ![self] = TRUE]
                /\ pc' = [pc EXCEPT ![self] = "Done"]
                /\ UNCHANGED << bad, started, interrupted, cur, cache, failed, 
                                holder, emitted, fatal, afterErr, qerr >>

worker(self) == W_wait(self) \/ W_next(self) \/ W_filter(self)
                   \/ W_read(self) \/ W_fetch(self) \/ W_err(self)
                   \/ W_done(self)

L_spawn == /\ pc[Leader] = "L_spawn"
           /\ started' = TRUE
           /\ pc' = [pc EXCEPT ![Leader] = "L_join"]
           /\ UNCHANGED << bad, interrupted, cur, cache, failed, holder, done, 
                           emitted, fatal, afterErr, qerr >>

L_join == /\ pc[Leader] = "L_join"
          /\ \A w \in Workers : done[w]
          /\ pc' = [pc EXCEPT ![Leader] = "L_adopt"]
          /\ UNCHANGED << bad, started, interrupted, cur, cache, failed, 
                          holder, done, emitted, fatal, afterErr, qerr >>

L_adopt == /\ pc[Leader] = "L_adopt"
           /\ IF \E w \in Workers : holder[w] = "err"
                 THEN /\ qerr' = "err"
                 ELSE /\ TRUE
                      /\ qerr' = qerr
           /\ pc' = [pc EXCEPT ![Leader] = "Done"]
           /\ UNCHANGED << bad, started, interrupted, cur, cache, failed, 
                           holder, done, emitted, fatal, afterErr >>

leader == L_spawn \/ L_join \/ L_adopt

(* Allow infinite stuttering to prevent deadlock on termination. *)
Terminating == /\ \A self \in ProcSet: pc[self] = "Done"
               /\ UNCHANGED vars

Next == leader
           \/ (\E self \in Workers: worker(self))
           \/ Terminating

Spec == /\ Init /\ [][Next]_vars
        /\ \A self \in Workers : WF_vars(worker(self))
        /\ WF_vars(leader)

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION

Labels == {"W_wait", "W_next", "W_filter", "W_read", "W_fetch", "W_err", "W_done",
           "L_spawn", "L_join", "L_adopt", "Done"}
WLabels == {"W_wait", "W_next", "W_filter", "W_read", "W_fetch", "W_err", "W_done", "Done"}
PcOK == /\ DOMAIN pc = ProcSet
        /\ \A w \in Workers : pc[w] \in WLabels
        /\ pc[Leader] \in {"L_spawn", "L_join", "L_adopt", "Done"}
StartedOK == \A w \in Workers : ~started => (pc[Leader] = "L_spawn" /\ pc[w] = "W_wait")
LeaderStarted == pc[Leader] # "L_spawn" => started
IdleOK == \A w \in Workers : pc[w] = "W_wait" => (cur[w] = 0 /\ cache[w] = 0 /\ ~failed[w] /\ holder[w] = "none")
\* a worker whose read failed is on its way out and never fetches
FailedStops == \A w \in Workers : failed[w] => pc[w] \in {"W_err", "W_done", "Done"}
ErrIsFailed == \A w \in Workers : pc[w] = "W_err" => failed[w]
FailedHeld == \A w \in Workers : (failed[w] /\ pc[w] \in {"W_done", "Done"}) => holder[w] = "err"
HolderOK == \A w \in Workers : holder[w] = "err" => (failed[w] /\ interrupted)
\* the cache holds the current row whenever the fetch runs
FetchOwnRow == \A w \in Workers : pc[w] = "W_fetch" => (cache[w] = cur[w] /\ cur[w] >= 1)
CurOK == \A w \in Workers : pc[w] \in {"W_filter", "W_read", "W_fetch", "W_err"} => cur[w] >= 1
DoneOK == \A w \in Workers : done[w] <=> pc[w] = "Done"
JoinOK == pc[Leader] \in {"L_adopt", "Done"} => \A w \in Workers : done[w]
QerrOK == /\ pc[Leader] # "Done" => qerr = "none"
          /\ pc[Leader] = "Done" => (qerr = "err" <=> \E w \in Workers : holder[w] = "err")

IndInv ==
  /\ TypeOK
  /\ PcOK
  /\ StartedOK
  /\ LeaderStarted
  /\ IdleOK
  /\ FailedStops
  /\ ErrIsFailed
  /\ FailedHeld
  /\ HolderOK
  /\ FetchOwnRow
  /\ CurOK
  /\ DoneOK
  /\ JoinOK
  /\ QerrOK
  /\ NoUninitFetch
  /\ NoStaleRow
  /\ NoLostError
  /\ NoRowAfterError

=============================================================================
