------------------------------ MODULE UnloadLend ------------------------------
(* unloaddb --thread-count inside the server (map ticket #668): the session's thread fetches the rows of a class
   and lends its run (the frame of process_class, the run structures, the class structure of its workspace) to
   extractor threads and a writer thread, which are server threads it starts and joins for each class. When the
   list of fetched areas is full the session's thread prints the area it fetched itself, as an extractor does.
   MAP.md has the claims and the code each action is read from. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    Ext,
    \* @type: Set(Int);
    Areas,     \* the copy areas the class has
    \* @type: Int;
    Max,       \* copyarea_list m_max
    \* @type: Int;
    QMax,      \* the write block queue's room
    \* @type: Int;
    Keep,      \* the areas a text_output holds before it must queue its block
    \* @type: Int;
    MidMax,    \* the blocks an extractor queues while it prints one area
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Str;
    spc,        \* the session's thread
    \* @type: Str -> Str;
    epc,        \* an extractor thread; "none" before it is created
    \* @type: Str;
    wpc,        \* the writer thread; "none" before it is created
    \* @type: Set(Str);
    joined,     \* the extractors the session's thread joined
    \* @type: Str;
    cur,        \* the extractor whose rest the session's thread is flushing, "none"
    \* @type: Int -> Str;
    loc,        \* an area's rows: "none" (not fetched), "list", an extractor's name (its desc object or its
                \* text_output), "sess" (the session thread's text_output), "q", "file", "lost"
    \* @type: Bool;
    signaled,
    \* @type: Bool;
    broadcasted,
    \* @type: Bool;
    extTerm,    \* extractor_thread_proc_terminate
    \* @type: Bool;
    wrTerm,     \* writer_thread_proc_terminate
    \* @type: Bool;
    err,        \* error_occurred
    \* @type: Str -> Bool;
    eerr,       \* an extractor's thr_ret is an error
    \* @type: Bool;
    werr,       \* the writer's thr_ret is an error
    \* @type: Str -> Int;
    hold,       \* the area an extractor is printing, 0 for none
    \* @type: Str -> Int;
    mid,        \* the blocks it queued while printing that area
    \* @type: Int;
    shold,      \* the area the session's thread is printing itself, 0 for none
    \* @type: Int;
    smid,       \* the blocks it queued while printing that area
    \* @type: Int;
    qb,         \* blocks in the write queue; a block holds the rows of one area or more
    \* @type: Bool;
    frame,      \* the session's thread is still in process_class: what it lends is there
    \* @type: Bool;
    faulted,    \* ghost: a fault was taken
    \* @type: Bool;
    uaf,        \* ghost: a thread ran on what the session's thread no longer lends
    \* @type: Bool;
    capBad      \* ghost: a thread wrote the tool's output itself

vars == <<spc, epc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
          faulted, uaf, capBad, hold, mid, shold, smid>>

At(x) == {a \in Areas : loc[a] = x}
Used == Cardinality(At("list"))
\* @type: (Set(Int), Str) => Int -> Str;
Move(S, x) == [a \in Areas |-> IF a \in S THEN x ELSE loc[a]]
Created == {e \in Ext : epc[e] # "none"}
\* the extractors are named in the order process_class creates them (server_threads[0], [1]); the cfgs use e1, e2
Rank(e) == IF e = "e1" THEN 1 ELSE IF e = "e2" THEN 2 ELSE 3

Init ==
    /\ spc = "create" /\ epc = [e \in Ext |-> "none"] /\ wpc = "none" /\ joined = {} /\ cur = "none"
    /\ loc = [a \in Areas |-> "none"] /\ signaled = FALSE /\ broadcasted = FALSE /\ extTerm = FALSE
    /\ wrTerm = FALSE /\ err = FALSE /\ eerr = [e \in Ext |-> FALSE] /\ werr = FALSE
    /\ qb = 0 /\ frame = TRUE /\ faulted = FALSE /\ uaf = FALSE /\ capBad = FALSE
    /\ hold = [e \in Ext |-> 0] /\ mid = [e \in Ext |-> 0] /\ shold = 0 /\ smid = 0

-------------------------------------------------------------------------------
(* the session's thread: process_class, unload_fetcher *)

\* pthread_create of an extractor; a failure stops the creation with error_occurred
SCreate(e) ==
    /\ spc = "create" /\ epc[e] = "none" /\ \A x \in Ext : Rank(x) < Rank(e) => epc[x] # "none"
    /\ epc' = [epc EXCEPT ![e] = "loop"]
    /\ UNCHANGED <<spc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, uaf, capBad>>
SCreateFail ==
    /\ spc = "create" /\ Created # Ext
    /\ err' = TRUE /\ faulted' = TRUE
    /\ spc' = IF Mutant = "create_fail_exit" THEN "leave" ELSE "wcreate"
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, eerr, werr, qb, frame, uaf,
                   capBad>>
SCreated ==
    /\ spc = "create" /\ Created = Ext /\ spc' = "wcreate"
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, uaf, capBad>>
\* pthread_create of the writer, or its failure
SCreateWriter ==
    /\ spc = "wcreate" /\ spc' = "fetch"
    /\ \/ wpc' = "loop" /\ UNCHANGED <<err, faulted>>
       \/ err' = TRUE /\ faulted' = TRUE /\ UNCHANGED wpc
    /\ UNCHANGED <<epc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, eerr, werr, qb, frame, uaf,
                   capBad>>

\* unload_fetcher's loop test: no error_occurred, and more to fetch as far as the last fetch told
SFetchTest ==
    /\ spc = "fetch"
    /\ IF err THEN spc' = "term"
       ELSE IF At("none") # {} THEN spc' = "fetching" ELSE spc' \in {"fetching", "term"}
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, uaf, capBad>>
\* locator_fetch_all: an area, or no more objects, or an error, or what the fetcher throws
SFetch ==
    /\ spc = "fetching"
    /\ \/ spc' = (IF At("none") # {} THEN "add" ELSE "term") /\ UNCHANGED <<err, faulted>>
       \/ err' = TRUE /\ faulted' = TRUE
          /\ spc' = IF Mutant = "no_join_on_throw" THEN "leave" ELSE "term"
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, eerr, werr, qb, frame, uaf,
                   capBad>>
\* copyarea_list::add under m_cs_lock: the area is linked when the list has room and no thread failed ...
SAdd ==
    /\ spc = "add" /\ Used < Max /\ ~err
    /\ \E a \in At("none") : loc' = Move({a}, "list")
    /\ spc' = "signal"
    /\ UNCHANGED <<epc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, uaf, capBad, shold, smid>>
\* ... is dropped after error_occurred (another thread failed and reports it): the session's thread stops fetching ...
SAddFail ==
    /\ spc = "add" /\ Used < Max /\ err
    /\ spc' = "term"
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, uaf, capBad, shold, smid>>
\* ... and stays with the session's thread when it is full: it prints the area itself (the same lock section)
SSelf ==
    /\ spc = "add" /\ Used >= Max /\ Mutant # "self_waits"
    /\ \E a \in At("none") : loc' = Move({a}, "sess") /\ shold' = a
    /\ smid' = 0 /\ spc' = "sprint"
    /\ UNCHANGED <<epc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, uaf, capBad>>
\* unload_printer on the session's thread: the rows join its own text_output, or an error ends the fetch loop
SSelfPrint ==
    /\ spc = "sprint" /\ shold' = 0 /\ UNCHANGED <<qb, smid>>
    /\ \/ spc' = "senq" /\ UNCHANGED <<faulted, loc>>
       \/ spc' = "sfail" /\ faulted' = TRUE /\ (loc' = loc \/ loc' = Move({shold}, "lost"))
    /\ UNCHANGED <<epc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, frame, uaf,
                   capBad>>
\* unload_fetcher after the loop an error left: error_occurred = true
SSelfFail ==
    /\ spc = "sfail" /\ err' = TRUE /\ faulted' = TRUE /\ spc' = "term"
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, eerr, werr, qb, frame, uaf,
                   capBad, shold, smid>>
\* text_print_request_flush in the middle of the area, as EFlushMid
SSelfFlushMid ==
    /\ spc = "sprint"
    /\ \/ qb < QMax /\ smid < MidMax /\ qb' = qb + 1 /\ loc' = Move(At("sess") \ {shold}, "q")
          /\ smid' = smid + 1 /\ UNCHANGED <<spc, shold>>
       \/ qb >= QMax /\ err /\ Mutant # "enq_no_err_check"
          /\ loc' = Move(At("sess"), "lost") /\ shold' = 0 /\ spc' = "sfail" /\ UNCHANGED <<qb, smid>>
    /\ UNCHANGED <<epc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, frame, faulted,
                   uaf, capBad>>
\* text_print_request_flush after the area's last row, as EEnq; then the next fetch
SSelfEnq ==
    /\ spc = "senq"
    /\ \/ Cardinality(At("sess")) < Keep /\ spc' = "fetch" /\ UNCHANGED <<qb, loc>>
       \/ qb < QMax /\ qb' = qb + 1 /\ loc' = Move(At("sess"), "q") /\ spc' = "fetch"
       \/ qb >= QMax /\ err /\ Mutant # "enq_no_err_check"
          /\ loc' = Move(At("sess"), "lost") /\ spc' = "sfail" /\ UNCHANGED qb
    /\ UNCHANGED <<epc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, frame, faulted,
                   uaf, capBad, shold, smid>>
\* signaled = true and pthread_cond_signal under g_uci->mtx
SSignal ==
    /\ spc = "signal" /\ signaled' = TRUE /\ spc' = "fetch"
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame, faulted,
                   uaf, capBad>>
\* extractor_thread_proc_terminate = true
STerm ==
    /\ spc = "term" /\ extTerm' = TRUE /\ spc' = "bcast"
    /\ wrTerm' = (Mutant = "writer_first")
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, broadcasted, err, eerr, werr, qb, frame, faulted, uaf,
                   capBad>>
\* broadcasted = true and pthread_cond_broadcast under g_uci->mtx
SBroadcast ==
    /\ spc = "bcast" /\ spc' = "join"
    /\ broadcasted' = (Mutant # "no_broadcast")
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, extTerm, wrTerm, err, eerr, werr, qb, frame, faulted,
                   uaf, capBad>>
\* pthread_join of an extractor that was created ...
\* pthread_join of server_threads[0], [1], ... in turn: it returns for the next one created once that one ended
SJoin(e) ==
    /\ spc = "join" /\ e \in Created \ joined /\ epc[e] = "done"
    /\ \A x \in Created \ joined : Rank(e) <= Rank(x)
    /\ joined' = joined \cup {e} /\ cur' = e /\ spc' = "rest"
    /\ UNCHANGED <<epc, wpc, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame, faulted,
                   uaf, capBad>>
\* ... and text_print_request_flush (force) of what its text_output still holds: queued, or given up on an error
SRest ==
    /\ spc = "rest"
    /\ IF At(cur) = {}
       THEN spc' = "join" /\ cur' = "none" /\ UNCHANGED <<loc, qb>>
       ELSE IF qb < QMax
            THEN qb' = qb + 1 /\ loc' = Move(At(cur), "q") /\ UNCHANGED <<spc, cur>>
            ELSE err /\ Mutant # "enq_no_err_check" /\ loc' = Move(At(cur), "lost") /\ UNCHANGED <<spc, cur, qb>>
    /\ UNCHANGED <<epc, wpc, joined, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, frame, faulted, uaf,
                   capBad>>
\* text_print_request_flush (force) of what the session thread's own text_output still holds, after the joins
SSelfRest ==
    /\ spc = "join" /\ joined = Created /\ At("sess") # {} /\ Mutant # "no_session_rest"
    /\ \/ qb < QMax /\ qb' = qb + 1 /\ loc' = Move(At("sess"), "q")
       \/ qb >= QMax /\ err /\ Mutant # "enq_no_err_check" /\ loc' = Move(At("sess"), "lost") /\ UNCHANGED qb
    /\ UNCHANGED <<spc, epc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, frame,
                   faulted, uaf, capBad>>
\* writer_thread_proc_terminate = true after every extractor is joined and every rest is queued
SWriterTerm ==
    /\ spc = "join" /\ joined = Created /\ (At("sess") = {} \/ Mutant = "no_session_rest")
    /\ wrTerm' = TRUE /\ spc' = "wjoin"
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, err, eerr, werr, qb, frame, faulted,
                   uaf, capBad>>
\* pthread_join of the writer when it was created
SJoinWriter ==
    /\ spc = "wjoin" /\ wpc \in {"none", "done"} /\ spc' = "leave"
    \* after error_occurred the writer stopped, and discard_write_blk_queue () frees what the extractors queued after it
    /\ IF err THEN qb' = 0 /\ loc' = Move(At("q"), "lost") ELSE UNCHANGED <<qb, loc>>
    /\ UNCHANGED <<epc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, frame,
                   faulted, uaf, capBad>>
\* process_class returns or throws: its frame, and at the request's end the run structures, are gone
SLeave ==
    /\ spc = "leave" /\ frame' = FALSE /\ spc' = "done"
    /\ UNCHANGED <<epc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb,
                   faulted, uaf, capBad>>

-------------------------------------------------------------------------------
(* an extractor thread: unload_server_thread, unload_extractor_thread, unload_printer *)

\* every step of a thread reads what the session's thread lends
Lent == uaf' = (uaf \/ ~frame)

\* while (extractor_thread_proc_terminate == false)
ELoop(e) ==
    /\ epc[e] = "loop" /\ Lent
    /\ epc' = [epc EXCEPT ![e] = IF extTerm THEN "drain" ELSE "get"]
    /\ UNCHANGED <<spc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, capBad>>
\* copyarea_list::get under m_cs_lock, in the loop and in the drain after it; a drain after an error only frees
EGet(e) ==
    /\ epc[e] \in {"get", "drain"} /\ Lent
    /\ IF At("list") # {}
       THEN \E a \in At("list") :
               IF epc[e] = "drain" /\ eerr[e]
               THEN loc' = Move({a}, "lost") /\ UNCHANGED <<epc, hold>>
               ELSE /\ loc' = Move({a}, e) /\ hold' = [hold EXCEPT ![e] = a]
                    /\ epc' = [epc EXCEPT ![e] = IF epc[e] = "get" THEN "print" ELSE "dprint"]
       ELSE UNCHANGED <<loc, hold>> /\ epc' = [epc EXCEPT ![e] = IF epc[e] = "get" THEN "recheck" ELSE "exit"]
    /\ mid' = [mid EXCEPT ![e] = 0]
    /\ UNCHANGED <<spc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, capBad>>
\* else if (extractor_thread_proc_terminate == false)
ERecheck(e) ==
    /\ epc[e] = "recheck" /\ Lent
    /\ epc' = [epc EXCEPT ![e] = IF extTerm THEN "loop" ELSE "wait"]
    /\ UNCHANGED <<spc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, capBad>>
\* the wait under g_uci->mtx ends when signaled or broadcasted is set, and takes the signal
EWake(e) ==
    /\ epc[e] = "wait" /\ (signaled \/ broadcasted) /\ Lent
    /\ signaled' = FALSE /\ epc' = [epc EXCEPT ![e] = "loop"]
    /\ UNCHANGED <<spc, wpc, joined, cur, loc, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame, faulted,
                   capBad>>
\* unload_printer of an area: its rows join the thread's text_output, or an error ends the loop; what the thread
\* prints about the error goes into its own text. The area that failed leaves rows in the text or, failing before
\* its first row, none
EPrint(e) ==
    /\ epc[e] \in {"print", "dprint"} /\ Lent
    /\ hold' = [hold EXCEPT ![e] = 0] /\ UNCHANGED mid
    /\ \/ epc' = [epc EXCEPT ![e] = IF epc[e] = "print" THEN "enq" ELSE "denq"]
          /\ UNCHANGED <<eerr, faulted, capBad, loc>>
       \/ eerr' = [eerr EXCEPT ![e] = TRUE] /\ faulted' = TRUE
          /\ capBad' = (capBad \/ Mutant = "thread_prints")
          /\ epc' = [epc EXCEPT ![e] = "drain"]
          /\ (loc' = loc \/ loc' = Move({hold[e]}, "lost"))
    /\ UNCHANGED <<spc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, werr, qb, frame>>
\* text_print_request_flush after a row that is not the area's last: the block, which holds the rows of the areas
\* before and a part of this one, is queued; a full queue is retried until error_occurred
EFlushMid(e) ==
    /\ epc[e] \in {"print", "dprint"} /\ Lent
    /\ \/ qb < QMax /\ mid[e] < MidMax /\ qb' = qb + 1 /\ loc' = Move(At(e) \ {hold[e]}, "q")
          /\ mid' = [mid EXCEPT ![e] = mid[e] + 1] /\ UNCHANGED <<eerr, epc, hold>>
       \/ qb >= QMax /\ err /\ Mutant # "enq_no_err_check"
          /\ eerr' = [eerr EXCEPT ![e] = TRUE] /\ loc' = Move(At(e), "lost") /\ hold' = [hold EXCEPT ![e] = 0]
          /\ epc' = [epc EXCEPT ![e] = "drain"] /\ UNCHANGED <<qb, mid>>
    /\ UNCHANGED <<spc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, werr, frame, faulted,
                   capBad>>
\* text_print_request_flush after the area's last row: the block stays in text_output for the next rows while it
\* has room, or is queued; a full queue is retried until error_occurred
EEnq(e) ==
    /\ epc[e] \in {"enq", "denq"} /\ Lent
    /\ \/ Cardinality(At(e)) < Keep /\ UNCHANGED <<qb, loc, eerr>>
          /\ epc' = [epc EXCEPT ![e] = IF epc[e] = "enq" THEN "loop" ELSE "drain"]
       \/ qb < QMax /\ qb' = qb + 1 /\ loc' = Move(At(e), "q") /\ UNCHANGED eerr
          /\ epc' = [epc EXCEPT ![e] = IF epc[e] = "enq" THEN "loop" ELSE "drain"]
       \/ qb >= QMax /\ err /\ Mutant # "enq_no_err_check"
          /\ eerr' = [eerr EXCEPT ![e] = TRUE] /\ loc' = Move(At(e), "lost") /\ UNCHANGED qb
          /\ epc' = [epc EXCEPT ![e] = "drain"]
    /\ UNCHANGED <<spc, wpc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, werr, frame, faulted,
                   capBad>>
\* if (thr_ret != NO_ERROR) error_occurred = true; the thread ends
EExit(e) ==
    /\ epc[e] = "exit" /\ Lent
    /\ err' = (err \/ eerr[e]) /\ epc' = [epc EXCEPT ![e] = "done"]
    /\ UNCHANGED <<spc, wpc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, eerr, werr, qb, frame,
                   faulted, capBad>>

-------------------------------------------------------------------------------
(* the writer thread: unload_writer_thread, flushing_write_blk_queue *)

WLoop ==
    /\ wpc = "loop" /\ Lent
    /\ wpc' = IF wrTerm THEN "final" ELSE "flush"
    /\ UNCHANGED <<spc, epc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, capBad>>
\* the areas a block may hold (a definition of its own: a recorded run's check replaces it, UnloadLendTrace.tla)
BlockSets == SUBSET At("q")
\* a block (the rows of some of the queue's areas) is dequeued and written, or the write fails
WFlush ==
    /\ wpc \in {"flush", "final"} /\ Lent
    /\ IF qb > 0
       THEN \E S \in BlockSets :
               /\ (qb = 1 => S = At("q"))
               /\ qb' = qb - 1
               /\ \/ loc' = Move(S, "file") /\ UNCHANGED <<wpc, werr, faulted>>
                  \/ loc' = Move(S, "lost") /\ werr' = TRUE /\ faulted' = TRUE /\ wpc' = "exit"
       \* no_wterm_wake: the predicate loop runs under the queue's lock, so a wait that starts after the flag is set
       \* returns at once (`wait_not_empty`); only a writer asleep before the flag misses the wake
       ELSE wpc' = (IF wpc = "final" THEN "exit" ELSE IF wrTerm /\ Mutant = "no_wterm_wake" THEN "loop" ELSE "wait")
            /\ UNCHANGED <<qb, loc, werr, faulted>>
    /\ UNCHANGED <<spc, epc, joined, cur, signaled, broadcasted, extTerm, wrTerm, err, eerr, frame, capBad>>
\* wait_write_blk_queue: the condition wait of an empty queue until a block is queued (enqueue signals) or
\* writer_thread_proc_terminate is set and wake_up_write_blk_queue broadcasts; the predicate loop is under the queue's
\* lock, so a wait that starts after the flag is set does not sleep
WWait ==
    /\ wpc = "wait" /\ Lent
    /\ qb > 0 \/ (wrTerm /\ Mutant # "no_wterm_wake")
    /\ wpc' = "loop"
    /\ UNCHANGED <<spc, epc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, err, eerr, werr, qb, frame,
                   faulted, capBad>>
WExit ==
    /\ wpc = "exit" /\ Lent
    /\ err' = (err \/ werr) /\ wpc' = "done"
    /\ UNCHANGED <<spc, epc, joined, cur, loc, signaled, broadcasted, extTerm, wrTerm, eerr, werr, qb, frame,
                   faulted, capBad>>

Terminated ==
    /\ spc = "done" /\ wpc \in {"none", "done"} /\ \A e \in Ext : epc[e] \in {"none", "done"}
    /\ UNCHANGED vars

SNext ==
  /\ UNCHANGED <<hold, mid>>
  /\
    \/ SAdd \/ SAddFail \/ SSelf \/ SSelfPrint \/ SSelfFail \/ SSelfFlushMid \/ SSelfEnq
    \/ /\ UNCHANGED <<shold, smid>>
       /\ \/ SCreateFail \/ SCreated \/ SCreateWriter \/ SFetchTest \/ SFetch \/ SSignal \/ STerm \/ SBroadcast
          \/ SRest \/ SSelfRest \/ SWriterTerm \/ SJoinWriter \/ SLeave
          \/ \E e \in Ext : SCreate(e) \/ SJoin(e)
ENext(e) ==
    /\ UNCHANGED <<shold, smid>>
    /\ \/ EGet(e) \/ EPrint(e) \/ EFlushMid(e)
       \/ (ELoop(e) \/ ERecheck(e) \/ EWake(e) \/ EEnq(e) \/ EExit(e)) /\ UNCHANGED <<hold, mid>>
WNext == (WLoop \/ WFlush \/ WWait \/ WExit) /\ UNCHANGED <<hold, mid, shold, smid>>

Next == SNext \/ WNext \/ Terminated \/ \E e \in Ext : ENext(e)

Spec == Init /\ [][Next]_vars
\* every thread runs when it can (the scheduler); an extractor that can queue its block does so in the end
FairSpec ==
    /\ Spec /\ WF_vars(SNext) /\ WF_vars(WNext)
    /\ \A e \in Ext : WF_vars(ENext(e)) /\ SF_vars(EEnq(e) /\ qb' # qb /\ UNCHANGED <<hold, mid, shold, smid>>)

-------------------------------------------------------------------------------
EPcs == {"none", "loop", "get", "recheck", "wait", "print", "enq", "drain", "dprint", "denq", "exit", "done"}
Locs == {"none", "list", "sess", "q", "file", "lost"} \cup Ext

TypeOK ==
    /\ spc \in {"create", "wcreate", "fetch", "fetching", "add", "signal", "sprint", "senq", "sfail", "term", "bcast", "join",
                "rest", "wjoin", "leave", "done"}
    /\ epc \in [Ext -> EPcs]
    /\ wpc \in {"none", "loop", "flush", "wait", "final", "exit", "done"}
    /\ joined \in SUBSET Ext
    /\ cur \in Ext \cup {"none"}
    /\ loc \in [Areas -> Locs]
    /\ signaled \in BOOLEAN /\ broadcasted \in BOOLEAN /\ extTerm \in BOOLEAN /\ wrTerm \in BOOLEAN
    /\ err \in BOOLEAN /\ werr \in BOOLEAN
    /\ eerr \in [Ext -> BOOLEAN]
    /\ qb \in 0..QMax
    /\ frame \in BOOLEAN /\ faulted \in BOOLEAN /\ uaf \in BOOLEAN /\ capBad \in BOOLEAN
    /\ hold \in [Ext -> Areas \cup {0}]
    /\ mid \in [Ext -> 0..3] /\ \A e \in Ext : mid[e] <= MidMax
    /\ shold \in Areas \cup {0} /\ smid \in 0..3 /\ smid <= MidMax

\* C1: no thread runs on what the session's thread lent after it left process_class
NoUseAfterLend == ~uaf
\* C2: when the session's thread leaves, every thread it created has ended
NoThreadLeft == ~frame => (wpc \in {"none", "done"} /\ \A e \in Ext : epc[e] \in {"none", "done"})
\* C3: without an error every area's rows are in the object file when the class is done
AllWritten == (spc = "done" /\ ~faulted) => \A a \in Areas : loc[a] = "file"
\* C4: the tool's output is written by the session's thread only
CaptureBySession == ~capBad
\* C5: the class ends on every path
Ends == <>(spc = "done")
\* the run of a liveness cfg to its end, the path its unit test follows (cubrid-unit-test, TLA+ spec to unit test)
Finished == spc = "done"
NotFinished == ~Finished
\* Path generation only (cubrid-unit-test): the model joins the created extractors in any order; process_class joins
\* them in the order it created them (by index). A cfg whose path the code must follow adds ACTION_CONSTRAINT
\* Followable: the extractors are created and joined in the order of their names.
Followable ==
    \/ Ext # {"e1", "e2"}
    \/ /\ (epc["e2"] = "none" /\ epc'["e2"] # "none") => epc["e1"] # "none"
       /\ (cur' = "e2" /\ cur # "e2") => ("e1" \in joined \/ epc["e1"] = "none")

\* well-formedness the inductive check needs
SPast(S) == spc \in S
Shape ==
    /\ frame <=> spc # "done"
    /\ SPast({"create", "wcreate"}) => (wpc = "none" /\ \A a \in Areas : loc[a] = "none")
    /\ SPast({"create", "wcreate", "fetch", "fetching", "add", "signal", "sprint", "senq", "sfail", "term"}) => ~extTerm
    /\ SPast({"create", "wcreate", "fetch", "fetching", "add", "signal", "sprint", "senq", "sfail", "term", "bcast"})
          => (~broadcasted /\ joined = {})
    /\ SPast({"bcast", "join", "rest", "wjoin", "leave", "done"}) => extTerm
    /\ SPast({"join", "rest", "wjoin", "leave", "done"}) => broadcasted
    /\ SPast({"wjoin", "leave", "done"}) <=> wrTerm
    /\ SPast({"wjoin", "leave", "done"}) => joined = Created
    /\ SPast({"leave", "done"}) => wpc \in {"none", "done"}
    /\ joined \subseteq Created
    /\ \A e \in joined : epc[e] = "done"
    /\ (spc = "rest") <=> (cur # "none")
    /\ cur # "none" => cur \in joined
    /\ \A e \in Ext : epc[e] = "none" => (~eerr[e] /\ At(e) = {})
    /\ \A e \in Ext : (epc[e] \in {"print", "dprint", "enq", "denq"}) => At(e) # {}
    /\ \A e \in Ext : (epc[e] = "done" /\ eerr[e]) => err
    /\ \A e \in Ext : eerr[e] => faulted
    /\ (wpc = "done" /\ werr) => err
    /\ werr => (faulted /\ wpc \in {"exit", "done"})
    /\ err => faulted
    /\ wpc = "final" => wrTerm
    /\ \A e \in Ext : (epc[e] \in {"drain", "dprint", "denq", "exit", "done"}) => (extTerm \/ eerr[e])
    /\ (spc # "create" /\ Created # Ext) => err
    /\ (spc \notin {"create", "wcreate"} /\ wpc = "none") => err
    /\ At("q") # {} => qb > 0
    /\ SPast({"add"}) => At("none") # {}
    /\ \A e \in Ext : (epc[e] \in {"print", "dprint"}) <=> hold[e] # 0
    /\ \A e \in Ext : hold[e] # 0 => loc[hold[e]] = e
    /\ (spc = "sprint") <=> (shold # 0)
    /\ shold # 0 => loc[shold] = "sess"
    /\ spc = "senq" => At("sess") # {}
    /\ spc = "sfail" => faulted
    /\ Used <= Max
\* where the rows are when nothing failed: the conjuncts AllWritten rests on
Rows ==
    ~faulted =>
        /\ \A a \in Areas : loc[a] # "lost"
        /\ SPast({"term", "bcast", "join", "rest", "wjoin", "leave", "done"}) => At("none") = {}
        /\ (\E e \in Ext : epc[e] \in {"exit", "done"}) => At("list") = {}
        /\ \A e \in joined : e # cur => At(e) = {}
        /\ SPast({"wjoin", "leave", "done"}) => (At("list") = {} /\ At("sess") = {} /\ \A e \in Ext : At(e) = {})
        /\ (wpc \in {"exit", "done"}) => At("q") = {}
        /\ (wpc \in {"exit", "done"}) => wrTerm

IndInv ==
    /\ TypeOK
    /\ NoUseAfterLend
    /\ NoThreadLeft
    /\ AllWritten
    /\ CaptureBySession
    /\ Shape
    /\ Rows

\* witnesses
NotDoneClean == ~(spc = "done" /\ ~faulted)
NotDoneAfterWriterError == ~(spc = "done" /\ werr)
NotDoneAfterCreateFail == ~(spc = "done" /\ Created # Ext /\ Created # {})
NotDoneAfterExtractorError == ~(spc = "done" /\ \E e \in Ext : eerr[e])
NotWaited == \A e \in Ext : epc[e] # "wait"
NotSelf == spc # "sprint"
NotSelfRest == ~(spc = "join" /\ joined = Created /\ At("sess") # {})
NotSelfGivenUp == ~(spc = "senq" /\ qb >= QMax /\ err)
NotSelfMerged == Cardinality(At("sess")) <= 1
NotDoneAfterSelf == ~(spc = "done" /\ ~faulted /\ smid > 0)
NotRestGivenUp == ~(spc = "rest" /\ At(cur) # {} /\ qb >= QMax /\ err)
NotMerged == ~(\E e \in Ext : Cardinality(At(e)) > 1)

\* @type: () => Bool;
CInit ==
    /\ Ext = {"e1", "e2"} /\ Areas = {1, 2, 3} /\ Max \in 1..2 /\ QMax \in 1..2 /\ Keep \in 1..2
    /\ MidMax \in 0..1 /\ Mutant = "none"
===============================================================================
