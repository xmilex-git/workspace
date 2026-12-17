------------------------------ MODULE UnloadFetch ------------------------------
(* The fetchers of unloaddb --thread-count inside the server (CBRD-28240 on the fold): the session's thread starts
   a pool of fetcher threads once for the whole unload (unload_fetchers_start). Each is a server thread with a
   transaction of its own that takes the session's snapshot over, and reads its part of each class the session hands
   it (unload_fetchers_run), putting the copy areas on the list the extractor threads read. The session joins them
   before the run they borrow is deleted (unload_fetchers_stop, from the cleanup of extract_objects and from
   extract_objects_give_up). MAP.md has the claims and the code each action is read from. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    \* @type: Int;
    N,          \* the fetchers the pool starts (unload_max_fetchers), slots 0 .. N - 1
    \* @type: Int;
    K,          \* the classes of the unload
    \* @type: Int;
    Room,       \* copyarea_list m_max
    \* @type: Int;
    PartAreas,  \* the copy areas of a fetcher's part of a class
    \* @type: Str;
    Mutant

F == 0 .. (N - 1)
NoSlot == N     \* fetch_error NO_ERROR: no slot's error is kept
Jobs == 1 .. K

VARIABLES
    \* @type: Str;
    spc,        \* the session's thread
    \* @type: Str;
    snext,      \* where the session's thread goes after it joined the pool: "classes" (one fetcher), "end", "leave"
    \* @type: Int;
    created,    \* the fetcher threads created: slots 0 .. created - 1
    \* @type: Bool;
    pool,       \* unload_Nfetchers > 1
    \* @type: Int;
    cls,        \* the class the session's thread is at, 1 .. K + 1
    \* @type: Int -> Str;
    fpc,        \* a fetcher thread; "none" before it is created
    \* @type: Int -> Str;
    tran,       \* its transaction: "none", "own" (assigned), "imported" (took the snapshot over), "freed"
    \* @type: Int -> Bool;
    serr,       \* slot->error: its start (thread entry, transaction) failed
    \* @type: Int -> Bool;
    ierr,       \* slot->import_error
    \* @type: Int;
    nstarted,
    \* @type: Int;
    job,
    \* @type: Int;
    nbusy,
    \* @type: Int;
    nactive,
    \* @type: Bool;
    quit,
    \* @type: Int;
    ferrOf,     \* unload_Fetchers.fetch_error: the slot whose error is kept, NoSlot for none
    \* @type: Int -> Int;
    fjob,       \* the job the fetcher saw last
    \* @type: Int -> Int;
    left,       \* the copy areas left of its part
    \* @type: Int -> Bool;
    ferr,       \* its part failed
    \* @type: Int -> Bool;
    woken,      \* a broadcast of m_not_full came while it slept in add ()
    \* @type: Int;
    used,       \* the copy areas on the list
    \* @type: Str;
    epc,        \* the extractor that fails: "run" (none failed), "drain" (its print failed, it empties the list),
                \* "exiting" (the list was empty at its last get), "exit" (error_occurred set, adders woken)
    \* @type: Bool;
    err,        \* error_occurred
    \* @type: Int -> (Int -> Int);
    parts,      \* ghost: how many times each fetcher read its part of each job
    \* @type: Int -> Int;
    nactOf,     \* ghost: the fetchers of each job
    \* @type: Int -> Bool;
    failedJob,  \* ghost: a part of the job failed
    \* @type: Int -> Bool;
    reported,   \* ghost: the session's thread took the kept error of the job
    \* @type: Bool;
    badSnap     \* ghost: a fetcher read with a snapshot other than the session's

vars == <<spc, snext, created, pool, cls, fpc, tran, serr, ierr, nstarted, job, nbusy, nactive, quit, ferrOf, fjob,
          left, ferr, woken, used, epc, err, parts, nactOf, failedJob, reported, badSnap>>
sessVars == <<spc, snext, created, pool, cls>>
poolVars == <<nstarted, job, nbusy, nactive, quit, ferrOf>>
fVars == <<fpc, tran, serr, ierr, fjob, left, ferr, woken>>
ghostVars == <<parts, nactOf, failedJob, reported, badSnap>>

Init ==
    /\ spc = "export" /\ snext = "leave" /\ created = 0 /\ pool = FALSE /\ cls = 1
    /\ fpc = [f \in F |-> "none"] /\ tran = [f \in F |-> "none"] /\ serr = [f \in F |-> FALSE]
    /\ ierr = [f \in F |-> FALSE] /\ nstarted = 0 /\ job = 0 /\ nbusy = 0 /\ nactive = 0 /\ quit = FALSE
    /\ ferrOf = NoSlot /\ fjob = [f \in F |-> 0] /\ left = [f \in F |-> 0] /\ ferr = [f \in F |-> FALSE]
    /\ woken = [f \in F |-> FALSE] /\ used = 0 /\ epc = "run" /\ err = FALSE
    /\ parts = [j \in Jobs |-> [f \in F |-> 0]] /\ nactOf = [j \in Jobs |-> 0]
    /\ failedJob = [j \in Jobs |-> FALSE] /\ reported = [j \in Jobs |-> FALSE] /\ badSnap = FALSE

-------------------------------------------------------------------------------
(* the session's thread: unload_fetchers_start, unload_fetchers_run, unload_fetchers_stop *)

\* log_export_mvcc_snapshot (): the session's snapshot is pinned for the fetchers, or the unload fails
SExport ==
    /\ spc = "export"
    /\ \/ spc' = "create"
       \/ spc' = "leave"
    /\ UNCHANGED <<snext, created, pool, cls>> /\ UNCHANGED poolVars /\ UNCHANGED fVars
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* pthread_create of the next slot's fetcher, or its failure, which stops the creation
SCreate ==
    /\ spc = "create" /\ created < N
    /\ \/ /\ created' = created + 1
          /\ fpc' = [fpc EXCEPT ![created] = "assign"]
          /\ spc' = IF created + 1 = N THEN "startwait" ELSE "create"
       \/ /\ spc' = "startwait"
          /\ UNCHANGED <<created, fpc>>
    /\ UNCHANGED <<snext, pool, cls>> /\ UNCHANGED poolVars /\ UNCHANGED <<tran, serr, ierr, fjob, left, ferr, woken>>
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

Started == {f \in F : f < created}

\* under the pool's mutex: wait until every created fetcher is done with its start, then read their errors.
\* An import error fails the unload; another error (or a fetcher not created) falls back to one fetcher. Both stop
\* the pool first.
SStartWait ==
    /\ spc = "startwait"
    /\ nstarted >= created \/ Mutant = "no_start_wait"
    /\ IF \E f \in Started : ierr[f] /\ Mutant # "import_ignored"
       THEN spc' = "stop" /\ snext' = "end" /\ UNCHANGED pool
       ELSE IF created < N \/ \E f \in Started : serr[f]
       THEN spc' = "stop" /\ snext' = "classes" /\ UNCHANGED pool
       ELSE spc' = "plan" /\ pool' = TRUE /\ UNCHANGED snext
    /\ UNCHANGED <<created, cls>> /\ UNCHANGED poolVars /\ UNCHANGED fVars
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* process_class: unload_plan_class gives the class one fetcher (the session's thread reads it itself) or 2 up to
\* those running, which unload_fetchers_run hands the class (one broadcast under the mutex)
SPlan ==
    /\ spc = "plan" /\ cls <= K
    /\ \/ /\ spc' = "self"
          /\ UNCHANGED <<job, nbusy, nactive, nactOf>>
       \/ /\ pool
          /\ \E n \in 2 .. N :
                /\ job' = job + 1 /\ nactive' = n /\ nbusy' = n
                /\ nactOf' = [nactOf EXCEPT ![job + 1] = n]
          /\ spc' = "busywait"
    /\ UNCHANGED <<snext, created, pool, cls, nstarted, quit, ferrOf>> /\ UNCHANGED fVars
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED <<parts, failedJob, reported, badSnap>>

\* unload_fetcher: the session's thread reads the class itself (the fetchers wait for the next job)
SSelf ==
    /\ spc = "self"
    /\ \/ UNCHANGED err
       \/ err' = TRUE
    /\ spc' = "classend"
    /\ UNCHANGED <<snext, created, pool, cls>> /\ UNCHANGED poolVars /\ UNCHANGED fVars
    /\ UNCHANGED <<used, epc>> /\ UNCHANGED ghostVars

\* unload_fetchers_run: wait under the mutex until no fetcher of the job is busy, then take the error kept
SBusyWait ==
    /\ spc = "busywait"
    /\ nbusy = 0 \/ Mutant = "no_busy_wait"
    /\ reported' = [reported EXCEPT ![job] = (ferrOf # NoSlot)]
    /\ ferrOf' = NoSlot
    /\ spc' = "classend"
    /\ UNCHANGED <<snext, created, pool, cls, nstarted, job, nbusy, nactive, quit>> /\ UNCHANGED fVars
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED <<parts, nactOf, failedJob, badSnap>>

\* the end of process_class (the extractors joined, a failing one at its end; what they left discarded); then the next class, or the end of
\* the classes (an error ends them), or UNLD_FATAL_EXIT: extract_objects_give_up
SClassEnd ==
    /\ spc = "classend"
    /\ epc \in {"run", "exit"}
    /\ used' = 0 /\ epc' = "run"
    /\ cls' = cls + 1
    /\ \/ /\ cls + 1 <= K /\ ~err
          \* dead-ok: K = 1 in the liveness cfg; the main cfg (K = 2) goes on to the next class
          /\ spc' = "plan" /\ UNCHANGED snext
       \/ /\ cls + 1 > K \/ err
          /\ spc' = IF pool THEN "stop" ELSE "end"
          /\ snext' = "end"
       \/ /\ spc' = IF Mutant = "giveup_no_stop" THEN "leave" ELSE IF pool THEN "stop" ELSE "leave"
          /\ snext' = "leave"
    /\ UNCHANGED <<created, pool>> /\ UNCHANGED poolVars /\ UNCHANGED fVars /\ UNCHANGED err
    /\ UNCHANGED ghostVars

\* unload_fetchers_stop: quit and a broadcast under the mutex ...
SStop ==
    /\ spc = "stop"
    /\ quit' = TRUE /\ spc' = "join"
    /\ UNCHANGED <<snext, created, pool, cls, nstarted, job, nbusy, nactive, ferrOf>> /\ UNCHANGED fVars
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* ... then pthread_join of every created fetcher
SJoin ==
    /\ spc = "join"
    /\ \A f \in Started : fpc[f] = "end"
    /\ spc' = IF snext = "classes" THEN "plan" ELSE snext
    /\ pool' = FALSE
    /\ UNCHANGED <<snext, created, cls>> /\ UNCHANGED poolVars /\ UNCHANGED fVars
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* the cleanup of extract_objects: the pool was stopped above, the run's structures are deleted by the request
SEnd ==
    /\ spc = "end"
    /\ spc' = "leave"
    /\ UNCHANGED <<snext, created, pool, cls>> /\ UNCHANGED poolVars /\ UNCHANGED fVars
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars
SLeave ==
    /\ spc = "leave"
    /\ spc' = "left"
    /\ UNCHANGED <<snext, created, pool, cls>> /\ UNCHANGED poolVars /\ UNCHANGED fVars
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

-------------------------------------------------------------------------------
(* a fetcher thread: unload_fetcher_thread, unload_fetch_part, unload_fetch_all_on_fetcher *)

\* claim_entry and logtb_assign_tran_index with the client ids of the session's transaction
FAssign(f) ==
    /\ fpc[f] = "assign"
    /\ \/ tran' = [tran EXCEPT ![f] = "own"] /\ fpc' = [fpc EXCEPT ![f] = "import"] /\ UNCHANGED serr
       \/ serr' = [serr EXCEPT ![f] = TRUE] /\ fpc' = [fpc EXCEPT ![f] = "started"] /\ UNCHANGED tran
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<ierr, fjob, left, ferr, woken>>
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* xlogtb_import_mvcc_snapshot: the session's snapshot, or an error
FImport(f) ==
    /\ fpc[f] = "import"
    /\ \/ tran' = [tran EXCEPT ![f] = "imported"] /\ UNCHANGED ierr
       \/ ierr' = [ierr EXCEPT ![f] = TRUE] /\ UNCHANGED tran
    /\ fpc' = [fpc EXCEPT ![f] = "started"]
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<serr, fjob, left, ferr, woken>>
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* under the mutex: nstarted and a broadcast; a fetcher whose start failed goes to its end
FStarted(f) ==
    /\ fpc[f] = "started"
    /\ nstarted' = nstarted + 1
    /\ fpc' = [fpc EXCEPT ![f] = IF serr[f] \/ (ierr[f] /\ Mutant # "import_ignored") THEN "exit" ELSE "wait"]
    /\ UNCHANGED sessVars /\ UNCHANGED <<job, nbusy, nactive, quit, ferrOf>>
    /\ UNCHANGED <<tran, serr, ierr, fjob, left, ferr, woken>>
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* the condition wait under the mutex, for quit or a new job; a slot above nactive skips the job
FWait(f) ==
    /\ fpc[f] = "wait"
    /\ quit \/ job # fjob[f]
    /\ IF quit
       THEN fpc' = [fpc EXCEPT ![f] = "exit"] /\ UNCHANGED <<fjob, left, ferr>>
       ELSE /\ fjob' = IF Mutant = "no_job_update" THEN fjob ELSE [fjob EXCEPT ![f] = job]
            /\ IF f >= nactive /\ Mutant # "ignore_nactive"
               \* dead-ok: with N = 2 a job takes both fetchers; scale-1 and witness-idle-skip (N = 3) take this branch
               THEN UNCHANGED <<fpc, left, ferr>>
               ELSE /\ fpc' = [fpc EXCEPT ![f] = "fetch"]
                    /\ left' = [left EXCEPT ![f] = PartAreas]
                    /\ ferr' = [ferr EXCEPT ![f] = FALSE]
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<tran, serr, ierr, woken>>
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* the loop test of unload_fetch_part: error_occurred, and the part's end (nobjects = nfetched) the last fetch told.
\* error_occurred is read with no lock: another fetcher may set it before the fetch below
FTest(f) ==
    /\ fpc[f] = "fetch"
    /\ fpc' = [fpc EXCEPT ![f] = IF err \/ left[f] = 0 THEN "report" ELSE "fetching"]
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<tran, serr, ierr, fjob, left, ferr, woken>>
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* the interrupt check of the session's transaction and xlocator_fetch_all with a concurrency slot: an area of the
\* part, or an error (unload_fetch_part sets error_occurred). A part has PartAreas areas at most; an area may be the
\* part's last (its sectors have no more rows): left becomes 1, and the area's link ends the part
FFetch(f) ==
    /\ fpc[f] = "fetching"
    /\ badSnap' = (badSnap \/ tran[f] # "imported")
    /\ \/ fpc' = [fpc EXCEPT ![f] = "add"] /\ UNCHANGED <<ferr, err, failedJob>>
          /\ (left' = left \/ (left[f] > 1 /\ left' = [left EXCEPT ![f] = 1]))
       \/ /\ fpc' = [fpc EXCEPT ![f] = "report"] /\ ferr' = [ferr EXCEPT ![f] = TRUE] /\ err' = TRUE
          /\ failedJob' = [failedJob EXCEPT ![job] = TRUE] /\ UNCHANGED left
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<tran, serr, ierr, fjob, woken>>
    /\ UNCHANGED <<used, epc>> /\ UNCHANGED <<parts, nactOf, reported>>

\* copyarea_list::add, its first lock section: after error_occurred the area is dropped and the part ends; with room
\* it is linked; full, the fetcher goes to the wait
FAdd(f) ==
    /\ fpc[f] = "add"
    /\ IF err
       THEN fpc' = [fpc EXCEPT ![f] = "report"] /\ UNCHANGED <<used, left>>
       ELSE IF used < Room
       THEN used' = used + 1 /\ left' = [left EXCEPT ![f] = @ - 1] /\ fpc' = [fpc EXCEPT ![f] = "fetch"]
       ELSE fpc' = [fpc EXCEPT ![f] = "addwait"] /\ UNCHANGED <<used, left>>
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<tran, serr, ierr, fjob, ferr, woken>>
    /\ UNCHANGED <<epc, err>> /\ UNCHANGED ghostVars

\* its wait, a lock section of its own: the predicate (down to half, or error_occurred) is read under the lock; true,
\* the area is dropped after an error, else linked; false, the fetcher sleeps on m_not_full
FAddCheck(f) ==
    /\ fpc[f] = "addwait"
    /\ IF 2 * used <= Room \/ err
       THEN IF err
            THEN fpc' = [fpc EXCEPT ![f] = "report"] /\ UNCHANGED <<used, left, woken>>
            ELSE /\ used' = used + 1 /\ left' = [left EXCEPT ![f] = @ - 1] /\ fpc' = [fpc EXCEPT ![f] = "fetch"]
                 /\ UNCHANGED woken
       ELSE fpc' = [fpc EXCEPT ![f] = "addsleep"] /\ woken' = [woken EXCEPT ![f] = FALSE] /\ UNCHANGED <<used, left>>
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<tran, serr, ierr, fjob, ferr>>
    /\ UNCHANGED <<epc, err>> /\ UNCHANGED ghostVars

\* pthread_cond_wait returns after a broadcast, and the predicate is read again
FAddWake(f) ==
    /\ fpc[f] = "addsleep" /\ woken[f]
    /\ fpc' = [fpc EXCEPT ![f] = "addwait"]
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<tran, serr, ierr, fjob, left, ferr, woken>>
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

\* under the mutex: the first error kept, nbusy down, a broadcast at 0
FReport(f) ==
    /\ fpc[f] = "report"
    /\ ferrOf' = IF ferr[f] /\ ferrOf = NoSlot /\ Mutant # "no_error_keep" THEN f ELSE ferrOf
    /\ nbusy' = nbusy - 1
    /\ parts' = IF fjob[f] \in Jobs THEN [parts EXCEPT ![fjob[f]][f] = @ + 1] ELSE parts
    /\ fpc' = [fpc EXCEPT ![f] = "wait"]
    /\ UNCHANGED sessVars /\ UNCHANGED <<nstarted, job, nactive, quit>> /\ UNCHANGED <<tran, serr, ierr, fjob, left, ferr, woken>>
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED <<nactOf, failedJob, reported, badSnap>>

\* after the loop: xtran_server_commit and logtb_free_tran_index of an assigned transaction, retire_entry
FExit(f) ==
    /\ fpc[f] = "exit"
    /\ tran' = IF tran[f] # "none" /\ Mutant # "no_tran_free" THEN [tran EXCEPT ![f] = "freed"] ELSE tran
    /\ fpc' = [fpc EXCEPT ![f] = "end"]
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<serr, ierr, fjob, left, ferr, woken>>
    /\ UNCHANGED <<used, epc, err>> /\ UNCHANGED ghostVars

-------------------------------------------------------------------------------
(* the extractor threads of the class, as far as the fetchers see them *)

ClassActive == spc = "busywait"

\* the fetchers asleep in add (), woken by a broadcast of m_not_full
\* @type: (Int -> Bool) => Int -> Bool;
Broadcast(w) == [f \in F |-> w[f] \/ fpc[f] = "addsleep"]

\* copyarea_list::get under m_cs_lock: an area off the list; down to half, a broadcast of m_not_full
Get ==
    /\ used' = used - 1
    /\ woken' = IF used - 1 = Room \div 2 /\ Mutant # "no_half_broadcast" THEN Broadcast(woken) ELSE woken

\* an extractor's get and the print of the area
EDrain ==
    /\ ClassActive /\ epc = "run" /\ used > 0
    /\ Get
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<fpc, tran, serr, ierr, fjob, left, ferr>>
    /\ UNCHANGED <<epc, err>> /\ UNCHANGED ghostVars

\* an extractor's get, and the print of the area fails (unload_printer): it leaves its loop for the drain
EFail ==
    /\ ClassActive /\ epc = "run" /\ used > 0
    /\ Get /\ epc' = "drain"
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<fpc, tran, serr, ierr, fjob, left, ferr>>
    /\ UNCHANGED err /\ UNCHANGED ghostVars

\* its drain (site unload.e.drain): a get for each area left, none printed; the fetchers still add meanwhile
EFDrain ==
    /\ epc = "drain" /\ used > 0
    /\ Get
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<fpc, tran, serr, ierr, fjob, left, ferr>>
    /\ UNCHANGED <<epc, err>> /\ UNCHANGED ghostVars

\* the get that finds the list empty ends the drain
EFDrained ==
    /\ epc = "drain" /\ used = 0
    /\ epc' = "exiting"
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED fVars /\ UNCHANGED <<used, err>> /\ UNCHANGED ghostVars

\* the end of unload_extractor_thread: error_occurred, then wake_up_adders () (a broadcast of m_not_full under
\* m_cs_lock); the fetchers that filled the list after the drain sleep in add (), and only this wakes them
EFExit ==
    /\ epc = "exiting"
    /\ epc' = "exit" /\ err' = TRUE
    /\ woken' = IF Mutant = "no_failure_wake" THEN woken ELSE Broadcast(woken)
    /\ UNCHANGED sessVars /\ UNCHANGED poolVars /\ UNCHANGED <<fpc, tran, serr, ierr, fjob, left, ferr>>
    /\ UNCHANGED used /\ UNCHANGED ghostVars

ExtFail == EFDrain \/ EFDrained \/ EFExit

Done == spc = "left" /\ UNCHANGED vars

Sess == SExport \/ SCreate \/ SStartWait \/ SPlan \/ SSelf \/ SBusyWait \/ SClassEnd \/ SStop \/ SJoin \/ SEnd \/ SLeave
Fetcher(f) == FAssign(f) \/ FImport(f) \/ FStarted(f) \/ FWait(f) \/ FTest(f) \/ FFetch(f) \/ FAdd(f) \/ FAddCheck(f) \/ FAddWake(f)
              \/ FReport(f)
              \/ FExit(f)

Next == Sess \/ (\E f \in F : Fetcher(f)) \/ EDrain \/ EFail \/ ExtFail \/ Done

Spec == Init /\ [][Next]_vars

\* the session's thread and the fetchers are fair; the extractors take areas off the list while they live, an
\* extractor failure is not forced, and a failing extractor goes on to its end
FairSpec == Spec /\ WF_vars(Sess) /\ (\A f \in F : WF_vars(Fetcher(f))) /\ WF_vars(EDrain) /\ WF_vars(ExtFail)

-------------------------------------------------------------------------------
(* properties *)

TypeOK ==
    /\ spc \in {"export", "create", "startwait", "plan", "self", "busywait", "classend", "stop", "join", "end",
                "leave", "left"}
    /\ snext \in {"classes", "end", "leave"}
    /\ created \in 0 .. N /\ pool \in BOOLEAN /\ cls \in 1 .. (K + 1)
    /\ fpc \in [F -> {"none", "assign", "import", "started", "wait", "fetch", "fetching", "add", "addwait", "addsleep", "report",
                      "exit",
                      "end"}]
    /\ tran \in [F -> {"none", "own", "imported", "freed"}]
    /\ serr \in [F -> BOOLEAN] /\ ierr \in [F -> BOOLEAN]
    /\ nstarted \in 0 .. N /\ job \in 0 .. K /\ nbusy \in 0 .. N /\ nactive \in 0 .. N /\ quit \in BOOLEAN
    /\ ferrOf \in F \cup {NoSlot}
    /\ fjob \in [F -> 0 .. K] /\ left \in [F -> 0 .. PartAreas] /\ ferr \in [F -> BOOLEAN] /\ woken \in [F -> BOOLEAN]
    /\ used \in 0 .. Room /\ epc \in {"run", "drain", "exiting", "exit"} /\ err \in BOOLEAN
    /\ parts \in [Jobs -> [F -> 0 .. 1]] /\ nactOf \in [Jobs -> 0 .. N]
    /\ failedJob \in [Jobs -> BOOLEAN] /\ reported \in [Jobs -> BOOLEAN] /\ badSnap \in BOOLEAN

Busy == {"fetch", "fetching", "add", "addwait", "addsleep", "report"}

\* C6: no fetcher takes a step after the session's thread left the unload: every thread it created has ended
NoFetcherAfterRun == spc = "left" => \A f \in F : fpc[f] \in {"none", "end"}
\* C7: no fetcher's transaction is left when the session's thread leaves
NoTranLeft == spc = "left" => \A f \in F : tran[f] \in {"none", "freed"}
\* C8: every fetch of a fetcher reads the session's snapshot
OneSnapshot == ~badSnap
\* C9: a fetcher reads only the class of the job the session's thread is waiting for
ClassBound == \A f \in F : fpc[f] \in Busy => spc = "busywait" /\ fjob[f] = job
\* C10: each fetcher of a job reads its part once, a slot above the job's fetchers none; when the session's thread
\* is past the job every part of it was read
OnePart ==
    /\ \A j \in Jobs, f \in F : f >= nactOf[j] => parts[j][f] = 0
    /\ \A j \in Jobs : (j < job \/ (j = job /\ spc # "busywait")) => \A f \in F : f < nactOf[j] => parts[j][f] = 1
\* C11: a job a fetcher's part failed in comes back to the session's thread with an error
ErrorKept == \A j \in Jobs : (failedJob[j] /\ (j < job \/ (j = job /\ spc # "busywait"))) => reported[j]
\* C12: the unload ends on every path
Ends == <>(spc = "left")

\* the shape of the protocol: the conjuncts the claims rest on
Shape ==
    /\ \A f \in F : fpc[f] = "none" <=> f >= created
    /\ \A f \in F : fpc[f] \in {"assign"} => tran[f] = "none" /\ ~serr[f] /\ ~ierr[f]
    /\ \A f \in F : fpc[f] = "import" => tran[f] = "own" /\ ~serr[f] /\ ~ierr[f]
    /\ \A f \in F : serr[f] => tran[f] \in {"none", "freed"} /\ ~ierr[f]
    /\ \A f \in F : ierr[f] => tran[f] \in {"own", "freed"}
    /\ \A f \in F : fpc[f] \in {"wait"} \cup Busy => tran[f] = "imported" /\ ~serr[f] /\ ~ierr[f]
    /\ \A f \in F : fpc[f] = "end" => tran[f] \in {"none", "freed"}
    /\ \A f \in F : fpc[f] = "none" => tran[f] = "none" /\ ~serr[f] /\ ~ierr[f] /\ fjob[f] = 0
    /\ spc \in {"end", "leave", "left"} => \A f \in F : fpc[f] \in {"none", "end"}
    /\ \A f \in F : fpc[f] \in {"exit", "end"} => serr[f] \/ ierr[f] \/ quit
    /\ \A f \in F : tran[f] = "freed" => fpc[f] = "end"
    /\ \A f \in F : fpc[f] = "exit" /\ ~serr[f] => tran[f] \in {"own", "imported"}
    /\ \A f \in F : fpc[f] \in {"started", "exit"} /\ ~serr[f] /\ ~ierr[f] => tran[f] = "imported"
    /\ \A f \in F : fpc[f] \in {"started", "exit"} /\ ierr[f] => tran[f] = "own"
    /\ \A f \in F : fpc[f] \in {"started", "exit"} /\ serr[f] => tran[f] = "none"
    /\ nstarted = Cardinality({f \in F : fpc[f] \in {"wait", "exit", "end"} \cup Busy})
    /\ spc \in {"plan", "self", "busywait", "classend"} /\ pool => nstarted = N /\ created = N /\ ~quit
    /\ spc \in {"plan", "self", "busywait", "classend"} /\ pool =>
            \A f \in F : fpc[f] \in {"wait"} \cup Busy
    /\ spc \in {"plan", "self", "busywait", "classend"} /\ ~pool => \A f \in F : fpc[f] \in {"none", "end"}
    /\ spc \in {"export", "create", "startwait"} => ~pool /\ ~quit /\ job = 0
    /\ spc \in {"create", "startwait"} \/ spc = "export" => cls = 1
    /\ spc = "export" => created = 0
    /\ spc = "busywait" => pool /\ job \in Jobs /\ nactive = nactOf[job] /\ nactive \in 2 .. N
    /\ \A j \in Jobs : j <= job => nactOf[j] \in 2 .. N
    /\ job <= cls /\ (spc \notin {"busywait", "classend"} => job < cls)
    /\ spc \in {"plan", "self", "busywait", "classend"} => cls <= K
    /\ spc \in {"stop", "join"} /\ snext = "classes" => cls = 1 /\ job = 0
    /\ job > 0 => created = N /\ nstarted = N
    /\ spc = "busywait" => nbusy = Cardinality({f \in F : f < nactive /\ (fpc[f] \in Busy \/ fjob[f] # job)})
    /\ spc = "busywait" => \A f \in F : fpc[f] \in Busy => f < nactive
    /\ spc # "busywait" => nbusy = 0 /\ \A f \in F : fpc[f] \notin Busy
    /\ \A f \in F : fjob[f] <= job
    /\ spc \in {"plan", "self", "classend", "stop", "join", "end", "leave", "left"} /\ job \in Jobs =>
            \A f \in F : f < nactOf[job] => fjob[f] = job
    /\ ferrOf # NoSlot => spc = "busywait" /\ failedJob[job]
    /\ spc = "busywait" => ~reported[job]
    /\ spc = "busywait" /\ failedJob[job] => \E f \in F : f < nactive /\ fjob[f] = job /\ ferr[f]
    /\ spc = "busywait" => \A f \in F : fjob[f] = job /\ fpc[f] = "wait" /\ ferr[f] => ferrOf # NoSlot
    /\ \A f \in F : ferr[f] /\ fpc[f] \in Busy => fjob[f] = job
    /\ \A f \in F : ferr[f] /\ fpc[f] \in Busy => failedJob[job] /\ err
    /\ \A f \in F : fpc[f] \in {"fetching", "add", "addwait", "addsleep"} => left[f] > 0
    /\ \A j \in Jobs : j > job => nactOf[j] = 0 /\ ~failedJob[j] /\ ~reported[j] /\ \A f \in F : parts[j][f] = 0
    /\ \A f \in F : fpc[f] \in Busy \/ (spc = "busywait" /\ f < nactive /\ fjob[f] # job) => parts[job][f] = 0
    /\ spc = "busywait" => \A f \in F : f < nactive /\ fjob[f] = job /\ fpc[f] = "wait" => parts[job][f] = 1
    /\ pool /\ quit => spc = "join"
    /\ spc \in {"join"} => quit
    /\ epc = "exit" => err
    /\ epc # "run" => spc \in {"busywait", "classend"}
    /\ spc \notin {"busywait", "classend"} => used = 0

IndInv ==
    /\ TypeOK
    /\ NoFetcherAfterRun
    /\ NoTranLeft
    /\ OneSnapshot
    /\ ClassBound
    /\ OnePart
    /\ ErrorKept
    /\ Shape

\* witnesses
NotDoneWithPool == ~(spc = "left" /\ job = K /\ ~err)
NotAddWaited == \A f \in F : fpc[f] # "addsleep"
NotWokenByError == ~(\E f \in F : fpc[f] = "addsleep" /\ woken[f] /\ err)
NotFallback == ~(spc = "plan" /\ ~pool /\ snext = "classes" /\ created > 0)
NotImportFailEnd == ~(spc = "left" /\ \E f \in F : ierr[f])
NotGiveUp == ~(spc = "left" /\ snext = "leave" /\ created = N /\ quit)
NotIdleSkip == ~(\E j \in Jobs : nactOf[j] > 1 /\ nactOf[j] < N /\ j < job)
NotErrorReported == ~(\E j \in Jobs : reported[j])
\* the run of the liveness cfg to its end, the pool used for the class: the path test of that cfg
NotFinished == ~(spc = "left" /\ job > 0)

\* @type: () => Bool;
CInit == N = 2 /\ K = 2 /\ Room = 1 /\ PartAreas = 2 /\ Mutant = "none"
===============================================================================
