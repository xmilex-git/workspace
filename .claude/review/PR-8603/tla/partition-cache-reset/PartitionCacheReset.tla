------------------------- MODULE PartitionCacheReset -------------------------
(* PR 8603 (CBRD-28157, CBRD-28158), head f5e605f98: moving a scan of a partitioned table to its next
   partition resets the column caches of the spec's predicates and regu lists (qexec_init_next_partition ->
   qexec_reset_pred_expr / qexec_reset_regu_variable_list -> qexec_reset_regu_variable).  A column leaf
   (TYPE_ATTR_ID) caches a pointer into the values array of its attrinfo (attr_descr.cache_dbvalp, and
   cache_slot for a deferred column of a lazy scan); the spec holds one attrinfo per role (cls_node.cache_pred,
   cache_rest, cache_key, cache_range).  The scan of the next partition frees each array and allocates its own
   (scan_close_scan, then the next open), unless the address is handed out again.  Kind[n] = "pred" marks a
   leaf under an arithmetic node's pred (a CASE / IF / DECODE condition, a predicate used as a value): the reset
   walk of the merge-base 5755e1c95 does not reach it (it walks leftptr, rightptr and thirdptr only). *)
EXTENDS Naturals, FiniteSets

\* apalache-type: Nodes Set(Str)
\* apalache-type: Kind Str -> Str
\* apalache-type: Attrs Set(Str)
\* apalache-type: Owner Str -> Str
\* apalache-type: NP Int
\* apalache-type: Mutant Str
\* apalache-type: part Int
\* apalache-type: buf Str -> Int
\* apalache-type: cache Str -> Int
\* apalache-type: slot Str -> Int
\* apalache-type: phase Str
\* apalache-type: pending Set(Str)
\* apalache-type: stale Bool
\* apalache-type: predLater Bool

CONSTANTS Nodes,  \* column leaves of the spec's predicates and regu lists
  Kind,           \* Nodes -> {"other", "pred"}
  Attrs,          \* the spec's attrinfos
  Owner,          \* Nodes -> Attrs: the attrinfo a leaf reads
  NP,             \* qexec_init_next_partition calls of the scan (the last one finds no next partition)
  Mutant          \* "none" | "merge-base" | "no-reset" | "no-slot-reset" | "reset-first-only"

VARIABLES part,   \* calls made so far (0 before the first)
  buf,            \* attrinfo -> allocation number of the values array it holds (0: none); earlier ones are freed
  cache,          \* leaf -> allocation number (of its owner's arrays) its cache_dbvalp points into (0: NULL)
  slot,           \* leaf -> the same for its cache_slot
  phase,          \* "start" | "reset" | "scan" | "done"
  pending,        \* leaves the reset walk of this call still has to reach
  stale,          \* ghost: a read went through an array that is not its attrinfo's current one (C1, C2)
  predLater       \* ghost: a CASE-condition leaf resolved its cache on a partition after the first (witness)

vars == <<part, buf, cache, slot, phase, pending, stale, predLater>>

\* the leaves the reset walk of call p reaches
Reached(p) ==
  IF Mutant = "merge-base" THEN {n \in Nodes : Kind[n] # "pred"}
  ELSE IF Mutant = "no-reset" THEN {}
  ELSE IF Mutant = "reset-first-only" /\ p > 1 THEN {}
  ELSE Nodes

Init ==
  /\ part = 0 /\ buf = [a \in Attrs |-> 0]
  /\ cache = [n \in Nodes |-> 0] /\ slot = [n \in Nodes |-> 0]
  /\ phase = "start" /\ pending = {} /\ stale = FALSE /\ predLater = FALSE

(* qexec_init_next_partition: scan_end_scan / scan_close_scan of the partition read so far, and for each attrinfo
   the array the next partition's scan holds: a new one (the old one freed), or the same address again (the fast
   index switch, or the allocator handing the freed address out again) *)
Switch ==
  /\ phase \in {"start", "scan"} /\ part < NP
  /\ \E keep \in SUBSET {a \in Attrs : buf[a] # 0} :
       buf' = [a \in Attrs |-> IF a \in keep THEN buf[a] ELSE buf[a] + 1]
  /\ part' = part + 1
  /\ pending' = Reached(part + 1)
  /\ phase' = "reset"
  /\ UNCHANGED <<cache, slot, stale, predLater>>

(* qexec_reset_regu_variable, TYPE_ATTR_ID: cache_dbvalp = NULL, and cache_slot = NULL in lock-step; a leaf the
   walk reaches through two lists is reset twice *)
ResetNode(n) ==
  /\ phase = "reset" /\ n \in Reached(part)
  /\ cache' = [cache EXCEPT ![n] = 0]
  /\ slot' = IF Mutant = "no-slot-reset" THEN slot ELSE [slot EXCEPT ![n] = 0]
  /\ pending' = pending \ {n}
  /\ UNCHANGED <<part, buf, phase, stale, predLater>>

\* the walk has returned: the next partition's scan opens
EndReset ==
  /\ phase = "reset" /\ pending = {}
  /\ phase' = "scan"
  /\ UNCHANGED <<part, buf, cache, slot, pending, stale, predLater>>

(* fetch_peek_dbval / fetch_peek_dbval_slow, TYPE_ATTR_ID: through the deferred slot when one is set (hit 2, or
   hit 1 on the inline path, which refreshes cache_dbvalp from it), through the cached pointer (hit 1), or resolve
   from the owner attrinfo (hit 0: heap_attrinfo_access / heap_attrvalue_locate; a lazy scan may keep the slot) *)
Target(n) == IF slot[n] # 0 THEN slot[n] ELSE IF cache[n] # 0 THEN cache[n] ELSE buf[Owner[n]]

Read(n, hit) ==
  /\ phase = "scan"
  /\ hit = (IF slot[n] # 0 THEN 2 ELSE IF cache[n] # 0 THEN 1 ELSE 0)
  /\ IF hit = 0
       THEN /\ cache' = [cache EXCEPT ![n] = buf[Owner[n]]]
            /\ \E s \in {0, buf[Owner[n]]} : slot' = [slot EXCEPT ![n] = s]
       ELSE IF hit = 2 THEN cache' = [cache EXCEPT ![n] = slot[n]] /\ UNCHANGED slot
       ELSE UNCHANGED <<cache, slot>>
  /\ stale' = (stale \/ Target(n) # buf[Owner[n]])
  /\ predLater' = (predLater \/ (Kind[n] = "pred" /\ part > 1 /\ hit = 0))
  /\ UNCHANGED <<part, buf, phase, pending>>

\* the last call is done (the scan ends and its arrays are read no more)
Finish ==
  /\ phase = "scan" /\ part = NP
  /\ phase' = "done"
  /\ UNCHANGED <<part, buf, cache, slot, pending, stale, predLater>>

Next ==
  \/ Switch \/ EndReset \/ Finish
  \/ \E n \in Nodes : ResetNode(n)
  \/ \E n \in Nodes, h \in {0, 1, 2} : Read(n, h)
  \/ (phase = "done" /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ part \in 0..NP
  /\ buf \in [Attrs -> 0..NP] /\ \A a \in Attrs : buf[a] <= part
  /\ cache \in [Nodes -> 0..NP] /\ slot \in [Nodes -> 0..NP]
  /\ \A n \in Nodes : cache[n] <= buf[Owner[n]] /\ slot[n] <= buf[Owner[n]]
  /\ phase \in {"start", "reset", "scan", "done"} /\ pending \in SUBSET Nodes
  /\ stale \in BOOLEAN /\ predLater \in BOOLEAN

\* C1 (JIRA comment 2026-11-18, root cause): no column read goes through a values array already freed, i.e. one
\* its attrinfo no longer holds
NoFreedRead == \A n \in Nodes : phase = "scan" => Target(n) = buf[Owner[n]]

\* C2 (JIRA Expected Result: the partitioned table answers what the plain copy answers): every column read of a
\* row returns the current partition's value
ReadsCurrent == ~stale

\* witness: a CASE-condition leaf resolves its cache again on a later partition
NotPredLater == ~predLater

\* a leaf the walk of this call has not reached yet may still point into a freed array; nothing reads then
CurOnly == \A n \in Nodes : (phase = "reset" /\ n \in pending)
                             \/ ((cache[n] = 0 \/ cache[n] = buf[Owner[n]]) /\ (slot[n] = 0 \/ slot[n] = buf[Owner[n]]))
PendingReached == phase = "reset" => pending \subseteq Reached(part)
BufLive == phase \in {"scan", "reset", "done"} => \A a \in Attrs : buf[a] # 0
StartIdle == phase = "start" => (part = 0 /\ \A a \in Attrs : buf[a] = 0)
ScanPart == phase \in {"reset", "scan", "done"} => part >= 1
DoneLast == phase = "done" => part = NP

IndInv ==
  /\ TypeOK
  /\ ReadsCurrent
  /\ NoFreedRead
  /\ CurOnly
  /\ PendingReached
  /\ BufLive
  /\ StartIdle
  /\ ScanPart
  /\ DoneLast

MainNodes == {"a", "b", "c"}
MainKind == [n \in {"a", "b", "c"} |-> IF n = "c" THEN "pred" ELSE "other"]
MainAttrs == {"pred", "rest"}
MainOwner == [n \in {"a", "b", "c"} |-> IF n = "b" THEN "rest" ELSE "pred"]
ScaleNodes == {"a", "b", "c", "d"}
ScaleKind == [n \in {"a", "b", "c", "d"} |-> IF n \in {"c", "d"} THEN "pred" ELSE "other"]
ScaleOwner == [n \in {"a", "b", "c", "d"} |-> IF n \in {"b", "d"} THEN "rest" ELSE "pred"]

\* Apalache: the constants of the main cfg
CInit ==
  /\ Nodes = {"a", "b", "c"}
  /\ Kind = [n \in {"a", "b", "c"} |-> IF n = "c" THEN "pred" ELSE "other"]
  /\ Attrs = {"pred", "rest"}
  /\ Owner = [n \in {"a", "b", "c"} |-> IF n = "b" THEN "rest" ELSE "pred"]
  /\ NP = 3
  /\ Mutant = "none"
=============================================================================
