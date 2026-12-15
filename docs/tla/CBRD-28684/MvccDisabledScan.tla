------------------------------ MODULE MvccDisabledScan ------------------------------
(* CBRD-28684: a sequential heap scan of an MVCC-disabled class (_db_serial) while the same statement
   calls NEXT_VALUE, which rewrites a serial row where it lies (a top operation, no new version).

   One statement scans one class.  Its rows 1..NR lie PerPage to a heap page, in scan order.
     cls "ser"  _db_serial: MVCC-disabled, a read sees the row as it is now
     cls "ord"  an ordinary class: the statement cannot change its rows while it reads them
                (CBRD-27579 refuses DML inside a query) and other transactions' changes are not in
                the snapshot, so only its read mode matters (C3)
   The scan's read mode is decided once, when the scan opens:
     "fixed"   래치 유지 스캔: the page stays read-latched between rows
     "cached"  페이지 복사 스캔: the page is copied at its first row, its later rows come from the copy
     "copy"    COPY 읽기: the page is fixed for each row, the row copied, the page let go
   opener "main": an open by the main thread (qexec_open_scan; also a parallel heap scan's driving scan,
   whose workers take the flag from it); "px": the inner scan of a parallel worker's join chain
   (px_scan_pre_execution_info.cpp open_inner_scan), which decides its own flag.
   innermost: the scan is the innermost of its block's chain (only that one may be fixed).
   waits: the block evaluates, for each row, something that may start a statement or wait
   (qexec_block_waits_per_row: NEXT_VALUE, a stored function, a correlated subquery).

   DecideAt (open decision): where "no cached scan on an MVCC-disabled class" is decided.
     "none"      develop: nowhere (the defect)
     "eligible"  qexec_is_cached_scan_eligible (design.md 후보 B; 후보 A's XASL flag is read there too)
     "scanopen"  scan_open_heap_scan, which every heap scan open passes
   PxOwnWrite: the statement's NEXT_VALUE can complete while a parallel worker's inner scan is between two rows
   of a page.  A worker never calls it itself (a direct NEXT_VALUE keeps the scan serial, px_scan_checker.cpp
   regu_opcode_may_wait; a function that is not PARALLEL_ENABLE stays out of the worker, CANNOT_RUN_IN_WORKER;
   a PARALLEL_ENABLE function cannot call the DB server, compile error); the leader does, evaluating the select
   list of rows the workers hand over one by one ("gather: row by row") while they keep scanning.
   Mutant: "none" | "fixed_despite_waits" (no qexec_block_waits_per_row) | "no_cache_any" (every class
   loses the cached scan).
   Other: another transaction's NEXT_VALUE, which write-latches the row's page, rewrites the row and lets
   the page go. *)
EXTENDS Naturals

CONSTANTS NR, PerPage, MaxOwn, MaxOther, DecideAt, PxOwnWrite, Mutant
\* apalache-type: NR Int
\* apalache-type: PerPage Int
\* apalache-type: MaxOwn Int
\* apalache-type: MaxOther Int
\* apalache-type: DecideAt Str
\* apalache-type: PxOwnWrite Bool
\* apalache-type: Mutant Str

VARIABLES cls, opener, innermost, waits, pc, mode, i, ver, startVer, cp, cver, held, own, nOwn,
  oth, ot, nOther, stale, selfWait, lostCache, ownSeen, otherSeen, ordCopyRead
\* apalache-type: cls Str
\* apalache-type: opener Str
\* apalache-type: innermost Bool
\* apalache-type: waits Bool
\* apalache-type: pc Str
\* apalache-type: mode Str
\* apalache-type: i Int
\* apalache-type: ver Int -> Int
\* apalache-type: startVer Int -> Int
\* apalache-type: cp Int
\* apalache-type: cver Int -> Int
\* apalache-type: held Int
\* apalache-type: own Int -> Int
\* apalache-type: nOwn Int
\* apalache-type: oth Str
\* apalache-type: ot Int
\* apalache-type: nOther Int
\* apalache-type: stale Bool
\* apalache-type: selfWait Bool
\* apalache-type: lostCache Bool
\* apalache-type: ownSeen Bool
\* apalache-type: otherSeen Bool
\* apalache-type: ordCopyRead Bool

vars == <<cls, opener, innermost, waits, pc, mode, i, ver, startVer, cp, cver, held, own, nOwn,
          oth, ot, nOther, stale, selfWait, lostCache, ownSeen, otherSeen, ordCopyRead>>

Rows == 1..NR
Pg(r) == (r - 1) \div PerPage + 1
NPages == Pg(NR)

\* the statement can call NEXT_VALUE while it scans: only a block compiled to wait per row does, and between the
\* rows of a parallel worker's inner scan only the leader's select list (PxOwnWrite); on "ord" its writes reach
\* rows it does not scan
CanOwn == cls = "ser" /\ waits /\ (opener = "px" => PxOwnWrite) /\ nOwn < MaxOwn

Init ==
  /\ cls \in {"ser", "ord"} /\ opener \in {"main", "px"} /\ innermost \in BOOLEAN /\ waits \in BOOLEAN
  /\ pc = "open" /\ mode = "none" /\ i = 1
  /\ ver = [r \in Rows |-> 1] /\ startVer = [r \in Rows |-> 1]
  /\ cp = 0 /\ cver = [r \in Rows |-> 0] /\ held = 0
  /\ own = [r \in Rows |-> 0] /\ nOwn = 0
  /\ oth = "idle" /\ ot = 1 /\ nOther = 0
  /\ stale = FALSE /\ selfWait = FALSE /\ lostCache = FALSE
  /\ ownSeen = FALSE /\ otherSeen = FALSE /\ ordCopyRead = FALSE

(* query_executor.c qexec_execute_mainblock_internal: fixed_scan_xasl is the innermost scan node unless a
   node of the chain waits per row (qexec_block_waits_per_row); px: open_inner_scan, chain_waits.
   The cached gate is spec_level 0 (every spec_list scan); qexec_open_scan ANDs it with
   qexec_is_cached_scan_eligible (!fixed); the px inner scan sets inner_cached_scan = !fixed itself;
   scan_open_heap_scan keeps scan_id->cached_scan = cached_scan && S_HEAP_SCAN and hands it to
   heap_scancache_start (copy_to_local_cache). *)
Open ==
  /\ pc = "open"
  /\ LET fixed == innermost /\ (~waits \/ Mutant = "fixed_despite_waits")
         elig == IF opener = "main" THEN ~fixed /\ ~(DecideAt = "eligible" /\ cls = "ser") ELSE ~fixed
         cached == elig /\ ~(DecideAt = "scanopen" /\ cls = "ser") /\ Mutant # "no_cache_any"
     IN /\ mode' = IF fixed THEN "fixed" ELSE IF cached THEN "cached" ELSE "copy"
        /\ lostCache' = (cls = "ord" /\ ~fixed /\ ~cached)
  /\ pc' = "read" /\ startVer' = ver
  /\ UNCHANGED <<cls, opener, innermost, waits, i, ver, cp, cver, held, own, nOwn, oth, ot, nOther,
                 stale, selfWait, ownSeen, otherSeen, ordCopyRead>>

\* the row's value as the scan reads it (val), and what the ghosts record of it
Got(val) ==
  /\ stale' = (stale \/ val < own[i])
  /\ ownSeen' = (ownSeen \/ (own[i] > 0 /\ val >= own[i]))
  /\ otherSeen' = (otherSeen \/ (cls = "ser" /\ val > startVer[i] /\ val > own[i]))
  /\ pc' = "eval"

\* heap_next: the fixed scan fixes the row's page when it is a new one (ordered fix, the old page let go)
ReadFixed ==
  /\ pc = "read" /\ mode = "fixed"
  /\ held' = Pg(i)
  /\ Got(ver[i])
  /\ UNCHANGED <<cls, opener, innermost, waits, mode, i, ver, startVer, cp, cver, own, nOwn, oth, ot, nOther,
                 selfWait, lostCache, ordCopyRead>>

(* heap_next_internal: a page not in the local cache is fixed, copied (pgbuf_copy_page_for_scan) and let
   go once a visible row is returned; a row of the page in the cache is read from the copy *)
ReadCached ==
  /\ pc = "read" /\ mode = "cached"
  /\ IF cp = Pg(i)
       THEN /\ Got(cver[i]) /\ UNCHANGED <<cp, cver>>
       ELSE /\ cp' = Pg(i)
            /\ cver' = [r \in Rows |-> IF Pg(r) = Pg(i) THEN ver[r] ELSE cver[r]]
            /\ Got(ver[i])
  /\ ordCopyRead' = (ordCopyRead \/ (cls = "ord" /\ cp = Pg(i)))
  /\ UNCHANGED <<cls, opener, innermost, waits, mode, i, ver, startVer, held, own, nOwn, oth, ot, nOther,
                 selfWait, lostCache>>

\* heap_next in COPY mode: fix the page, copy the row, let the page go (cache_last_fix_page false)
ReadCopy ==
  /\ pc = "read" /\ mode = "copy"
  /\ Got(ver[i])
  /\ UNCHANGED <<cls, opener, innermost, waits, mode, i, ver, startVer, cp, cver, held, own, nOwn, oth, ot,
                 nOther, selfWait, lostCache, ordCopyRead>>

(* serial.c xserial_get_next_value_internal: heap_get_visible_version on a modify scan cache write-latches
   the serial's page; serial_update_serial_object rewrites the row there; heap_scancache_end lets it go *)
OwnNextValue(s) ==
  /\ pc = "eval" /\ CanOwn /\ held # Pg(s)
  /\ ver' = [ver EXCEPT ![s] = ver[s] + 1]
  /\ own' = [own EXCEPT ![s] = ver[s] + 1]
  /\ nOwn' = nOwn + 1
  /\ UNCHANGED <<cls, opener, innermost, waits, pc, mode, i, startVer, cp, cver, held, oth, ot, nOther,
                 stale, selfWait, lostCache, ownSeen, otherSeen, ordCopyRead>>

(* the same write latch on the page the statement's own fixed scan holds: pgbuf_latch_bcb_upon_fix waits for
   the thread itself until page_latch_timeout_in_msecs (optdebug: assert; release: the statement fails) *)
OwnSelfWait(s) ==
  /\ pc = "eval" /\ CanOwn /\ held = Pg(s)
  \* dead-ok: `OwnSelfWait`'s effect; violation ghost: the statement writes only when its block waits per row (`CanOwn` needs `wait...
  /\ selfWait' = TRUE /\ pc' = "done" /\ held' = 0 /\ cp' = 0
  /\ UNCHANGED <<cls, opener, innermost, waits, mode, i, ver, startVer, cver, own, nOwn, oth, ot, nOther,
                 stale, lostCache, ownSeen, otherSeen, ordCopyRead>>

\* the block takes the row and asks the scan for the next one
Advance ==
  /\ pc = "eval"
  /\ IF i < NR THEN i' = i + 1 /\ pc' = "read" ELSE pc' = "end" /\ UNCHANGED i
  /\ UNCHANGED <<cls, opener, innermost, waits, mode, ver, startVer, cp, cver, held, own, nOwn, oth, ot,
                 nOther, stale, selfWait, lostCache, ownSeen, otherSeen, ordCopyRead>>

\* scan_end_scan -> heap_scancache_end: the fixed page and the local copy go
Finish ==
  /\ pc = "end"
  /\ pc' = "done" /\ held' = 0 /\ cp' = 0
  /\ UNCHANGED <<cls, opener, innermost, waits, mode, i, ver, startVer, cver, own, nOwn, oth, ot, nOther,
                 stale, selfWait, lostCache, ownSeen, otherSeen, ordCopyRead>>

\* another transaction asks for a serial's page in write mode
OtherWant(s) ==
  /\ oth = "idle" /\ cls = "ser" /\ nOther < MaxOther
  /\ oth' = "want" /\ ot' = s
  /\ UNCHANGED <<cls, opener, innermost, waits, pc, mode, i, ver, startVer, cp, cver, held, own, nOwn, nOther,
                 stale, selfWait, lostCache, ownSeen, otherSeen, ordCopyRead>>

\* its write latch is granted when the statement's fixed scan does not hold the page; the row is rewritten
OtherWrite ==
  /\ oth = "want" /\ held # Pg(ot)
  /\ ver' = [ver EXCEPT ![ot] = ver[ot] + 1]
  /\ oth' = "idle" /\ nOther' = nOther + 1
  /\ UNCHANGED <<cls, opener, innermost, waits, pc, mode, i, startVer, cp, cver, held, own, nOwn, ot,
                 stale, selfWait, lostCache, ownSeen, otherSeen, ordCopyRead>>

Terminated == pc = "done" /\ oth = "idle" /\ UNCHANGED vars

Next ==
  \/ Open \/ ReadFixed \/ ReadCached \/ ReadCopy
  \/ \E s \in Rows : OwnNextValue(s) \/ OwnSelfWait(s)
  \/ Advance \/ Finish
  \/ \E s \in Rows : OtherWant(s)
  \/ OtherWrite
  \/ Terminated

Spec == Init /\ [][Next]_vars

\* ---------------------------------------------------------------------------------------------------
\* Claims (MAP.md)

\* C1: a row the statement reads is never older than the statement's own NEXT_VALUE of it before the read
NoStaleOwnRead == ~stale
\* C2: the statement's NEXT_VALUE never waits for a page latch its own scan holds
NoSelfWait == ~selfWait
\* C3: a scan of an ordinary class that is not fixed keeps its cached scan (cubrid-tla P83 ghost)
OrdinaryKeepsCache == ~lostCache

TypeOK ==
  /\ cls \in {"ser", "ord"} /\ opener \in {"main", "px"} /\ innermost \in BOOLEAN /\ waits \in BOOLEAN
  /\ pc \in {"open", "read", "eval", "end", "done"}
  /\ mode \in {"none", "fixed", "cached", "copy"}
  /\ 1 <= i /\ i <= NR
  /\ DOMAIN ver = Rows /\ DOMAIN startVer = Rows /\ DOMAIN cver = Rows /\ DOMAIN own = Rows
  /\ \A r \in Rows : ver[r] >= 1 /\ startVer[r] >= 1 /\ cver[r] >= 0 /\ own[r] >= 0
  /\ 0 <= cp /\ cp <= NPages /\ 0 <= held /\ held <= NPages
  /\ 0 <= nOwn /\ nOwn <= MaxOwn /\ 0 <= nOther /\ nOther <= MaxOther
  /\ oth \in {"idle", "want"} /\ 1 <= ot /\ ot <= NR
  /\ stale \in BOOLEAN /\ selfWait \in BOOLEAN /\ lostCache \in BOOLEAN
  /\ ownSeen \in BOOLEAN /\ otherSeen \in BOOLEAN /\ ordCopyRead \in BOOLEAN

\* the mode is decided at open and never changes; the statement holds a page only in a fixed scan, a copy
\* only in a cached scan
ModeOnce == (pc = "open") = (mode = "none")
HeldFixed == held # 0 => mode = "fixed" /\ pc \in {"read", "eval", "end"}
CopyCached == cp # 0 => mode = "cached" /\ pc \in {"read", "eval", "end"}
\* a fixed scan is never one whose block writes for each row (qexec_block_waits_per_row)
FixedNoWaits == mode = "fixed" => ~waits
\* the decision of DecideAt: no cached scan of an MVCC-disabled class where it is decided
SerNotCached ==
  (cls = "ser" /\ (DecideAt = "scanopen" \/ (DecideAt = "eligible" /\ opener = "main"))) => mode # "cached"
\* an ordinary class that is not fixed is cached
OrdCached == (cls = "ord" /\ mode # "none" /\ mode # "fixed") => mode = "cached"
\* the statement's own writes and the version at open never pass the row's version now
OwnBelowLive == \A r \in Rows : own[r] <= ver[r] /\ startVer[r] <= ver[r]
\* the statement writes no row of a class it does not own the writes of
OwnOnlySer == (cls = "ord" \/ (opener = "px" /\ ~PxOwnWrite) \/ ~waits) => \A r \in Rows : own[r] = 0
OtherOnlySer == cls = "ord" => oth = "idle" /\ \A r \in Rows : ver[r] = 1
\* a waiting writer still has its write in the budget
OtherBudget == oth = "want" => nOther < MaxOther

IndInv ==
  /\ TypeOK
  /\ ModeOnce
  /\ HeldFixed
  /\ CopyCached
  /\ FixedNoWaits
  /\ SerNotCached
  /\ OrdCached
  /\ OwnBelowLive
  /\ OwnOnlySer
  /\ OtherOnlySer
  /\ OtherBudget
  /\ NoStaleOwnRead
  /\ NoSelfWait
  /\ OrdinaryKeepsCache

\* ---------------------------------------------------------------------------------------------------
\* Witnesses (expected violated)

\* a serial row the statement bumped is read back with the bumped value
NotOwnSeen == ~ownSeen
\* a read sees another transaction's NEXT_VALUE that came after the scan opened
NotOtherSeen == ~otherSeen
\* another transaction's NEXT_VALUE waits behind the page a fixed scan of _db_serial holds
NotOtherWaits == ~(oth = "want" /\ held = Pg(ot) /\ held # 0)
\* an ordinary class's row is read from the page copy
NotOrdCopyRead == ~ordCopyRead
\* a scan of _db_serial reads row by row (COPY 읽기) while its block can write
NotSerCopyWithWrites == ~(cls = "ser" /\ mode = "copy" /\ waits /\ pc = "done")
=============================================================================
