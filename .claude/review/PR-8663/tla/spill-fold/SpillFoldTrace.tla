------------------------- MODULE SpillFoldTrace -------------------------
(* Trace validation (Open: a hash GROUP BY made its spill structure, the start of one GROUP BY's events): is a run of the instrumented head build (615d10946b + TLATRACE, MAP.md "Trace validation") a
   behavior of SpillFold's rules?  Events: Evict (the LRU group let go, act = whether it goes to the partitions),
   Spill (qexec_gby_spill_group () wrote a group to partition part: an evicted one, or the table's at the end of the
   input), Activate (qexec_gby_spill_check () turned the partitions on), SplitLeft (the fold splits the leftovers:
   the unsorted rows and the partial entries), Link (the fold links partition part's own partial list, after entries,
   behind the leftovers split to it, first entries).  The rules: an eviction goes to the leftovers before Activate and
   to a partition after it (Row); the leftovers are split before any partition is linked, and each partition links
   after them exactly the entries spilled to it (End, the leftovers first). *)
EXTENDS SpillFold, SpillFoldTraceData, Sequences

CONSTANTS TraceLog
VARIABLES i, tActive, nLeft, spilled, split, pend, linked, firstSum
TVars == <<vars, i, tActive, nLeft, spilled, split, pend, linked, firstSum>>

Parts == 0..63
Ev == TraceLog[i + 1]

TInit == Init /\ i = 0 /\ tActive = FALSE /\ nLeft = 0 /\ spilled = [p \in Parts |-> 0] /\ split = FALSE
         /\ pend = FALSE /\ linked = {} /\ firstSum = 0

TEvict == Ev.a = "Evict" /\ ~split /\ ~pend
          /\ (IF Ev.act = 0 THEN ~tActive /\ nLeft' = nLeft + 1 /\ UNCHANGED pend
                            ELSE tActive /\ pend' = TRUE /\ UNCHANGED nLeft)
          /\ UNCHANGED <<tActive, spilled, split, linked, firstSum>>
\* an evicted group's Spill follows its Evict; one without a pending Evict is a table group at the end of the input
\* partial = 0: a group with no row folded into its accumulators writes its first tuple only (tuple_count = 0)
TSpill == Ev.a = "Spill" /\ tActive /\ ~split /\ spilled' = [spilled EXCEPT ![Ev.part] = @ + Ev.partial] /\ pend' = FALSE
          /\ UNCHANGED <<tActive, nLeft, split, linked, firstSum>>
TActivate == Ev.a = "Activate" /\ ~tActive /\ ~pend /\ tActive' = TRUE
             /\ UNCHANGED <<nLeft, spilled, split, pend, linked, firstSum>>
TSplitLeft == Ev.a = "SplitLeft" /\ tActive /\ ~split /\ ~pend /\ Ev.partials = nLeft /\ split' = TRUE
              /\ UNCHANGED <<tActive, nLeft, spilled, pend, linked, firstSum>>
TLink == Ev.a = "Link" /\ split /\ Ev.part \notin linked /\ Ev.after = spilled[Ev.part]
         /\ linked' = linked \cup {Ev.part} /\ firstSum' = firstSum + Ev.first
         /\ firstSum' <= nLeft
         /\ UNCHANGED <<tActive, nLeft, spilled, split, pend>>

\* a hash GROUP BY with a spill starts (qexec_gby_spill_init ()): another statement's
TOpen == Ev.a = "Open" /\ ~pend /\ tActive' = FALSE /\ nLeft' = 0 /\ spilled' = [p \in Parts |-> 0] /\ split' = FALSE
         /\ linked' = {} /\ firstSum' = 0 /\ UNCHANGED pend

TNext == i < Len(TraceLog) /\ (TOpen \/ TEvict \/ TSpill \/ TActivate \/ TSplitLeft \/ TLink) /\ i' = i + 1 /\ UNCHANGED vars
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
