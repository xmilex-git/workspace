------------------------------- MODULE OidBuf -------------------------------
(* PR 8668 at 342186c9ca: the index scan OID buffer (BTREE_ISCAN_OID_LIST) a scan takes from the server-wide reuse
   list, its OID count limit max_oid_cnt (the soft limit), its capacity (the hard limit), and the range scan's
   iteration that fills it (btree_range_scan_select_visible_oids ()).  Units are OIDs: the parameter P is
   ISCAN_OID_BUFFER_COUNT, a new buffer holds MAX (MinCap, P) (ISCAN_OID_BUFFER_CAPACITY / OR_OID_SIZE; MinCap is two
   pages), a leaf record or an overflow page holds at most PageMax OIDs (MinCap >= 2 * PageMax).  Another session
   changes P at any step (Env).  n is n_oids_read_last_iteration: the OIDs this iteration saved in the buffer.
   A visible-object count v in 0..c per leaf record or page stands for MVCC visibility, concurrent DML and vacuum.
   Mutants: "mb_alloc" (merge-base scan_alloc_iscan_oid_buf_list () and scan_open_index_scan ()), "mb_btree"
   (merge-base "already processed more than soft limit, don't count"), "no_min" (the limit not cut to the capacity),
   "keep_small" (a popped buffer smaller than the parameter kept, only its limit cut), "count_on_empty" (the count
   check without its n > 0 exemption), "skip_key" (the new early end also moves past the key), "no_cap_floor" (a new
   buffer without the two-page floor of ISCAN_OID_BUFFER_CAPACITY). *)
EXTENDS Integers

CONSTANTS S, NK, MaxOvf, PageMax, MinCap, Params, Default, MaxPool, InitPool, Runs, Mutant
ASSUME Assm == /\ NK >= 1 /\ MaxOvf >= 0 /\ PageMax >= 1 /\ MinCap >= 2 * PageMax
               /\ Params \subseteq 1..64 /\ Default \in Params /\ MaxPool >= 1 /\ InitPool \in 0..MaxPool
               /\ Runs >= 1
               /\ Mutant \in {"none", "mb_alloc", "mb_btree", "no_min", "keep_small", "count_on_empty", "skip_key", "no_cap_floor"}
\* apalache-type: S Set(Str)
\* apalache-type: NK Int
\* apalache-type: MaxOvf Int
\* apalache-type: PageMax Int
\* apalache-type: MinCap Int
\* apalache-type: Params Set(Int)
\* apalache-type: Default Int
\* apalache-type: MaxPool Int
\* apalache-type: InitPool Int
\* apalache-type: Runs Int
\* apalache-type: Mutant Str
\* apalache-type: P Int
\* apalache-type: pool Int -> Int
\* apalache-type: pc Str -> Str
\* apalache-type: oc Str -> Int
\* apalache-type: cap Str -> Int
\* apalache-type: mx Str -> Int
\* apalache-type: fresh Str -> Bool
\* apalache-type: k Str -> Int
\* apalache-type: pg Str -> Int
\* apalache-type: n Str -> Int
\* apalache-type: proc Str -> (Int -> Int)
\* apalache-type: runs Str -> Int
\* apalache-type: leafv Int -> Int
\* apalache-type: novf Int -> Int
\* apalache-type: osz Int -> Int
\* apalache-type: newEnd Bool
\* apalache-type: bigReuse Bool
\* apalache-type: smallDropped Bool
\* apalache-type: hardStop Bool
\* apalache-type: hardEmpty Bool

VARIABLES P, pool, pc, oc, cap, mx, fresh, k, pg, n, proc, runs, leafv, novf, osz,
          newEnd, bigReuse, smallDropped, hardStop, hardEmpty
vars == <<P, pool, pc, oc, cap, mx, fresh, k, pg, n, proc, runs, leafv, novf, osz,
          newEnd, bigReuse, smallDropped, hardStop, hardEmpty>>

Max(a, b) == IF a >= b THEN a ELSE b
Min(a, b) == IF a <= b THEN a ELSE b
Keys == 1..NK
Slots == 1..MaxPool
Caps == {Max(MinCap, p) : p \in Params}
ScanPC == {"key", "leaf", "ovf"}
PCs == {"alloc", "pop", "new", "open", "key", "leaf", "ovf", "free", "done"}
CapMax == Max(MinCap, 64)
HasBuf == {"open", "key", "leaf", "ovf", "free"}
MB_ALLOC == Mutant = "mb_alloc"

Init == /\ P = Default
        /\ pool = [i \in Slots |-> IF i <= InitPool THEN Max(MinCap, Default) ELSE 0]
        /\ pc = [s \in S |-> "alloc"] /\ oc = [s \in S |-> Default] /\ cap = [s \in S |-> 0]
        /\ mx = [s \in S |-> 0] /\ fresh = [s \in S |-> FALSE] /\ k = [s \in S |-> 1] /\ pg = [s \in S |-> 1]
        /\ n = [s \in S |-> 0] /\ proc = [s \in S |-> [kk \in Keys |-> 0]] /\ runs = [s \in S |-> 0]
        /\ leafv \in [Keys -> 1..PageMax] /\ novf \in [Keys -> 0..MaxOvf] /\ osz \in [Keys -> 1..PageMax]
        /\ newEnd = FALSE /\ bigReuse = FALSE /\ smallDropped = FALSE /\ hardStop = FALSE /\ hardEmpty = FALSE

\* @type: <<Int -> Int, Int -> Int, Int -> Int>>;
Layout == <<leafv, novf, osz>>
\* @type: <<Bool, Bool, Bool, Bool, Bool>>;
Ghosts == <<newEnd, bigReuse, smallDropped, hardStop, hardEmpty>>

\* scan_alloc_iscan_oid_buf_list (): oid_count = ISCAN_OID_BUFFER_COUNT, read once
Alloc(s) == /\ pc[s] = "alloc" /\ oc' = [oc EXCEPT ![s] = P] /\ pc' = [pc EXCEPT ![s] = "pop"]
            /\ UNCHANGED <<P, pool, cap, mx, fresh, k, pg, n, proc, runs, Layout, Ghosts>>

\* pop the reuse list under scan_Iscan_oid_buf_list_mutex, then keep it (capacity >= capacity_needed) or free it
KeepIt(s, c) == /\ cap' = [cap EXCEPT ![s] = c] /\ fresh' = [fresh EXCEPT ![s] = FALSE]
                /\ IF MB_ALLOC THEN pc' = [pc EXCEPT ![s] = "open"] /\ UNCHANGED <<mx, bigReuse>>
                   ELSE /\ mx' = [mx EXCEPT ![s] = IF Mutant = "no_min" THEN oc[s] ELSE Min(oc[s], c)]
                        /\ pc' = [pc EXCEPT ![s] = "key"]
                        /\ bigReuse' = (bigReuse \/ Min(oc[s], c) < c)
                /\ UNCHANGED smallDropped
Pop(s) == /\ pc[s] = "pop"
          /\ IF \A i \in Slots : pool[i] = 0
             THEN pc' = [pc EXCEPT ![s] = "new"] /\ UNCHANGED <<pool, cap, mx, fresh, bigReuse, smallDropped>>
             ELSE \E i \in Slots :
                    /\ pool[i] > 0 /\ pool' = [pool EXCEPT ![i] = 0]
                    /\ IF MB_ALLOC \/ Mutant = "keep_small" \/ pool[i] >= Max(MinCap, oc[s])
                       THEN KeepIt(s, pool[i])
                       ELSE /\ pc' = [pc EXCEPT ![s] = "new"] /\ smallDropped' = TRUE
                            /\ UNCHANGED <<cap, mx, fresh, bigReuse>>
          /\ UNCHANGED <<P, oc, k, pg, n, proc, runs, Layout, newEnd, hardStop, hardEmpty>>

\* scan_alloc_oid_list (): capacity = ISCAN_OID_BUFFER_CAPACITY / OR_OID_SIZE, the parameter read again
New(s) == /\ pc[s] = "new"
          /\ LET c == IF Mutant = "no_cap_floor" THEN P ELSE Max(MinCap, P) IN
               /\ cap' = [cap EXCEPT ![s] = c] /\ fresh' = [fresh EXCEPT ![s] = TRUE]
               /\ IF MB_ALLOC THEN mx' = [mx EXCEPT ![s] = c] /\ pc' = [pc EXCEPT ![s] = "open"]
                  ELSE /\ mx' = [mx EXCEPT ![s] = IF Mutant = "no_min" THEN oc[s] ELSE Min(oc[s], c)]
                       /\ pc' = [pc EXCEPT ![s] = "key"]
          /\ UNCHANGED <<P, pool, oc, k, pg, n, proc, runs, Layout, Ghosts>>

\* merge-base scan_open_index_scan (): max_oid_cnt = ISCAN_OID_BUFFER_COUNT, the parameter read once more
Open(s) == /\ pc[s] = "open" /\ mx' = [mx EXCEPT ![s] = P] /\ pc' = [pc EXCEPT ![s] = "key"]
           /\ UNCHANGED <<P, pool, oc, cap, fresh, k, pg, n, proc, runs, Layout, Ghosts>>

\* btree_range_scan_select_visible_oids (), a key not partially processed; an iteration's end hands the buffer to the
\* scan and the next btree_range_scan () starts with n = 0 at the same key (Flush)
KeyStart(s) ==
  /\ pc[s] = "key"
  /\ IF k[s] > NK
     THEN pc' = [pc EXCEPT ![s] = "free"] /\ UNCHANGED <<n, k, newEnd>>
     ELSE LET cnt == leafv[k[s]] + (IF novf[k[s]] > 0 THEN osz[k[s]] ELSE 0)
              counting == IF Mutant = "count_on_empty" THEN n[s] <= mx[s] ELSE n[s] > 0 /\ n[s] <= mx[s]
          IN IF n[s] > 0 /\ n[s] > mx[s] /\ Mutant # "mb_btree"
             THEN /\ n' = [n EXCEPT ![s] = 0] /\ newEnd' = TRUE /\ UNCHANGED pc
                  /\ IF Mutant = "skip_key" THEN k' = [k EXCEPT ![s] = @ + 1] ELSE UNCHANGED k
             ELSE IF counting /\ n[s] + cnt > mx[s]
             THEN n' = [n EXCEPT ![s] = 0] /\ UNCHANGED <<pc, k, newEnd>>
             ELSE pc' = [pc EXCEPT ![s] = "leaf"] /\ UNCHANGED <<n, k, newEnd>>
  /\ UNCHANGED <<P, pool, oc, cap, mx, fresh, pg, proc, runs, Layout, bigReuse, smallDropped, hardStop, hardEmpty>>

\* the leaf record's objects (no capacity check: the key start guarantees room)
Leaf(s) == /\ pc[s] = "leaf"
           /\ \E v \in 0..PageMax : v <= leafv[k[s]] /\ n' = [n EXCEPT ![s] = @ + v]
           /\ proc' = [proc EXCEPT ![s][k[s]] = 1] /\ pg' = [pg EXCEPT ![s] = 1] /\ pc' = [pc EXCEPT ![s] = "ovf"]
           /\ UNCHANGED <<P, pool, oc, cap, mx, fresh, k, runs, Layout, Ghosts>>

\* one overflow page: BTS_IS_HARD_CAPACITY_ENOUGH or stop with the key partially processed; the next iteration
\* resumes at this page with an empty buffer
Ovf(s) == /\ pc[s] = "ovf"
          /\ IF pg[s] > novf[k[s]]
             THEN k' = [k EXCEPT ![s] = @ + 1] /\ pc' = [pc EXCEPT ![s] = "key"]
                  /\ UNCHANGED <<n, pg, proc, hardStop, hardEmpty>>
             ELSE IF n[s] + osz[k[s]] > cap[s]
             THEN /\ n' = [n EXCEPT ![s] = 0] /\ hardStop' = TRUE /\ hardEmpty' = (hardEmpty \/ n[s] = 0)
                  /\ UNCHANGED <<pc, k, pg, proc>>
             ELSE /\ \E v \in 0..PageMax : v <= osz[k[s]] /\ n' = [n EXCEPT ![s] = @ + v]
                  /\ proc' = [proc EXCEPT ![s][k[s]] = pg[s] + 1] /\ pg' = [pg EXCEPT ![s] = @ + 1]
                  /\ UNCHANGED <<pc, k, hardStop, hardEmpty>>
          /\ UNCHANGED <<P, pool, oc, cap, mx, fresh, runs, Layout, newEnd, bigReuse, smallDropped>>

\* scan_free_iscan_oid_buf_list (): back to the list while it has room, otherwise freed; then the next scan
Free(s) == /\ pc[s] = "free"
           /\ IF \E i \in Slots : pool[i] = 0
              THEN \E i \in Slots : pool[i] = 0 /\ pool' = [pool EXCEPT ![i] = cap[s]]
              ELSE UNCHANGED pool
           /\ runs' = [runs EXCEPT ![s] = @ + 1]
           /\ pc' = [pc EXCEPT ![s] = IF runs[s] + 1 < Runs THEN "alloc" ELSE "done"]
           /\ cap' = [cap EXCEPT ![s] = 0] /\ mx' = [mx EXCEPT ![s] = 0] /\ n' = [n EXCEPT ![s] = 0]
           /\ k' = [k EXCEPT ![s] = 1] /\ pg' = [pg EXCEPT ![s] = 1] /\ proc' = [proc EXCEPT ![s] = [kk \in Keys |-> 0]]
           /\ fresh' = [fresh EXCEPT ![s] = FALSE]
           /\ UNCHANGED <<P, oc, Layout, Ghosts>>

\* SET SYSTEM PARAMETERS 'index_scan_oid_buffer_size=...' from any session (server-wide, PRM_USER_CHANGE)
Env == \E p \in Params : p # P /\ P' = p /\ UNCHANGED <<pool, pc, oc, cap, mx, fresh, k, pg, n, proc, runs, Layout, Ghosts>>

Step(s) == Alloc(s) \/ Pop(s) \/ New(s) \/ Open(s) \/ KeyStart(s) \/ Leaf(s) \/ Ovf(s) \/ Free(s)
Next == (\E s \in S : Step(s)) \/ Env
Spec == Init /\ [][Next]_vars /\ \A s \in S : WF_vars(Step(s))

\* ---- properties ----
\* C1 (CBRD-28138): a scan's OID count limit never passes its buffer
LimitWithinCap == \A s \in S : pc[s] \in ScanPC => mx[s] <= cap[s]
\* C2 (CBRD-28137): an iteration never saves more OIDs than the buffer holds (BTS_SAVE_OID_IN_BUFFER)
NoOverrun == \A s \in S : n[s] <= cap[s]
\* C3 (PR TO-BE): a scan runs with the limit the parameter asked when it allocated, unless the parameter shrank
\* before a new buffer was allocated
LimitHonored == \A s \in S : pc[s] \in ScanPC => (mx[s] = oc[s] \/ (fresh[s] /\ cap[s] < oc[s] /\ mx[s] = cap[s]))
\* C5 (PR remark): every leaf record and overflow page of a passed key was read exactly once
EachUnitOnce == \A s \in S : \A kk \in Keys : kk < k[s] => proc[s][kk] = 1 + novf[kk]
\* C6 (code assert at the hard-limit stop): the buffer holds an OID when an overflow page stops the iteration
HardStopNonEmpty == ~hardEmpty
\* C4 (liveness): every scan ends
AllScansEnd == <>(\A s \in S : pc[s] = "done")

\* witnesses
NotNewEnd == ~newEnd
NotBigReuse == ~bigReuse
NotSmallDropped == ~smallDropped
NotHardStop == ~hardStop

\* ---- inductive invariant ----
TypeOK == /\ P \in Params
          /\ DOMAIN pool = Slots /\ \A i \in Slots : pool[i] = 0 \/ pool[i] \in Caps
          /\ \A s \in S : /\ pc[s] \in {"alloc", "pop", "new", "open", "key", "leaf", "ovf", "free", "done"}
                          /\ oc[s] \in Params /\ fresh[s] \in BOOLEAN
                          /\ k[s] >= 1 /\ k[s] <= NK + 1 /\ pg[s] >= 1 /\ pg[s] <= MaxOvf + 1
                          /\ n[s] >= 0 /\ n[s] <= CapMax /\ mx[s] >= 0 /\ mx[s] <= CapMax
                          /\ cap[s] >= 0 /\ cap[s] <= CapMax /\ runs[s] >= 0 /\ runs[s] <= Runs
                          /\ DOMAIN proc[s] = Keys
          /\ \A kk \in Keys : /\ leafv[kk] >= 1 /\ leafv[kk] <= PageMax /\ novf[kk] >= 0 /\ novf[kk] <= MaxOvf
                              /\ osz[kk] >= 1 /\ osz[kk] <= PageMax
NoBufIdle == \A s \in S : pc[s] \in {"alloc", "pop", "new", "done"} => n[s] = 0 /\ cap[s] = 0 /\ k[s] = 1
BufCap == \A s \in S : pc[s] \in HasBuf => cap[s] \in Caps
OpenMb == \A s \in S : pc[s] = "open" => n[s] = 0 /\ k[s] = 1 /\ MB_ALLOC
KeyInRange == \A s \in S : pc[s] \in {"leaf", "ovf"} => k[s] <= NK
LeafFits == \A s \in S : pc[s] = "leaf" => n[s] + leafv[k[s]] <= cap[s]
OvfPage == \A s \in S : pc[s] = "ovf" => pg[s] <= novf[k[s]] + 1
ProcShape == \A s \in S : \A kk \in Keys :
               /\ kk > k[s] => proc[s][kk] = 0
               /\ (kk = k[s] /\ pc[s] \in {"alloc", "pop", "new", "open", "key", "leaf"}) => proc[s][kk] = 0
               /\ (kk = k[s] /\ pc[s] = "ovf") => proc[s][kk] = pg[s]
               /\ pc[s] = "done" => proc[s][kk] = 0
FreeAtEnd == \A s \in S : pc[s] = "free" => k[s] = NK + 1
DoneRuns == \A s \in S : (pc[s] = "done" => runs[s] = Runs) /\ (pc[s] # "done" => runs[s] < Runs)
IndInv == /\ TypeOK
          /\ NoBufIdle
          /\ BufCap
          /\ OpenMb
          /\ KeyInRange
          /\ LeafFits
          /\ OvfPage
          /\ ProcShape
          /\ FreeAtEnd
          /\ DoneRuns
          /\ LimitWithinCap
          /\ NoOverrun
          /\ LimitHonored
          /\ EachUnitOnce
          /\ HardStopNonEmpty

\* Apalache's IndInit: every variable bound over a constant range, then IndInv (whose TypeOK repeats the ranges)
IndInit == /\ P \in Params
           /\ pool \in [Slots -> Caps \cup {0}]
           /\ pc \in [S -> PCs] /\ oc \in [S -> Params] /\ cap \in [S -> 0..CapMax] /\ mx \in [S -> 0..CapMax]
           /\ fresh \in [S -> BOOLEAN] /\ k \in [S -> 1..(NK + 1)] /\ pg \in [S -> 1..(MaxOvf + 1)]
           /\ n \in [S -> 0..CapMax] /\ proc \in [S -> [Keys -> 0..(MaxOvf + 1)]] /\ runs \in [S -> 0..Runs]
           /\ leafv \in [Keys -> 1..PageMax] /\ novf \in [Keys -> 0..MaxOvf] /\ osz \in [Keys -> 1..PageMax]
           /\ newEnd \in BOOLEAN /\ bigReuse \in BOOLEAN /\ smallDropped \in BOOLEAN /\ hardStop \in BOOLEAN
           /\ hardEmpty \in BOOLEAN
           /\ IndInv

CInit == /\ S = {"s1", "s2"} /\ NK = 2 /\ MaxOvf = 2 /\ PageMax = 2 /\ MinCap = 4 /\ Params = {1, 4, 8}
         /\ Default = 4 /\ MaxPool = 2 /\ InitPool = 1 /\ Runs = 2 /\ Mutant = "none"
=============================================================================
