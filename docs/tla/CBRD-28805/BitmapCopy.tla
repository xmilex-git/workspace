------------------------------ MODULE BitmapCopy ------------------------------
(* CBRD-28805: one heap page of the heap step of a bitmap heap scan that is not the innermost scan of its block
   (serial scan_next_index_bitmap, or a parallel worker's slot_iterator_index::next_bitmap_row).

   The page's slots 1..NS were marked (or not) by the index step, after the statement's snapshot was taken.
   Mode "row" is develop: every marked slot is looked up on the live page, fixed and let go around each row.
   Mode "copy" is the design: on entering the page the step fixes it once, copies it into the scan's private
   buffer and lets it go; a marked slot whose copy is a REC_HOME row the snapshot sees is returned from the copy,
   and every other marked slot (a row newer than the snapshot, one whose delete the snapshot sees, a relocated or
   big row, an empty slot) is looked up on the live page as in develop.

   Between two rows the block above works on the row: it fixes another page (the inner scan, a subquery) and may
   run a nested statement that rebuilds the READ COMMITTED snapshot (Nested: the planner refuses it, mutant "nested" only).  Another transaction (the writer)
   may hold that other page and want this one; it updates, relocates and deletes the page's rows, committing each
   at a new time.  Vacuum removes rows whose delete every snapshot sees and deallocates the emptied page.

   A version is named by its commit time; a row's older versions stay reachable through the log.
   vis[s] is the version of slot s the statement's current snapshot sees (NONE when none): the answer of a
   lookup on the live page at that moment, which is develop's answer. *)
EXTENDS Integers, FiniteSets

CONSTANTS NS,          \* slots of the page
          MaxT,        \* commits by the writer
          MaxFaults,
          Mode,        \* "copy" (the design) | "row" (develop)
          Nested,      \* a nested statement may rebuild the snapshot between two rows (mutant "nested" only)
          Mutant       \* "none" | "hold" | "reloc_copy" | "new_copy" | "recopy" | "fail_holds"

\* apalache-type: NS Int
\* apalache-type: MaxT Int
\* apalache-type: MaxFaults Int
\* apalache-type: Mode Str
\* apalache-type: Nested Bool
\* apalache-type: Mutant Str

S == 1..NS
NONE == -1        \* no version is seen
NOTRET == -2      \* the slot returned no row
NODEL == -1       \* the row is not deleted

VARIABLES kind,        \* slot -> "home" | "reloc" | "none" (REC_HOME; REC_RELOCATION or REC_BIGONE; vacuumed)
          cur,         \* slot -> commit time of the row's current version
          delT,        \* slot -> commit time of its delete, NODEL
          gen,         \* slot -> which new-home record holds a relocated row (a move takes a new one, the old goes)
          vis,         \* slot -> the version the statement's snapshot sees, NONE
          snap,        \* the statement's snapshot: it sees commits up to this time
          clock,       \* last commit time
          marked,      \* slots the index step marked
          cpKind, cpCur, cpDelT, cpGen,   \* the page's copy
          fresh,       \* the copy was taken for the slot at next (mutant "recopy")
          st,          \* "enter" | "row" | "with" (the block above works on a row) | "end" | "err" | "stopped"
          next,        \* the next slot to look at
          fixedP1,     \* the step has this page fixed
          w,           \* the writer: "idle" | "hasP2" (holds the page the block above needs next)
          retv,        \* slot -> the version returned, NOTRET
          entries,     \* ghost: fixes of the page to copy it
          fixes,       \* ghost: fixes of the page by the step
          liveReads,   \* ghost: lookups on the live page
          wasted,      \* ghost: lookups on the live page of a row the copy (develop: the page) could answer
          diverged,    \* ghost: a slot was answered differently from a live lookup at that moment
          fastSeen, liveNewSeen, liveRelocSeen, wroteBetween,   \* ghosts for witnesses
          faults

\* apalache-type: kind Int -> Str
\* apalache-type: cur Int -> Int
\* apalache-type: delT Int -> Int
\* apalache-type: gen Int -> Int
\* apalache-type: vis Int -> Int
\* apalache-type: snap Int
\* apalache-type: clock Int
\* apalache-type: marked Set(Int)
\* apalache-type: cpKind Int -> Str
\* apalache-type: cpCur Int -> Int
\* apalache-type: cpDelT Int -> Int
\* apalache-type: cpGen Int -> Int
\* apalache-type: fresh Bool
\* apalache-type: st Str
\* apalache-type: next Int
\* apalache-type: fixedP1 Bool
\* apalache-type: w Str
\* apalache-type: retv Int -> Int
\* apalache-type: entries Int
\* apalache-type: fixes Int
\* apalache-type: liveReads Int
\* apalache-type: wasted Int
\* apalache-type: diverged Bool
\* apalache-type: fastSeen Bool
\* apalache-type: liveNewSeen Bool
\* apalache-type: liveRelocSeen Bool
\* apalache-type: wroteBetween Bool
\* apalache-type: faults Int

page == <<kind, cur, delT, gen>>
copy == <<cpKind, cpCur, cpDelT, cpGen, fresh>>
ghosts == <<entries, fixes, liveReads, wasted, diverged, fastSeen, liveNewSeen, liveRelocSeen, wroteBetween>>
vars == <<page, vis, snap, clock, marked, copy, st, next, fixedP1, w, retv, ghosts, faults>>

DelSeen(d, t) == d /= NODEL /\ d <= t
\* the snapshot sees the record's version and not its delete (mvcc_satisfies_snapshot: SNAPSHOT_SATISFIED)
Satisfied(k, c, d, t) == k = "home" /\ c <= t /\ ~DelSeen(d, t)

Gone == \A s \in S : kind[s] = "none"     \* vacuum deallocated the page (heap_vacuum_all_objects, file_dealloc)

Init ==
  /\ kind \in [S -> {"home", "reloc"}]
  /\ delT \in [S -> {NODEL, 0}]
  /\ cur = [s \in S |-> 0] /\ gen = [s \in S |-> 0]
  /\ vis = [s \in S |-> IF delT[s] = 0 THEN NONE ELSE 0]
  /\ snap = 0 /\ clock = 0
  \* the index step marks no row whose delete the snapshot sees: its leaf read checks the snapshot
  /\ marked \in SUBSET {s \in S : delT[s] /= 0}
  /\ cpKind = [s \in S |-> "none"] /\ cpCur = [s \in S |-> 0] /\ cpDelT = [s \in S |-> NODEL]
  /\ cpGen = [s \in S |-> 0] /\ fresh = FALSE
  /\ st = "enter" /\ next = 1 /\ fixedP1 = FALSE /\ w = "idle"
  /\ retv = [s \in S |-> NOTRET]
  /\ entries = 0 /\ fixes = 0 /\ liveReads = 0 /\ wasted = 0 /\ diverged = FALSE
  /\ fastSeen = FALSE /\ liveNewSeen = FALSE /\ liveRelocSeen = FALSE /\ wroteBetween = FALSE
  /\ faults = 0

(* ---------------------------------- the step ---------------------------------- *)

\* entering the page: develop does nothing yet; the design fixes it, copies it and lets it go ("hold": keeps it)
Enter ==
  /\ st = "enter"
  /\ IF Gone
       THEN /\ st' = "end" /\ UNCHANGED <<copy, fixedP1, entries, fixes>>
       ELSE /\ st' = "row"
            /\ IF Mode = "copy"
                 \* dead-ok: `Enter`'s copy; develop takes no copy (Mode "row")
                 THEN /\ cpKind' = kind /\ cpCur' = cur /\ cpDelT' = delT /\ cpGen' = gen
                      /\ fresh' = TRUE
                      /\ fixedP1' = (Mutant = "hold")
                      /\ entries' = entries + 1 /\ fixes' = fixes + 1
                 ELSE UNCHANGED <<copy, fixedP1, entries, fixes>>
  /\ UNCHANGED <<page, vis, snap, clock, marked, next, w, retv, liveReads, wasted, diverged,
                 fastSeen, liveNewSeen, liveRelocSeen, wroteBetween, faults>>

\* the fix of the page fails (an error, an interrupt): nothing stays fixed
EnterFail ==
  /\ st = "enter" /\ faults < MaxFaults
  /\ st' = "err" /\ faults' = faults + 1
  /\ UNCHANGED <<page, vis, snap, clock, marked, copy, next, fixedP1, w, retv, ghosts>>

\* the snapshot sees the copy's record of slot s: it is returned from the copy
CopySees(s) == LET k == cpKind[s]
                   c == cpCur[s]
                   d == cpDelT[s]
               IN Satisfied(k, c, d, snap)
\* develop's live page would answer slot s without a version walk or a forward record
PageSees(s) == LET k == kind[s]
                   c == cur[s]
                   d == delT[s]
               IN Satisfied(k, c, d, snap)
\* a lookup on the live page at this moment (heap_get_visible_version): develop's answer
LiveVis(s) == IF Gone THEN NONE ELSE vis[s]

\* the answer for slot s: <<version or NONE, looked up on the live page?>>
Answer(s) ==
  IF Mode = "row" THEN <<LiveVis(s), ~Gone>>
  ELSE IF Mutant = "reloc_copy" /\ cpKind[s] = "reloc"
    \* the relocated row read through the copy's forward link: the new home it names may be gone
    THEN <<IF cpGen[s] = gen[s] THEN LiveVis(s) ELSE NONE, FALSE>>
  ELSE IF Mutant = "new_copy" /\ cpKind[s] = "home" /\ ~DelSeen(cpDelT[s], snap)
    \* the copy's version taken as it is, newer than the snapshot or not
    THEN <<cpCur[s], FALSE>>
  ELSE IF CopySees(s) THEN <<cpCur[s], FALSE>>
  ELSE <<LiveVis(s), ~Gone>>    \* any other record (relocated, big, newer, deleted, an empty slot): the live page

\* mutant "recopy": the page is copied again for every marked row
NeedCopy(s) == Mode = "copy" /\ Mutant = "recopy" /\ s \in marked /\ ~Gone /\ ~fresh

Recopy ==
  /\ st = "row" /\ next <= NS /\ NeedCopy(next)
  \* dead-ok: `Recopy`'s effect; mutant-only branch (`mutant-recopy`)
  /\ cpKind' = kind /\ cpCur' = cur /\ cpDelT' = delT /\ cpGen' = gen /\ fresh' = TRUE
  /\ fixedP1' = (Mutant = "hold")
  /\ entries' = entries + 1 /\ fixes' = fixes + 1
  /\ UNCHANGED <<page, vis, snap, clock, marked, st, next, w, retv, liveReads, wasted, diverged,
                 fastSeen, liveNewSeen, liveRelocSeen, wroteBetween, faults>>

\* the next marked slot
Row ==
  /\ st = "row" /\ next <= NS /\ ~NeedCopy(next)
  /\ LET s == next
         a == Answer(s)
         v == a[1]
         live == a[2]
         could == IF Mode = "row" THEN PageSees(s) ELSE CopySees(s)
         dev == LiveVis(s)
     IN /\ next' = next + 1
        /\ IF s \notin marked
             THEN UNCHANGED <<retv, st, fixes, liveReads, wasted, diverged, fastSeen, liveNewSeen, liveRelocSeen>>
             ELSE /\ retv' = [retv EXCEPT ![s] = IF v = NONE THEN NOTRET ELSE v]
                  /\ st' = IF v = NONE THEN "row" ELSE "with"
                  /\ fixes' = fixes + (IF live THEN 1 ELSE 0)
                  /\ liveReads' = liveReads + (IF live THEN 1 ELSE 0)
                  /\ wasted' = wasted + (IF live /\ could THEN 1 ELSE 0)
                  /\ diverged' = (diverged \/ v /= dev)
                  /\ fastSeen' = (fastSeen \/ (~live /\ v /= NONE))
                  /\ liveNewSeen' = (liveNewSeen \/ (live /\ v /= NONE /\ cpKind[s] = "home"))
                  /\ liveRelocSeen' = (liveRelocSeen \/ (live /\ v /= NONE /\ cpKind[s] = "reloc"))
  /\ fresh' = FALSE
  /\ UNCHANGED <<page, vis, snap, clock, marked, cpKind, cpCur, cpDelT, cpGen, fixedP1, w, entries,
                 wroteBetween, faults>>

\* a lookup on the live page fails: the page is let go
RowFail ==
  /\ st = "row" /\ next <= NS /\ next \in marked /\ ~NeedCopy(next) /\ Answer(next)[2] /\ faults < MaxFaults
  /\ st' = "err" /\ faults' = faults + 1 /\ fixedP1' = (Mutant = "fail_holds")
  /\ UNCHANGED <<page, vis, snap, clock, marked, copy, next, w, retv, ghosts>>

\* no slot is left
EndPage ==
  /\ st = "row" /\ next > NS
  /\ st' = "end" /\ fixedP1' = FALSE
  /\ UNCHANGED <<page, vis, snap, clock, marked, copy, next, w, retv, ghosts, faults>>

\* the block above fixes the page its next work needs (inner scan, subquery) and is done with the row
BlockInner ==
  /\ st = "with" /\ w /= "hasP2"
  /\ st' = "row"
  /\ UNCHANGED <<page, vis, snap, clock, marked, copy, next, fixedP1, w, retv, ghosts, faults>>

\* a nested statement (SP SQL from the client) rebuilds the READ COMMITTED snapshot (logtb_invalidate_snapshot_data):
\* mutant "nested" only; the planner gives no bitmap heap scan to a statement that calls a stored procedure
NestedSnap ==
  /\ Nested /\ st = "with" /\ snap < clock
  \* dead-ok: `NestedSnap`'s effect; the planner gives a statement that calls a stored procedure no bitmap heap scan (`query_planne...
  /\ snap' = clock
  /\ vis' = [s \in S |-> IF kind[s] = "none" \/ DelSeen(delT[s], clock) THEN NONE ELSE cur[s]]
  /\ UNCHANGED <<page, clock, marked, copy, st, next, fixedP1, w, retv, entries, fixes, liveReads, wasted, diverged,
                 fastSeen, liveNewSeen, liveRelocSeen, wroteBetween, faults>>

\* the scan is closed with rows left (LIMIT, an error above, an interrupt)
Stop ==
  /\ st \in {"row", "with"}
  /\ st' = "stopped" /\ fixedP1' = FALSE
  /\ UNCHANGED <<page, vis, snap, clock, marked, copy, next, w, retv, ghosts, faults>>

(* ------------------------------- the environment ------------------------------- *)

\* the writer fixes the page the block above needs next
WTake ==
  /\ w = "idle" /\ clock < MaxT
  /\ w' = "hasP2"
  /\ UNCHANGED <<page, vis, snap, clock, marked, copy, st, next, fixedP1, retv, ghosts, faults>>

\* ... and lets it go without writing this page
WRelease ==
  /\ w = "hasP2" /\ ~fixedP1
  /\ w' = "idle"
  /\ UNCHANGED <<page, vis, snap, clock, marked, copy, st, next, fixedP1, retv, ghosts, faults>>

Between == st \in {"row", "with"} /\ (Mode = "row" \/ entries > 0)

\* the writer updates row s (to a home or a relocated record) or deletes it, and commits: it fixes this page for
\* write, so it waits while the step has it fixed
WWrite(s, op) ==
  /\ clock < MaxT /\ ~fixedP1 /\ kind[s] /= "none" /\ delT[s] = NODEL
  /\ clock' = clock + 1 /\ w' = "idle"
  /\ IF op = "del"
       THEN /\ delT' = [delT EXCEPT ![s] = clock + 1] /\ UNCHANGED <<kind, cur, gen>>
       ELSE /\ kind' = [kind EXCEPT ![s] = op]
            /\ cur' = [cur EXCEPT ![s] = clock + 1]
            /\ gen' = [gen EXCEPT ![s] = IF op = "reloc" THEN gen[s] + 1 ELSE gen[s]]
            /\ UNCHANGED delT
  /\ wroteBetween' = (wroteBetween \/ Between)
  /\ UNCHANGED <<vis, snap, marked, copy, st, next, fixedP1, retv, entries, fixes, liveReads, wasted, diverged,
                 fastSeen, liveNewSeen, liveRelocSeen, faults>>

\* vacuum removes a row whose delete every snapshot sees
Vacuum(s) ==
  /\ ~fixedP1 /\ kind[s] /= "none" /\ DelSeen(delT[s], snap)
  /\ kind' = [kind EXCEPT ![s] = "none"]
  /\ UNCHANGED <<cur, delT, gen, vis, snap, clock, marked, copy, st, next, fixedP1, w, retv, ghosts, faults>>

Finished ==
  /\ st \in {"end", "err", "stopped"}
  /\ UNCHANGED vars

Next ==
  \/ Enter \/ EnterFail \/ Recopy \/ Row \/ RowFail \/ EndPage \/ BlockInner \/ NestedSnap \/ Stop
  \/ WTake \/ WRelease
  \/ \E s \in S, op \in {"home", "reloc", "del"} : WWrite(s, op)
  \/ \E s \in S : Vacuum(s)
  \/ Finished

Spec == Init /\ [][Next]_vars

(* ---------------------------------- properties ---------------------------------- *)

\* written with inequalities over Int: Apalache takes no range with a bound it does not fix (cubrid-tla P59)
InT(x) == x >= 0 /\ x <= MaxT
TypeOK ==
  /\ kind \in [S -> {"home", "reloc", "none"}]
  /\ cur \in [S -> Int] /\ delT \in [S -> Int] /\ gen \in [S -> Int] /\ vis \in [S -> Int]
  /\ \A s \in S : InT(cur[s]) /\ (delT[s] = NODEL \/ InT(delT[s])) /\ InT(gen[s]) /\ (vis[s] = NONE \/ InT(vis[s]))
  /\ InT(snap) /\ InT(clock)
  /\ marked \subseteq S
  /\ cpKind \in [S -> {"home", "reloc", "none"}]
  /\ cpCur \in [S -> Int] /\ cpDelT \in [S -> Int] /\ cpGen \in [S -> Int]
  /\ \A s \in S : InT(cpCur[s]) /\ (cpDelT[s] = NODEL \/ InT(cpDelT[s])) /\ InT(cpGen[s])
  /\ fresh \in BOOLEAN
  /\ st \in {"enter", "row", "with", "end", "err", "stopped"} /\ next >= 1 /\ next <= NS + 1
  /\ fixedP1 \in BOOLEAN /\ w \in {"idle", "hasP2"}
  /\ retv \in [S -> Int] /\ \A s \in S : retv[s] = NOTRET \/ InT(retv[s])
  /\ faults >= 0 /\ faults <= MaxFaults

\* C1: no page is fixed while the block above works on a row the step returned
CopyNotHeld == st = "with" => ~fixedP1
\* C2: the block above and the writer never wait for each other (CBRD-28426, CBRD-28689)
NoCycle == ~(st = "with" /\ w = "hasP2" /\ fixedP1)
\* C3: each slot is answered as a lookup on the live page at that moment answers it (develop), and the rows
\* returned are the marked rows the statement's snapshot sees, each in the version it sees
SameAsDevelop == ~diverged
RightRows == \A s \in S : retv[s] /= NOTRET => (s \in marked /\ retv[s] = vis[s])
AllReturned == st = "end" => \A s \in marked : (vis[s] /= NONE) = (retv[s] /= NOTRET)
\* C4: the page is fixed once to be copied, and otherwise only for rows the copy cannot answer
PageOnce == entries <= 1
NoWastedFix == wasted = 0
FixBound == fixes = entries + liveReads
\* C5: nothing stays fixed when the page is finished, failed or closed
NoPageHeld == st \in {"end", "err", "stopped"} => ~fixedP1

\* the inductive invariant (Apalache, Mode "copy", Nested FALSE, Mutant "none")
NeverFixed == ~fixedP1
SnapFixed == snap = 0
VisConst == \A s \in S : vis[s] = IF delT[s] = 0 THEN NONE ELSE 0
VacuumedSeen == \A s \in S : kind[s] = "none" => delT[s] = 0
MarkedLive == \A s \in marked : delT[s] /= 0
LaterDeletes == \A s \in S : delT[s] /= 0 => (delT[s] = NODEL \/ (delT[s] >= 1 /\ delT[s] <= clock))
Versions == \A s \in S : cur[s] <= clock /\ gen[s] <= clock /\ cpCur[s] <= cur[s] /\ cpGen[s] <= gen[s]
CopyTaken == st \in {"row", "with"} => entries = 1
CopyDeletes == entries = 1 => \A s \in S : (cpDelT[s] = 0) = (delT[s] = 0)
CopyVacuumed == entries = 1 => \A s \in S : cpKind[s] = "none" => delT[s] = 0
NotYet == \A s \in S : s >= next => retv[s] = NOTRET
Done == \A s \in S : (s < next /\ s \in marked /\ st /= "enter") => (vis[s] /= NONE) = (retv[s] /= NOTRET)
EndAllSeen == st = "end" => (next = NS + 1 \/ (entries = 0 /\ \A s \in S : vis[s] = NONE))
EnterState == st = "enter" => (next = 1 /\ entries = 0 /\ fixes = 0 /\ ~fresh)
GoneSeen == Gone => \A s \in S : vis[s] = NONE
Counts == entries >= 0 /\ entries <= 1 /\ fixes >= 0 /\ liveReads >= 0 /\ wasted = 0 /\ liveReads <= next - 1
Faults == faults >= 0 /\ faults <= MaxFaults

IndInv ==
  /\ TypeOK
  /\ NeverFixed
  /\ SnapFixed
  /\ VisConst
  /\ VacuumedSeen
  /\ MarkedLive
  /\ LaterDeletes
  /\ Versions
  /\ CopyTaken
  /\ CopyDeletes
  /\ CopyVacuumed
  /\ NotYet
  /\ Done
  /\ EndAllSeen
  /\ EnterState
  /\ GoneSeen
  /\ Counts
  /\ Faults
  /\ CopyNotHeld
  /\ NoCycle
  /\ SameAsDevelop
  /\ RightRows
  /\ AllReturned
  /\ PageOnce
  /\ NoWastedFix
  /\ FixBound
  /\ NoPageHeld

(* ---------------------------------- witnesses ---------------------------------- *)

NotFastRow == ~fastSeen                 \* a row was returned from the copy
NotLiveNew == ~liveNewSeen              \* a row newer than the snapshot was looked up on the live page
NotLiveReloc == ~liveRelocSeen          \* a relocated row was looked up on the live page
NotWroteBetween == ~wroteBetween        \* the writer wrote this page between two of the step's rows
NotDone == ~(st = "end" /\ \E s \in S : retv[s] /= NOTRET)
=============================================================================
