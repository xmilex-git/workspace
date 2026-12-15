---------------------------- MODULE IdxBuildLog ----------------------------
(* An index build that writes no page content to the log, only a build-start record and a build-end record,
   and how crash and media recovery (restoredb, point-in-time included) give back an index that matches the heap.

   One index over the classes the catalog lists for it (scope: the rows of those classes; ALTER ... ADD PARTITION
   on a class whose unique index spans its partitions widens it under the same BTID), rows 1..N, one non-online
   build (SCH_M: no DML while it runs; vacuum still runs).
   Row states: none -> live (INSERT) -> dead (DELETE committed, an old snapshot may still see it) -> old (every
   snapshot sees the delete; vacuum may remove it) -> gone (vacuumed). The build reads live and dead rows and skips
   old and gone ones (btree_load.c btree_sort_get_next: DELID < oldest_visible_mvccid is skipped).

   The index's page layout is abstracted to (set, shape): the rows it holds and how they are laid out over pages
   (the parallel build's shard-to-page assignment is decided at run time). A DML or vacuum record on a committed
   index is physiological: its redo is skipped when the page already holds it (record position <= page LSA) and
   is right only on the exact pre-image (pset, pshape) it was written against; redo on any other image sets
   rcorrupt.

   The disk copy of the index (dok, dset, dshape, dlsa) holds the build only after the durability gate; later
   changes reach it by page flushes. Media recovery starts from a backup: its replay start is the log position at
   BackupBegin, its copy of the index pages is taken later (BackupCopy), so a build may overlap the backup.
   Crash recovery starts from the last checkpoint with the disk as it is. Heap and catalog records replay by
   ordinary WAL (assumed correct, not the subject).

   Design (decided rounds 1-2): media recovery marks the index rebuild-pending when it replays a build-end record
   that is not before the backup's page copy (a build-end before the copy is covered: the gate put the pages on
   disk before the copy read them); redo of every index record of a pending index is skipped; at the end of
   recovery a committed pending index is rebuilt in place from the recovered heap with the definition the
   recovered catalog gives, a build not committed at the stop point is dropped, and a build whose transaction is
   prepared (2PC in-doubt) stays pending until the transaction is resolved. The build logs nothing but the two
   records.
   CrashRebuild (open, round 2): FALSE = crash recovery trusts the gate and redoes on the disk pages;
   TRUE = crash recovery rebuilds every index whose build-end record it replays.

   Mutant re-enables one wrong design:
   - replay_at_end           rebuild at the build-end record (from the heap replayed so far, with the logged
                             horizon and the logged layout), then replay later records on it
   - no_skip                 do not skip redo of index records while the index is pending
   - no_rebuild              do not rebuild a pending committed index at the end of recovery
   - no_gate                 the build-end record may be logged before the build's pages are on disk
   - covered_by_start        a build whose start record is before the backup's page copy counts as covered
   - indoubt_dropped         a prepared build is dropped at the end of recovery
   - fail_clears_pending     a rebuild that fails or is killed leaves the index no longer marked pending
   - keep_loser              a build not committed at the stop point is left in place
   - desc_from_start         the rebuild takes the index definition from the build record, not from the catalog
   - per_row_record          the build logs a record per row (vacuum notification) besides start and end *)
EXTENDS Naturals

CONSTANTS N, MaxLog, CrashRebuild, Mutant

\* apalache-type: N Int
\* apalache-type: MaxLog Int
\* apalache-type: CrashRebuild Bool
\* apalache-type: Mutant Str

Rows == 1..N
\* one layout: the layout is logged in the build-end record for the replay_at_end mutant, which fails without it
Shapes == {1}
RowStates == {"none", "live", "dead", "old", "gone"}
Phases == {"none", "started", "ended", "prepared", "committed", "aborted", "dropped"}
Mutants == {"none", "replay_at_end", "no_skip", "no_rebuild", "no_gate", "covered_by_start", "indoubt_dropped", "fail_clears_pending", "keep_loser",
            "desc_from_start", "per_row_record"}

ASSUME Assm == N \in Nat \ {0, 1} /\ MaxLog \in Nat \ {0} /\ CrashRebuild \in BOOLEAN /\ Mutant \in Mutants

NoRec == [k |-> "nop", r |-> 0, hasIdx |-> FALSE, pset |-> {}, pshape |-> 0, hset |-> {}, shape |-> 0,
          scope |-> {}]
InitScope == Rows \ {N}

VARIABLES heap, scope, phase, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, log, len, cp, bk,
  rphase, rkind, rpos, rstop, rheap, rscope, rdesc, rexists, rok, rset, rshape, rlsa, rpend, rcommitted,
  rcorrupt, rskipped, rapplied, rcpos, rstartpos, rprepared, rindoubt, rdropped, rrebuilt, rfailed

orig == <<heap, scope, phase, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, log, len, cp, bk>>
rcv == <<rphase, rkind, rpos, rstop, rheap, rscope, rdesc, rexists, rok, rset, rshape, rlsa, rpend, rcommitted,
         rcorrupt, rskipped, rapplied, rcpos, rstartpos, rprepared, rindoubt, rdropped, rrebuilt, rfailed>>
\* recovery variables no replay step changes
rfix == <<rcpos, rindoubt, rrebuilt, rfailed>>
vars == <<orig, rcv>>

IdxExists == phase = "committed"
Building == phase \in {"started", "ended", "prepared"}
Gone(ph) == ph \in {"none", "aborted", "dropped"}
Indexable(h) == {r \in Rows : h[r] \in {"live", "dead", "old"}}
Live(h) == {r \in Rows : h[r] = "live"}
EmptyHeap == [r \in Rows |-> "none"]

Init ==
  /\ heap = EmptyHeap
  /\ scope = InitScope
  /\ phase = "none"
  /\ iset = {}
  /\ ishape = 0
  /\ ilsa = 0
  /\ hz = {}
  /\ bextra = 0
  /\ dok = FALSE
  /\ dset = {}
  /\ dshape = 0
  /\ dlsa = 0
  /\ log = [i \in 1..MaxLog |-> NoRec]
  /\ len = 0
  /\ cp = [pos |-> 0, heap |-> EmptyHeap, scope |-> InitScope, phase |-> "none"]
  /\ bk = [st |-> "none", pos |-> 0, heap |-> EmptyHeap, scope |-> InitScope, phase |-> "none", ok |-> FALSE,
           set |-> {}, shape |-> 0, lsa |-> 0, cpos |-> 0, epos |-> 0]
  /\ rphase = "idle"
  /\ rkind = "none"
  /\ rpos = 0
  /\ rstop = 0
  /\ rheap = EmptyHeap
  /\ rscope = {}
  /\ rdesc = {}
  /\ rexists = FALSE
  /\ rok = FALSE
  /\ rset = {}
  \* dead-ok: dead only in the `BuildNote` instance of `Append` (the other instances evaluate them): `BuildNote` is the `per_row_re...
  /\ rshape = 0
  /\ rlsa = 0
  /\ rpend = FALSE
  /\ rcommitted = FALSE
  /\ rcorrupt = FALSE
  /\ rskipped = FALSE
  /\ rapplied = FALSE
  /\ rcpos = 0
  /\ rstartpos = 0
  /\ rprepared = FALSE
  /\ rindoubt = FALSE
  /\ rdropped = FALSE
  /\ rrebuilt = FALSE
  /\ rfailed = FALSE

Append(rec) == /\ len < MaxLog
               /\ log' = [log EXCEPT ![len + 1] = rec]
               /\ len' = len + 1

\* a DML or vacuum record; hasIdx: it also changed a page of the committed index
RowRec(kind, r) == [k |-> kind, r |-> r, hasIdx |-> IdxExists, pset |-> iset, pshape |-> ishape, hset |-> {},
                    shape |-> 0, scope |-> {}]
Touch == ilsa' = IF IdxExists THEN len + 1 ELSE ilsa

------------------------------------------------------------------------------
(* the original run *)

\* locator_insert_force: heap insert, then the key insert on every committed index (physiological)
Ins(r) ==
  /\ rphase = "idle" /\ ~Building /\ r \in scope /\ heap[r] = "none"
  /\ Append(RowRec("ins", r))
  /\ heap' = [heap EXCEPT ![r] = "live"]
  /\ iset' = IF IdxExists THEN iset \cup {r} ELSE iset
  /\ Touch
  /\ UNCHANGED <<scope, phase, ishape, hz, bextra, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

\* locator_delete_force: the MVCC delete stamps the delete id on the heap record and on every index entry
Del(r) ==
  /\ rphase = "idle" /\ ~Building /\ heap[r] = "live"
  /\ Append(RowRec("del", r))
  /\ heap' = [heap EXCEPT ![r] = "dead"]
  /\ Touch
  /\ UNCHANGED <<scope, phase, iset, ishape, hz, bextra, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

\* the vacuum horizon (oldest visible MVCCID) passes the delete: not logged
Advance(r) ==
  /\ rphase = "idle" /\ heap[r] = "dead"
  /\ heap' = [heap EXCEPT ![r] = "old"]
  /\ UNCHANGED <<scope, phase, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, log, len, cp, bk>>
  /\ UNCHANGED rcv

\* vacuum: the index entries of the committed indexes first, then the heap record; runs while a build runs
Vacuum(r) ==
  /\ rphase = "idle" /\ heap[r] = "old"
  /\ Append(RowRec("vac", r))
  /\ heap' = [heap EXCEPT ![r] = "gone"]
  /\ iset' = IF IdxExists THEN iset \ {r} ELSE iset
  /\ Touch
  /\ UNCHANGED <<scope, phase, ishape, hz, bextra, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

\* vacuum's pass over a built index (asked for by the build-end record) removes an entry whose row vacuum
\* removed from the heap while the build ran
VacuumLate(r) ==
  /\ rphase = "idle" /\ IdxExists /\ r \in iset /\ heap[r] = "gone"
  /\ Append(RowRec("vidx", r))
  /\ iset' = iset \ {r}
  /\ Touch
  /\ UNCHANGED <<heap, scope, phase, ishape, hz, bextra, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

\* the catalog widens the index to a new, empty class (ADD PARTITION under a spanning unique index): logged as
\* physical catalog records, the index keeps its BTID
Alter ==
  /\ rphase = "idle" /\ ~Building /\ scope /= Rows
  /\ Append([NoRec EXCEPT !.k = "alter"])
  /\ scope' = Rows
  /\ UNCHANGED <<heap, phase, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

\* dead-ok: `BuildNote` body, mutant only
\* build-start record, then the scan and the page writes (no content redo); hz is the horizon
BuildStart ==
  /\ rphase = "idle" /\ phase = "none"
  /\ \E s \in Shapes :
       /\ Append([k |-> "start", r |-> 0, hasIdx |-> FALSE, pset |-> {}, pshape |-> 0,
                  hset |-> {r \in Rows : heap[r] = "old"}, shape |-> 0, scope |-> scope])
       /\ phase' = "started"
       /\ iset' = {r \in scope : heap[r] \in {"live", "dead"}}
       /\ ishape' = s
       /\ hz' = {r \in Rows : heap[r] = "old"}
  /\ UNCHANGED <<heap, scope, ilsa, bextra, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

\* mutant only: a per-row record of the build (RVBT_MVCC_NOTIFY_VACUUM, RVBT_GET_NEWPAGE today)
BuildNote ==
  /\ rphase = "idle" /\ phase = "started" /\ Mutant = "per_row_record" /\ bextra = 0 /\ iset /= {}
  /\ Append([NoRec EXCEPT !.k = "note"])
  /\ bextra' = 1
  /\ UNCHANGED <<heap, scope, phase, iset, ishape, ilsa, hz, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

\* durability gate: the build's pages are flushed and fsynced
Gate ==
  /\ rphase = "idle" /\ phase \in {"started", "ended", "committed"} /\ ~dok
  /\ dok' = TRUE
  /\ dset' = iset
  /\ dshape' = ishape
  /\ dlsa' = IF ilsa > len THEN ilsa ELSE len
  /\ UNCHANGED <<heap, scope, phase, iset, ishape, ilsa, hz, bextra, log, len, cp, bk>> /\ UNCHANGED rcv

\* page flush of later changes of a committed index (WAL: the log is already durable)
Flush ==
  /\ rphase = "idle" /\ IdxExists /\ dok /\ dlsa < ilsa
  /\ dset' = iset
  /\ dlsa' = ilsa
  /\ UNCHANGED <<heap, scope, phase, iset, ishape, ilsa, hz, bextra, dok, dshape, log, len, cp, bk>>
  /\ UNCHANGED rcv

BuildEnd ==
  /\ rphase = "idle" /\ phase = "started"
  /\ dok \/ Mutant = "no_gate"
  /\ Append([k |-> "end", r |-> 0, hasIdx |-> FALSE, pset |-> {}, pshape |-> 0, hset |-> hz, shape |-> ishape,
             scope |-> scope])
  /\ phase' = "ended"
  /\ UNCHANGED <<heap, scope, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

\* 2PC prepare of the build's transaction
BuildPrepare ==
  /\ rphase = "idle" /\ phase = "ended"
  /\ Append([NoRec EXCEPT !.k = "prepare"])
  /\ phase' = "prepared"
  /\ UNCHANGED <<heap, scope, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

BuildCommit ==
  /\ rphase = "idle" /\ phase \in {"ended", "prepared"}
  /\ Append([NoRec EXCEPT !.k = "commit"])
  /\ phase' = "committed"
  /\ UNCHANGED <<heap, scope, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

BuildAbort ==
  /\ rphase = "idle" /\ Building
  /\ Append([NoRec EXCEPT !.k = "abort"])
  /\ phase' = "aborted"
  /\ iset' = {}
  /\ dok' = FALSE
  /\ UNCHANGED <<heap, scope, ishape, ilsa, hz, bextra, dset, dshape, dlsa, cp, bk>> /\ UNCHANGED rcv

\* a checkpoint's redo start is never past a change not yet on disk (log_page_buffer.c logpb_checkpoint: the
\* smallest oldest_unflush_lsa); modeled as: taken only when the committed index has no unflushed change
Unflushed == IdxExists /\ dlsa < ilsa

\* DROP INDEX, committed: the file is destroyed; a deallocated page carries the LSA of its deallocation record
\* (page_buffer.c pgbuf_dealloc_page, RVPGBUF_DEALLOC), so redo of an older record on it is skipped
Drop ==
  /\ rphase = "idle" /\ IdxExists
  /\ Append([NoRec EXCEPT !.k = "drop"])
  /\ phase' = "dropped"
  /\ iset' = {}
  /\ dset' = {}
  /\ dlsa' = len + 1
  /\ UNCHANGED <<heap, scope, ishape, ilsa, hz, bextra, dok, dshape, cp, bk>> /\ UNCHANGED rcv

Checkpoint ==
  /\ rphase = "idle" /\ cp.pos < len /\ ~Unflushed
  /\ cp' = [pos |-> len, heap |-> heap, scope |-> scope, phase |-> phase]
  /\ UNCHANGED <<heap, scope, phase, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, log, len, bk>>
  /\ UNCHANGED rcv

\* backupdb: replay will start at this log position (the last checkpoint's redo start)
BackupBegin ==
  /\ rphase = "idle" /\ bk.st = "none" /\ ~Unflushed
  /\ bk' = [bk EXCEPT !.st = "begun", !.pos = len, !.heap = heap, !.scope = scope, !.phase = phase]
  /\ UNCHANGED <<heap, scope, phase, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, log, len, cp>>
  /\ UNCHANGED rcv

\* backupdb copies the index pages from the disk, at any later moment; the backup ends there (epos)
BackupCopy ==
  /\ rphase = "idle" /\ bk.st = "begun"
  /\ bk' = [bk EXCEPT !.st = "copied", !.ok = dok, !.set = dset, !.shape = dshape, !.lsa = dlsa, !.cpos = len,
                    !.epos = len]
  /\ UNCHANGED <<heap, scope, phase, iset, ishape, ilsa, hz, bextra, dok, dset, dshape, dlsa, log, len, cp>>
  /\ UNCHANGED rcv

------------------------------------------------------------------------------
(* recovery *)

\* restoredb from the backup, to any stop point not before the backup's end (log_page_buffer.c
\* logpb_check_stop_at_time refuses an earlier one)
MediaStart ==
  /\ rphase = "idle" /\ bk.st = "copied"
  /\ \E s \in bk.epos..len : rstop' = s
  \* dead-ok: dead only in the `vidx` instance of `IdxRedo`: `VacuumLate` requires a committed index, so a `vidx` record always has...
  /\ rphase' = "replay"
  /\ rkind' = "media"
  /\ rpos' = bk.pos
  /\ rheap' = bk.heap
  /\ rscope' = bk.scope
  /\ rexists' = ~Gone(bk.phase)
  /\ rok' = bk.ok
  /\ rset' = bk.set
  /\ rshape' = bk.shape
  /\ rlsa' = bk.lsa
  \* dead-ok: the C2 violation branch; reached only by mutants
  /\ rcpos' = bk.cpos
  /\ rcommitted' = (bk.phase = "committed")
  /\ rprepared' = (bk.phase = "prepared")
  /\ rdropped' = (bk.phase = "dropped")
  /\ UNCHANGED <<rdesc, rpend, rcorrupt, rskipped, rapplied, rstartpos, rindoubt, rrebuilt, rfailed>> /\ UNCHANGED orig

\* restart after a crash: the last checkpoint, the disk as it is, the whole log
CrashStart ==
  /\ rphase = "idle"
  /\ rphase' = "replay"
  /\ rkind' = "crash"
  /\ rstop' = len
  /\ rpos' = cp.pos
  /\ rheap' = cp.heap
  /\ rscope' = cp.scope
  /\ rexists' = ~Gone(cp.phase)
  /\ rok' = dok
  /\ rset' = dset
  /\ rshape' = dshape
  /\ rlsa' = dlsa
  /\ rcpos' = cp.pos
  /\ rcommitted' = (cp.phase = "committed")
  /\ rprepared' = (cp.phase = "prepared")
  /\ rdropped' = (cp.phase = "dropped")
  /\ UNCHANGED <<rdesc, rpend, rcorrupt, rskipped, rapplied, rstartpos, rindoubt, rrebuilt, rfailed>> /\ UNCHANGED orig

Deferring == rkind = "media" \/ CrashRebuild

\* redo of a physiological index record at log position p
IdxRedo(rec, p, newset) ==
  IF ~rec.hasIdx
    THEN UNCHANGED <<rset, rcorrupt, rskipped, rapplied>>
  ELSE IF rpend /\ Mutant /= "no_skip"
    THEN /\ rskipped' = TRUE
         /\ UNCHANGED <<rset, rcorrupt, rapplied>>
  ELSE IF rok /\ p <= rlsa
    THEN UNCHANGED <<rset, rcorrupt, rskipped, rapplied>>
  \* dead-ok: the `replay_at_end` mutant branch
  ELSE IF rok /\ rset = rec.pset /\ rshape = rec.pshape
    THEN /\ rset' = newset
         /\ rapplied' = TRUE
         /\ UNCHANGED <<rcorrupt, rskipped>>
  ELSE /\ rcorrupt' = TRUE
       /\ UNCHANGED <<rset, rskipped, rapplied>>

\* a build-end record at position p needs no rebuild when the image already holds the build's pages
Covered(p) == IF Mutant = "covered_by_start" THEN rstartpos <= rcpos ELSE p <= rcpos

ReplayStep ==
  /\ rphase = "replay" /\ rpos < rstop
  /\ rpos' = rpos + 1
  /\ LET rec == log[rpos + 1]
         p == rpos + 1
     IN
     \* dead-ok: the last ELSE: replay never reaches a `nop` or `note` slot in the correct variant (rstop <= len, `note` is mutant only)
     IF rec.k = "ins" THEN
            /\ rheap' = [rheap EXCEPT ![rec.r] = "live"]
            /\ IdxRedo(rec, p, rset \cup {rec.r})
            /\ UNCHANGED <<rscope, rdesc, rexists, rok, rshape, rpend, rcommitted, rstartpos, rprepared, rdropped>>
     ELSE IF rec.k = "del" THEN
            /\ rheap' = [rheap EXCEPT ![rec.r] = "dead"]
            /\ IdxRedo(rec, p, rset)
            /\ UNCHANGED <<rscope, rdesc, rexists, rok, rshape, rpend, rcommitted, rstartpos, rprepared, rdropped>>
     ELSE IF rec.k = "vac" THEN
            /\ rheap' = [rheap EXCEPT ![rec.r] = "gone"]
            /\ IdxRedo(rec, p, rset \ {rec.r})
            /\ UNCHANGED <<rscope, rdesc, rexists, rok, rshape, rpend, rcommitted, rstartpos, rprepared, rdropped>>
     ELSE IF rec.k = "vidx" THEN
            /\ IdxRedo(rec, p, rset \ {rec.r})
            /\ UNCHANGED <<rheap, rscope, rdesc, rexists, rok, rshape, rpend, rcommitted, rstartpos, rprepared,
                           rdropped>>
     ELSE IF rec.k = "alter" THEN
            /\ rscope' = Rows
            /\ UNCHANGED <<rheap, rdesc, rexists, rok, rset, rshape, rpend, rcommitted, rcorrupt, rskipped,
                           rapplied, rstartpos, rprepared, rdropped>>
     ELSE IF rec.k = "start" THEN
            \* the index file is created and its sectors reserved (logged); the page content is not logged
            /\ rexists' = TRUE
            /\ rstartpos' = p
            /\ rdesc' = rec.scope
            /\ rok' = IF Mutant = "replay_at_end" THEN FALSE ELSE rok
            /\ UNCHANGED <<rheap, rscope, rset, rshape, rpend, rcommitted, rcorrupt, rskipped, rapplied, rprepared,
                           rdropped>>
     ELSE IF rec.k = "end" THEN
            IF Mutant = "replay_at_end"
              THEN /\ rok' = TRUE
                   /\ rset' = {r \in Indexable(rheap) : r \in rec.scope /\ r \notin rec.hset}
                   /\ rshape' = rec.shape
                   /\ UNCHANGED <<rheap, rscope, rdesc, rexists, rpend, rcommitted, rcorrupt, rskipped, rapplied,
                                  rstartpos, rprepared, rdropped>>
              ELSE /\ rexists' = TRUE
                   /\ rdesc' = rec.scope
                   /\ rpend' = (rpend \/ (Deferring /\ ~Covered(p)))
                   /\ UNCHANGED <<rheap, rscope, rok, rset, rshape, rcommitted, rcorrupt, rskipped, rapplied,
                                  rstartpos, rprepared, rdropped>>
     ELSE IF rec.k = "prepare" THEN
            /\ rprepared' = TRUE
            /\ UNCHANGED <<rheap, rscope, rdesc, rexists, rok, rset, rshape, rpend, rcommitted, rcorrupt, rskipped,
                           rapplied, rstartpos, rdropped>>
     ELSE IF rec.k = "commit" THEN
            /\ rcommitted' = TRUE
            /\ UNCHANGED <<rheap, rscope, rdesc, rexists, rok, rset, rshape, rpend, rcorrupt, rskipped, rapplied,
                           rstartpos, rprepared, rdropped>>
     ELSE IF rec.k = "abort" THEN
            /\ rexists' = FALSE
            /\ rok' = FALSE
            /\ rpend' = FALSE
            /\ UNCHANGED <<rheap, rscope, rdesc, rset, rshape, rcommitted, rcorrupt, rskipped, rapplied, rstartpos,
                           rprepared, rdropped>>
     ELSE IF rec.k = "drop" THEN
            \* the file destroy is replayed: the index leaves the pending set
            /\ rexists' = FALSE
            /\ rok' = FALSE
            /\ rpend' = FALSE
            /\ rdropped' = TRUE
            /\ UNCHANGED <<rheap, rscope, rdesc, rset, rshape, rcommitted, rcorrupt, rskipped, rapplied, rstartpos,
                           rprepared>>
     ELSE UNCHANGED <<rheap, rscope, rdesc, rexists, rok, rset, rshape, rpend, rcommitted, rcorrupt, rskipped,
                      rapplied, rstartpos, rprepared, rdropped>>
  /\ UNCHANGED <<rphase, rkind, rstop, rlsa>> /\ UNCHANGED rfix /\ UNCHANGED orig

\* the in-place rebuild of a pending index, from the recovered heap with the recovered catalog's definition
Rebuild ==
  /\ rset' = Indexable(rheap) \cap (IF Mutant = "desc_from_start" THEN rdesc ELSE rscope)
  /\ rok' = TRUE
  /\ rshape' = 1
  /\ rpend' = FALSE
  /\ rrebuilt' = TRUE

\* end of recovery (redo, undo): a build not committed at the stop point is undone (its file destroyed) unless
\* its transaction is prepared, which keeps it pending and locked
RecoverFinish ==
  /\ rphase = "replay" /\ rpos = rstop
  /\ rphase' = "boot"
  /\ IF rexists /\ ~rcommitted /\ rprepared /\ Mutant /= "indoubt_dropped"
       THEN /\ rindoubt' = TRUE
            /\ UNCHANGED <<rexists, rok, rpend>>
     ELSE IF rexists /\ ~rcommitted /\ Mutant /= "keep_loser"
       THEN /\ rexists' = FALSE
            /\ rok' = FALSE
            /\ rpend' = FALSE
            /\ rindoubt' = rprepared
     ELSE UNCHANGED <<rexists, rok, rpend, rindoubt>>
  /\ UNCHANGED <<rkind, rpos, rstop, rheap, rscope, rdesc, rset, rshape, rlsa, rcommitted, rcorrupt, rskipped,
                 rapplied, rcpos, rstartpos, rprepared, rdropped, rrebuilt, rfailed>>
  /\ UNCHANGED orig

NeedsRebuild == rexists /\ rcommitted /\ rpend

\* boot, before the database opens: the rebuild of a committed pending index
BootRebuild ==
  /\ rphase = "boot" /\ NeedsRebuild /\ Mutant /= "no_rebuild"
  /\ Rebuild
  /\ UNCHANGED <<rphase, rkind, rpos, rstop, rheap, rscope, rdesc, rexists, rlsa, rcommitted, rcorrupt, rskipped,
                 rapplied, rcpos, rstartpos, rprepared, rindoubt, rdropped, rfailed>>
  /\ UNCHANGED orig

\* the rebuild fails or the process is killed in it: the file is half built, the pending mark stays on disk and
\* the next start tries again
BootRebuildFail ==
  /\ rphase = "boot" /\ NeedsRebuild /\ ~rfailed
  /\ rfailed' = TRUE
  /\ rok' = FALSE
  /\ rset' = {}
  /\ rpend' = (Mutant /= "fail_clears_pending")
  /\ UNCHANGED <<rphase, rkind, rpos, rstop, rheap, rscope, rdesc, rexists, rshape, rlsa, rcommitted, rcorrupt,
                 rskipped, rapplied, rcpos, rstartpos, rprepared, rindoubt, rdropped, rrebuilt>>
  /\ UNCHANGED orig

\* the database opens only with no committed index left pending
Open ==
  /\ rphase = "boot" /\ (~NeedsRebuild \/ Mutant = "no_rebuild")
  /\ rphase' = "done"
  /\ UNCHANGED <<rkind, rpos, rstop, rheap, rscope, rdesc, rexists, rok, rset, rshape, rlsa, rpend, rcommitted,
                 rcorrupt, rskipped, rapplied, rcpos, rstartpos, rprepared, rindoubt, rdropped, rrebuilt, rfailed>>
  /\ UNCHANGED orig

\* the coordinator's decision reaches an in-doubt build after recovery (log_2pc.c): commit rebuilds a pending
\* index under the locks the prepared transaction got back (lock_manager.c lock_reacquire_crash_locks)
ResolveCommit ==
  /\ rphase = "done" /\ rindoubt
  /\ rindoubt' = FALSE
  /\ rcommitted' = TRUE
  /\ IF rexists /\ rpend /\ Mutant /= "no_rebuild"
       THEN Rebuild
       ELSE UNCHANGED <<rok, rset, rshape, rpend, rrebuilt>>
  /\ UNCHANGED <<rphase, rkind, rpos, rstop, rheap, rscope, rdesc, rexists, rlsa, rcorrupt, rskipped, rapplied,
                 rcpos, rstartpos, rprepared, rdropped, rfailed>>
  /\ UNCHANGED orig

ResolveAbort ==
  /\ rphase = "done" /\ rindoubt
  /\ rindoubt' = FALSE
  /\ rexists' = FALSE
  /\ rok' = FALSE
  /\ rpend' = FALSE
  /\ UNCHANGED <<rphase, rkind, rpos, rstop, rheap, rscope, rdesc, rset, rshape, rlsa, rcommitted, rcorrupt,
                 rskipped, rapplied, rcpos, rstartpos, rprepared, rdropped, rrebuilt, rfailed>>
  /\ UNCHANGED orig

Terminated == rphase = "done" /\ ~rindoubt /\ UNCHANGED vars

Next ==
  \/ \E r \in Rows : Ins(r) \/ Del(r) \/ Advance(r) \/ Vacuum(r) \/ VacuumLate(r)
  \/ Alter \/ BuildStart \/ BuildNote \/ Gate \/ Flush \/ BuildEnd \/ BuildPrepare \/ BuildCommit \/ BuildAbort
  \/ Drop \/ Checkpoint \/ BackupBegin \/ BackupCopy
  \/ MediaStart \/ CrashStart \/ ReplayStep \/ RecoverFinish \/ BootRebuild \/ BootRebuildFail \/ Open
  \/ ResolveCommit \/ ResolveAbort
  \/ Terminated

Spec == Init /\ [][Next]_vars

------------------------------------------------------------------------------
TypeOK ==
  /\ heap \in [Rows -> RowStates]
  /\ scope \subseteq Rows
  /\ phase \in Phases
  /\ iset \subseteq Rows
  /\ ishape \in 0..2
  /\ dok \in BOOLEAN
  /\ len \in 0..MaxLog
  /\ ilsa \in 0..MaxLog /\ dlsa \in 0..MaxLog
  /\ rphase \in {"idle", "replay", "boot", "done"}
  /\ rkind \in {"none", "media", "crash"}
  /\ rpos \in 0..MaxLog /\ rstop \in 0..MaxLog
  /\ rheap \in [Rows -> RowStates]
  /\ rset \subseteq Rows

Settled == rphase = "done" /\ ~rindoubt

(* C1: after recovery to any stop point, an index that exists holds an entry for every live row *)
RecoveredCoversLive == Settled /\ rexists => rok /\ Live(rheap) \subseteq rset

(* C2: recovery never applies a physiological index record to a page image other than the one it was written on *)
NoCorruptRedo == ~rcorrupt

(* C3: after recovery the index exists exactly when its build committed at or before the stop point and the
   index was not dropped since *)
ExistsIffCommitted == Settled => (rexists <=> (rcommitted /\ ~rdropped))

(* C4: the build logs nothing whose count grows with the index: only the start and the end record *)
BuildLogConstant == bextra = 0

\* witnesses
NotSkippedThenRebuilt == ~(Settled /\ rskipped /\ rexists /\ rrebuilt /\ Live(rheap) /= {})
NotRedoOnImage == ~(Settled /\ rkind = "media" /\ rapplied /\ rexists)
NotPitrDropped == ~(Settled /\ rstop < len /\ ~rexists /\ bk.phase = "none" /\ phase = "committed")
NotCrashRedoOnDisk == ~(Settled /\ rkind = "crash" /\ rapplied /\ rexists /\ cp.phase = "none")
NotOverlapRebuilt == ~(Settled /\ rkind = "media" /\ rexists /\ rrebuilt /\ bk.phase = "started")
NotCoveredUsed == ~(Settled /\ rkind = "media" /\ rexists /\ rstartpos > 0 /\ ~rrebuilt /\ Live(rheap) /= {})
NotWidenedRebuilt == ~(Settled /\ rkind = "media" /\ rexists /\ rrebuilt /\ N \in rset)
NotIndoubtCommitRebuilt == ~(Settled /\ rprepared /\ rexists /\ rrebuilt /\ Live(rheap) /= {})
NotDroppedWhilePending == ~(Settled /\ rdropped /\ rskipped)
NotRetriedAfterFail == ~(Settled /\ rfailed /\ rexists /\ rrebuilt /\ Live(rheap) /= {})
=============================================================================
