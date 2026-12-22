---------------------------- MODULE PlanReclaim ----------------------------
(* Deleting a cached plan and freeing its memory (xasl_cache.c: xcache_entry_mark_deleted (), xcache_unfix (),
   xcache_free_deleted_stream (); lockfree_hashmap.hpp: list_delete (), reclaim (); lockfree_transaction_descriptor.cpp).
   A thread that walks the hash reads the texts of entries it has not fixed; one that fixed an entry reads its stream. *)
EXTENDS Integers, FiniteSets

CONSTANTS
  \* @type: Set(Str);
  Threads,
  \* @type: Set(Int);
  Entries,
  \* @type: Int;
  MaxId,      \* how many ids are drawn: bounds the run
  \* @type: Str;
  Mutant

Inf == 1000

VARIABLES
  \* @type: Int;
  g,          \* m_global_tranid
  \* @type: Str -> Int;
  pub,        \* m_tranid of each thread, Inf: no transaction
  \* @type: Str -> Int;
  tmp,        \* the global id a thread loaded and has not published
  \* @type: Int;
  minCache,   \* m_min_active_tranid
  \* @type: Str -> Str;
  pc,
  \* @type: Str -> Int;
  hold,       \* the entry a thread points to, 0: none
  \* @type: Str -> Set(Str);
  left,       \* threads its scan for the oldest reader has not read yet
  \* @type: Str -> Int;
  smin,       \* the minimum of its scan so far
  \* @type: Str -> Str;
  after,      \* where the scan returns to
  \* @type: Set(Int);
  linked,     \* entries in the hash
  \* @type: Int -> Int;
  fix,
  \* @type: Set(Int);
  marked,
  \* @type: Int -> Str;
  right,      \* who may delete the entry
  \* @type: Set(Int);
  stream,     \* entries whose stream is there
  \* @type: Set(Int);
  texts,      \* entries whose texts are there
  \* @type: Int -> Int;
  rid,        \* retire id, 0: not retired
  \* @type: Int -> Str;
  rby,
  \* @type: Str -> Bool;
  quiet,      \* nobody else had a transaction since this reclaim () began
  \* @type: Bool;
  bad,        \* freed memory was read, or something was freed twice
  \* @type: Bool;
  late        \* a quiet reclaim () left something it had retired

vars == <<g, pub, tmp, minCache, pc, hold, left, smin, after, linked, fix, marked, right, stream, texts, rid, rby, quiet, bad, late>>

PCs == {"idle", "publish", "walk", "read", "ended", "use", "unfix", "freestream", "e_load", "e_publish", "e_unlink", "e_draw",
        "e_repub", "e_list", "scan", "e_append", "r_draw", "r_repub", "r_list", "r_end"}

Init ==
  /\ g = 0 /\ minCache = 0
  /\ pub = [t \in Threads |-> Inf] /\ tmp = [t \in Threads |-> 0]
  /\ pc = [t \in Threads |-> "idle"] /\ hold = [t \in Threads |-> 0]
  /\ left = [t \in Threads |-> {}] /\ smin = [t \in Threads |-> Inf] /\ after = [t \in Threads |-> "idle"]
  /\ linked = Entries /\ fix = [e \in Entries |-> 0] /\ marked = {}
  /\ right = [e \in Entries |-> "none"] /\ stream = Entries /\ texts = Entries
  /\ rid = [e \in Entries |-> 0] /\ rby = [e \in Entries |-> "none"]
  /\ quiet = [t \in Threads |-> FALSE] /\ bad = FALSE /\ late = FALSE

Go(t, l) == pc' = [pc EXCEPT ![t] = l]
Hash == <<linked, fix, marked, right, stream>>
Mem == <<texts, rid, rby>>
Scan == <<left, smin, after, minCache>>
Ghost == <<quiet, bad, late>>
Publish(t, v) == /\ pub' = [pub EXCEPT ![t] = v]
                 /\ quiet' = [o \in Threads |-> IF o = t THEN quiet[o] ELSE FALSE]

(* start_tran (): the global id is loaded, then published *)
Load(t) == /\ pc[t] = "idle" /\ tmp' = [tmp EXCEPT ![t] = g] /\ Go(t, "publish")
           /\ UNCHANGED <<g, pub, hold, Scan, Hash, Mem, Ghost>>
Start(t) == /\ pc[t] = "publish" /\ Publish(t, tmp[t]) /\ Go(t, "walk")
            /\ UNCHANGED <<g, tmp, hold, Scan, Hash, Mem, bad, late>>
Find(t) ==
  /\ pc[t] = "walk"
  /\ \/ \E e \in linked : /\ hold' = [hold EXCEPT ![t] = e] /\ Go(t, "read")                 \* an iterator
                          /\ UNCHANGED <<pub, fix>>
     \/ \E e \in linked \ marked : /\ fix' = [fix EXCEPT ![e] = @ + 1]                       \* a lookup fixes and ends
                                   /\ hold' = [hold EXCEPT ![t] = e] /\ pub' = [pub EXCEPT ![t] = Inf] /\ Go(t, "use")
     \/ /\ pub' = [pub EXCEPT ![t] = Inf] /\ Go(t, "idle") /\ UNCHANGED <<hold, fix>>
  /\ UNCHANGED <<g, tmp, Scan, linked, marked, right, stream, Mem, Ghost>>
(* the iterator reads the texts, and leaves the entry or marks it as deleted: xcache_entry_mark_deleted () *)
Read(t) ==
  /\ pc[t] = "read"
  /\ LET e == hold[t] IN
     /\ bad' = (bad \/ e \notin texts)
     /\ \/ /\ hold' = [hold EXCEPT ![t] = 0] /\ pub' = [pub EXCEPT ![t] = Inf] /\ Go(t, "idle")
           /\ UNCHANGED <<marked, right>>
        \/ /\ e \notin marked /\ marked' = marked \cup {e}
           /\ IF fix[e] = 0
                THEN right' = [right EXCEPT ![e] = t] /\ Go(t, "freestream") /\ UNCHANGED <<hold, pub>>
                ELSE /\ hold' = [hold EXCEPT ![t] = 0] /\ pub' = [pub EXCEPT ![t] = Inf] /\ Go(t, "idle")
                     /\ UNCHANGED right
  /\ UNCHANGED <<g, tmp, Scan, linked, fix, stream, Mem, quiet, late>>
Use(t) == /\ pc[t] = "use" /\ bad' = (bad \/ hold[t] \notin stream \/ hold[t] \notin texts) /\ Go(t, "unfix")
          /\ UNCHANGED <<g, pub, tmp, hold, Scan, Hash, Mem, quiet, late>>
(* xcache_unfix (): the last one after the mark gets the right to delete *)
Unfix(t) ==
  /\ pc[t] = "unfix"
  /\ LET e == hold[t] IN
     /\ fix' = [fix EXCEPT ![e] = @ - 1]
     /\ IF fix[e] = 1 /\ e \in marked
          THEN right' = [right EXCEPT ![e] = t] /\ Go(t, "freestream") /\ UNCHANGED hold
          ELSE hold' = [hold EXCEPT ![t] = 0] /\ Go(t, "idle") /\ UNCHANGED right
  /\ UNCHANGED <<g, pub, tmp, Scan, linked, marked, stream, Mem, Ghost>>
(* xcache_free_deleted_stream (); an iterator ends its walk before it erases *)
FreeStream(t) ==
  /\ pc[t] = "freestream"
  /\ stream' = stream \ {hold[t]}
  /\ texts' = IF Mutant = "texts_with_stream" THEN texts \ {hold[t]} ELSE texts
  /\ bad' = (bad \/ hold[t] \notin stream)
  /\ pub' = [pub EXCEPT ![t] = Inf] /\ Go(t, "e_load")
  /\ UNCHANGED <<g, tmp, hold, Scan, linked, fix, marked, right, rid, rby, quiet, late>>
(* list_delete (): start, unlink, then an id drawn after the unlink *)
ELoad(t) == /\ pc[t] = "e_load" /\ tmp' = [tmp EXCEPT ![t] = g] /\ Go(t, "e_publish")
            /\ UNCHANGED <<g, pub, hold, Scan, Hash, Mem, Ghost>>
EPublish(t) == /\ pc[t] = "e_publish" /\ Publish(t, tmp[t]) /\ Go(t, IF Mutant = "id_before_unlink" THEN "e_draw" ELSE "e_unlink")
               /\ UNCHANGED <<g, tmp, hold, Scan, Hash, Mem, bad, late>>
EUnlink(t) == /\ pc[t] = "e_unlink" /\ linked' = linked \ {hold[t]} /\ Go(t, IF Mutant = "id_before_unlink" THEN "e_list" ELSE "e_draw")
              /\ UNCHANGED <<g, pub, tmp, hold, Scan, fix, marked, right, stream, Mem, Ghost>>
Draw(t, from, to) == /\ pc[t] = from /\ g < MaxId /\ g' = g + 1 /\ tmp' = [tmp EXCEPT ![t] = g + 1] /\ Go(t, to)
EDraw(t) == Draw(t, "e_draw", "e_repub") /\ UNCHANGED <<pub, hold, Scan, Hash, Mem, Ghost>>
Mine(t, m) == {e \in Entries : rid[e] # 0 /\ rby[e] = t /\ rid[e] < m /\ e \in texts}
FreeBelow(t, m) == texts' = texts \ Mine(t, m)
BeginScan(t, back) == /\ left' = [left EXCEPT ![t] = Threads] /\ smin' = [smin EXCEPT ![t] = Inf]
                      /\ after' = [after EXCEPT ![t] = back] /\ Go(t, "scan")
(* start_tran_and_increment_id (): the id is published; at every 100th id the thread then looks for the oldest reader *)
ERepub(t) == /\ pc[t] = "e_repub" /\ Publish(t, tmp[t])
             /\ LET next == IF Mutant = "id_before_unlink" THEN "e_unlink" ELSE "e_list"
                IN BeginScan(t, next) \/ (Go(t, next) /\ UNCHANGED <<left, smin, after>>)
             /\ UNCHANGED <<g, tmp, hold, minCache, Hash, Mem, bad, late>>

(* compute_min_active_tranid (): the ids of all threads one after another, then the shared minimum is set *)
ScanStep(t) ==
  /\ pc[t] = "scan"
  /\ IF left[t] # {}
       THEN \E o \in left[t] : /\ smin' = [smin EXCEPT ![t] = IF pub[o] < @ THEN pub[o] ELSE @]
                               /\ left' = [left EXCEPT ![t] = @ \ {o}]
                               /\ UNCHANGED <<minCache, pc>>
       ELSE minCache' = smin[t] /\ Go(t, after[t]) /\ UNCHANGED <<smin, left>>
  /\ UNCHANGED <<g, pub, tmp, hold, after, Hash, Mem, Ghost>>
(* reclaim_retired_list (): what is below the shared minimum goes; the value "no reader" would let everything go *)
List(t, at, next) ==
  /\ pc[t] = at /\ FreeBelow(t, minCache) /\ Go(t, next)
  /\ UNCHANGED <<g, pub, tmp, hold, Scan, Hash, rid, rby, Ghost>>
(* retire_node () appends the entry with its id, then the transaction ends; xcache goes on to reclaim () *)
EAppend(t) ==
  /\ pc[t] = "e_append"
  /\ rid' = [rid EXCEPT ![hold[t]] = pub[t]] /\ rby' = [rby EXCEPT ![hold[t]] = t]
  /\ hold' = [hold EXCEPT ![t] = 0] /\ pub' = [pub EXCEPT ![t] = Inf] /\ Go(t, "r_draw")
  /\ UNCHANGED <<g, tmp, Scan, Hash, texts, Ghost>>

(* hashmap::reclaim () *)
RDraw(t) == /\ Draw(t, "r_draw", "r_repub")
            /\ quiet' = [quiet EXCEPT ![t] = \A o \in Threads \ {t} : pub[o] = Inf /\ pc[o] # "scan"]
            /\ UNCHANGED <<pub, hold, Scan, Hash, Mem, bad, late>>
RRepub(t) == /\ pc[t] = "r_repub" /\ Publish(t, tmp[t])
             /\ left' = [left EXCEPT ![t] = Threads] /\ smin' = [smin EXCEPT ![t] = Inf] /\ after' = [after EXCEPT ![t] = "r_list"]
             /\ pc' = [pc EXCEPT ![t] = IF Mutant = "no_refresh" THEN "r_list" ELSE "scan"]
             /\ UNCHANGED <<g, tmp, hold, minCache, Hash, Mem, bad, late>>
REnd(t) == /\ pc[t] = "r_end" /\ pub' = [pub EXCEPT ![t] = Inf] /\ Go(t, "idle")
           /\ late' = (late \/ (quiet[t] /\ \E e \in texts : rid[e] # 0 /\ rby[e] = t))
           /\ quiet' = [quiet EXCEPT ![t] = FALSE]
           /\ UNCHANGED <<g, tmp, hold, Scan, Hash, Mem, bad>>

Next == \E t \in Threads :
  \/ Load(t) \/ Start(t) \/ Find(t) \/ Read(t) \/ Use(t) \/ Unfix(t) \/ FreeStream(t)
  \/ ELoad(t) \/ EPublish(t) \/ EUnlink(t) \/ EDraw(t) \/ ERepub(t)
  \/ List(t, "e_list", "e_append") \/ EAppend(t) \/ RDraw(t) \/ RRepub(t) \/ ScanStep(t) \/ List(t, "r_list", "r_end") \/ REnd(t)
Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ g \in 0..MaxId /\ minCache \in 0..MaxId \cup {Inf}
  /\ pub \in [Threads -> 0..MaxId \cup {Inf}] /\ tmp \in [Threads -> 0..MaxId]
  /\ pc \in [Threads -> PCs] /\ hold \in [Threads -> Entries \cup {0}]
  /\ left \in [Threads -> SUBSET Threads] /\ smin \in [Threads -> 0..MaxId \cup {Inf}] /\ after \in [Threads -> {"idle", "e_list", "e_unlink", "r_list"}]
  /\ linked \in SUBSET Entries /\ fix \in [Entries -> Int] /\ (\A e \in Entries : fix[e] >= 0 /\ fix[e] <= Cardinality(Threads)) /\ marked \in SUBSET Entries
  /\ right \in [Entries -> Threads \cup {"none"}] /\ stream \in SUBSET Entries /\ texts \in SUBSET Entries
  /\ rid \in [Entries -> 0..MaxId] /\ rby \in [Entries -> Threads \cup {"none"}]
  /\ quiet \in [Threads -> BOOLEAN] /\ bad \in BOOLEAN /\ late \in BOOLEAN

(* C21: nobody reads the texts, the related objects or the stream of an entry after they were freed, and none is freed twice *)
C21_NoReadAfterFree ==
  /\ ~bad
  /\ \A t \in Threads : pc[t] \in {"read", "use", "unfix"} => hold[t] \in texts
  /\ \A t \in Threads : pc[t] \in {"use", "unfix", "freestream"} => hold[t] \in stream
(* C22: with no other reader, reclaim () leaves nothing of what its thread deleted *)
C22_FreedAtOnce == ~late

(* the thread that looks for the oldest reader has published its own id, so it never stores "no reader" *)
SentinelNotStored == minCache # Inf

(* The inductive invariant: which thread has which entry in which phase *)
ErasePCs == {"freestream", "e_load", "e_publish", "e_unlink", "e_draw", "e_repub", "e_list", "e_append"}
Erases(t) == pc[t] \in ErasePCs \/ (pc[t] = "scan" /\ after[t] = "e_list")
BeforeUnlink == {"freestream", "e_load", "e_publish", "e_unlink"}
Phases ==
  /\ \A t \in Threads : pub[t] = Inf \/ pub[t] <= g
  /\ \A t \in Threads : tmp[t] <= g
  /\ \A t \in Threads : pc[t] \in {"walk", "read", "e_unlink", "e_draw", "e_repub", "e_list", "e_append", "scan", "r_list", "r_end"} => pub[t] # Inf
  /\ \A t \in Threads : pc[t] \in {"idle", "publish", "use", "unfix", "e_load", "e_publish", "r_draw", "r_repub"} => pub[t] = Inf
  /\ \A t \in Threads : pc[t] = "scan" => after[t] \in {"e_list", "r_list"}
  /\ \A t \in Threads : pc[t] \in {"e_repub", "r_repub"} => tmp[t] # 0
  /\ \A t \in Threads : (pc[t] \in {"e_list", "e_append", "r_list", "r_end", "scan"}) => pub[t] # 0
  /\ \A t \in Threads : (hold[t] # 0) <=> (pc[t] \in {"read", "use", "unfix"} \/ Erases(t))
Deleters ==
  /\ \A e \in Entries : fix[e] = Cardinality({t \in Threads : pc[t] \in {"use", "unfix"} /\ hold[t] = e})
  /\ \A e \in Entries : (right[e] # "none") <=> (e \in marked /\ fix[e] = 0)
  /\ \A t \in Threads : Erases(t) => right[hold[t]] = t /\ rid[hold[t]] = 0
  /\ \A e \in Entries : \A t \in Threads : (right[e] = t /\ rid[e] = 0) => (Erases(t) /\ hold[t] = e)
  /\ \A e \in Entries : rid[e] <= g /\ (rid[e] # 0 => right[e] # "none" /\ rby[e] = right[e])
  /\ \A e \in Entries : e \in linked <=> (rid[e] = 0 /\ \A t \in Threads : right[e] = t => pc[t] \in BeforeUnlink)
  /\ \A e \in Entries : e \in stream <=> (rid[e] = 0 /\ \A t \in Threads : right[e] = t => pc[t] = "freestream")
  /\ \A e \in Entries : e \notin texts => rid[e] # 0
(* every scan ends at or below the id its own thread published *)
Scans ==
  /\ minCache <= g
  /\ \A t \in Threads : pc[t] = "scan" => /\ smin[t] = Inf \/ smin[t] <= g
                                          /\ t \in left[t] \/ smin[t] <= pub[t]
(* e was drawn the retire id i: a thread that still reads e keeps the shared minimum, and that of every scan, at i or below *)
Bounded(t, i) ==
  /\ pub[t] <= i /\ minCache <= i
  /\ \A s \in Threads : pc[s] = "scan" => (t \in left[s] \/ smin[s] <= i \/ (s \in left[s] /\ pub[s] <= i))
Readers ==
  \A t \in Threads : pc[t] = "read" =>
    /\ rid[hold[t]] # 0 => Bounded(t, rid[hold[t]])
    /\ \A b \in Threads : (right[hold[t]] = b /\ rid[hold[t]] = 0) =>
         /\ pc[b] = "e_repub" => Bounded(t, tmp[b])
         /\ pc[b] \in {"e_list", "e_append", "scan"} => Bounded(t, pub[b])
(* while nobody else has a transaction, the scan of reclaim () ends at the id reclaim () drew, above all its thread retired *)
Quiet ==
  \A t \in Threads : quiet[t] =>
    /\ pc[t] \in {"r_repub", "r_list", "r_end"} \/ (pc[t] = "scan" /\ after[t] = "r_list")
    /\ \A o \in Threads \ {t} : pub[o] = Inf /\ pc[o] # "scan"
    /\ \A e \in Entries : (rby[e] = t /\ rid[e] # 0) =>
         /\ pc[t] = "r_repub" => rid[e] < tmp[t]
         /\ pc[t] \in {"scan", "r_list"} => rid[e] < pub[t]
         /\ pc[t] = "r_end" => e \notin texts
    /\ pc[t] = "scan" => (smin[t] = pub[t] \/ (smin[t] = Inf /\ t \in left[t]))
    /\ pc[t] = "r_list" => minCache = pub[t]
IndInv == TypeOK /\ C21_NoReadAfterFree /\ C22_FreedAtOnce /\ SentinelNotStored /\ Phases /\ Deleters /\ Scans /\ Readers /\ Quiet

CInit ==
  /\ Threads = {"t1", "t2"} /\ Entries = {1, 2} /\ MaxId = 4 /\ Mutant = "none"

NotFreed == texts = Entries
NotKeptForReader == ~(\E t, o \in Threads : \E e \in texts : pc[t] = "r_end" /\ rid[e] # 0 /\ rby[e] = t /\ pc[o] = "read" /\ hold[o] = e)
NotDeletedByUnfix == ~(\E t \in Threads : pc[t] = "freestream" /\ pub[t] = Inf)
=============================================================================
