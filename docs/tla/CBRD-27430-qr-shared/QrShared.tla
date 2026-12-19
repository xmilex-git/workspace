------------------------------- MODULE QrShared -------------------------------
(* CBRD-27430: process-global qr_shared_head list (src/broker/query_replace.c).

   Multiple folded session threads sharing a broker attach to one refcounted
   QR_SHARED_STATE entry matching (shm_key, shm_id, shm_ctime, cap).  A broker
   restart creates a newer shm generation (larger shm_ctime); older entries are
   marked stale and freed when their last holder releases them.  An entry of a
   newer generation must never be marked stale by a delayed session that read an
   older shmctl snapshot before the restart.

   Claims:
     C1 (NoUAF): a session never holds a freed entry.
     C2 (RefcntAndNoLeak): refcnt equals the holder count and no allocated stale
         entry stays live with refcnt = 0.
     C3 (NewestGenNotStale): a delayed older-generation acquire never marks a
         newer-generation entry stale, and at most one non-stale entry exists.
     C4 (NoLostStrike): concurrent fail_streak updates serialize under
         qr_shared_lock so no strike increment is overwritten.
     C5 (SharedDisableVisible): while broker generation and admin_seq are
         unchanged, a session attached to that generation observes a failure
         disable set by another session. *)
EXTENDS Naturals, FiniteSets

CONSTANTS NS, NG, NE, StrikeMax, MaxAdminSeq, Mutant

\* apalache-type: NS Int
\* apalache-type: NG Int
\* apalache-type: NE Int
\* apalache-type: StrikeMax Int
\* apalache-type: MaxAdminSeq Int
\* apalache-type: Mutant Str
\* apalache-type: gen Int
\* apalache-type: adminSeq Int
\* apalache-type: spc Int -> Str
\* apalache-type: obsGen Int -> Int
\* apalache-type: held Int -> Int
\* apalache-type: struck Int -> Bool
\* apalache-type: localStreak Int -> Int
\* apalache-type: est Int -> Str
\* apalache-type: egen Int -> Int
\* apalache-type: refcnt Int -> Int
\* apalache-type: stale Int -> Bool
\* apalache-type: dis Int -> Bool
\* apalache-type: streak Int -> Int
\* apalache-type: eseq Int -> Int
\* apalache-type: disGen Int
\* apalache-type: disSeq Int
\* apalache-type: uaf Bool
\* apalache-type: evictedNewer Bool
\* apalache-type: lostStrike Bool
\* apalache-type: seenDisabled Int -> Bool
\* apalache-type: seenReenabled Int -> Bool
\* apalache-type: sawOlderStale Bool
\* apalache-type: oomCount Int

Mutants == {"none", "free_while_in_use", "no_stale_free", "evict_newer_gen",
            "no_lock", "per_session_state"}

ASSUME Assm ==
  /\ NS \in Nat \ {0}
  /\ NG \in Nat \ {0}
  /\ NE \in Nat \ {0}
  /\ StrikeMax \in Nat \ {0}
  /\ MaxAdminSeq \in Nat
  /\ Mutant \in Mutants

S == 1..NS
E == 1..NE

VARIABLES gen, adminSeq,
  spc, obsGen, held, struck, localStreak,
  est, egen, refcnt, stale, dis, streak, eseq,
  disGen, disSeq,
  uaf, evictedNewer, lostStrike,
  seenDisabled, seenReenabled, sawOlderStale, oomCount

svars == <<spc, obsGen, held, struck, localStreak>>
evars == <<est, egen, refcnt, stale, dis, streak, eseq>>
gvars == <<disGen, disSeq, uaf, evictedNewer, lostStrike, seenDisabled, seenReenabled, sawOlderStale, oomCount>>
vars == <<gen, adminSeq, svars, evars, gvars>>

TypeOK ==
  /\ gen \in 1..NG
  /\ adminSeq \in 0..MaxAdminSeq
  /\ spc \in [S -> {"idle", "obs", "held", "rwrite", "done"}]
  /\ obsGen \in [S -> 0..NG]
  /\ held \in [S -> 0..NE]
  /\ struck \in [S -> BOOLEAN]
  /\ localStreak \in [S -> 0..StrikeMax]
  /\ est \in [E -> {"free", "live", "freed"}]
  /\ egen \in [E -> 0..NG]
  /\ refcnt \in [E -> 0..NS]
  /\ stale \in [E -> BOOLEAN]
  /\ dis \in [E -> BOOLEAN]
  /\ streak \in [E -> 0..StrikeMax]
  /\ eseq \in [E -> 0..MaxAdminSeq]
  /\ disGen \in 0..NG
  /\ disSeq \in 0..MaxAdminSeq
  /\ uaf \in BOOLEAN
  /\ evictedNewer \in BOOLEAN
  /\ lostStrike \in BOOLEAN
  /\ seenDisabled \in [S -> BOOLEAN]
  /\ seenReenabled \in [S -> BOOLEAN]
  /\ sawOlderStale \in BOOLEAN
  /\ oomCount \in 0..NS

Init ==
  /\ gen = 1
  /\ adminSeq = 0
  /\ spc = [s \in S |-> "idle"]
  /\ obsGen = [s \in S |-> 0]
  /\ held = [s \in S |-> 0]
  /\ struck = [s \in S |-> FALSE]
  /\ localStreak = [s \in S |-> 0]
  /\ est = [e \in E |-> "free"]
  /\ egen = [e \in E |-> 0]
  /\ refcnt = [e \in E |-> 0]
  /\ stale = [e \in E |-> FALSE]
  /\ dis = [e \in E |-> FALSE]
  /\ streak = [e \in E |-> 0]
  /\ eseq = [e \in E |-> 0]
  /\ disGen = 0
  /\ disSeq = 0
  /\ uaf = FALSE
  /\ evictedNewer = FALSE
  /\ lostStrike = FALSE
  /\ seenDisabled = [s \in S |-> FALSE]
  /\ seenReenabled = [s \in S |-> FALSE]
  /\ sawOlderStale = FALSE
  /\ oomCount = 0

\* @type: (Int) => Set(Int);
Holders(e) == {s \in S : held[s] = e}

(* Broker restarts with a new shm generation (larger shm_ctime). *)
BrokerRestart ==
  /\ gen < NG
  /\ gen' = gen + 1
  /\ disGen' = 0
  /\ disSeq' = 0
  /\ UNCHANGED <<adminSeq, svars, evars, uaf, evictedNewer, lostStrike, seenDisabled, seenReenabled, sawOlderStale, oomCount>>

(* Admin re-enables the rule, advancing admin_seq in shared memory. *)
AdminReenable ==
  /\ adminSeq < MaxAdminSeq
  /\ adminSeq' = adminSeq + 1
  /\ disGen' = 0
  /\ disSeq' = 0
  /\ UNCHANGED <<gen, svars, evars, uaf, evictedNewer, lostStrike, seenDisabled, seenReenabled, sawOlderStale, oomCount>>

(* Session reads shm_ctime via shmctl(IPC_STAT) before taking qr_shared_lock. *)
Observe(s) ==
  /\ spc[s] = "idle"
  /\ spc' = [spc EXCEPT ![s] = "obs"]
  /\ obsGen' = [obsGen EXCEPT ![s] = gen]
  /\ UNCHANGED <<gen, adminSeq, held, struck, localStreak, evars, gvars>>

(* qr_shared_acquire under qr_shared_lock. *)
Acquire(s) ==
  /\ spc[s] = "obs"
  /\ LET g == obsGen[s]
         matches == {e \in E : est[e] = "live" /\ ~stale[e] /\ egen[e] = g}
         newerLive == {e \in E : est[e] = "live" /\ ~stale[e] /\ egen[e] > g}
         hasNewer == newerLive # {}
         canReuse == Mutant # "per_session_state" /\ matches # {}
     IN
       IF canReuse
         THEN LET e == CHOOSE x \in matches : TRUE IN
                /\ spc' = [spc EXCEPT ![s] = "held"]
                /\ held' = [held EXCEPT ![s] = e]
                /\ refcnt' = [refcnt EXCEPT ![e] = refcnt[e] + 1]
                /\ UNCHANGED <<gen, adminSeq, obsGen, struck, localStreak, est, egen, stale, dis, streak, eseq, gvars>>
         ELSE
           LET slot == IF \E e \in E : est[e] = "free"
                         THEN CHOOSE e \in E : est[e] = "free"
                         ELSE 0
               \* mutant evict_newer_gen ignores shm_ctime ordering and marks newer entries stale
               toEvict == {e \in E : /\ est[e] = "live"
                                     /\ ~stale[e]
                                     /\ (IF Mutant = "evict_newer_gen"
                                           THEN TRUE
                                           ELSE egen[e] <= g)}
               toFree == {e \in toEvict : (refcnt[e] = 0 \/ Mutant = "free_while_in_use")}
               uafHit == \E e \in toFree : refcnt[e] > 0
               evictNewerHit == \E e \in toEvict : egen[e] > g
               newStale == IF Mutant = "evict_newer_gen" THEN FALSE ELSE hasNewer
           IN
             IF slot = 0
               THEN \* dead-ok: slot exhaustion only reached when NE is smaller than distinct allocations
                    /\ spc' = [spc EXCEPT ![s] = "done"]
                    /\ oomCount' = IF oomCount < NS THEN oomCount + 1 ELSE oomCount
                    /\ UNCHANGED <<gen, adminSeq, obsGen, held, struck, localStreak, evars, disGen, disSeq, uaf, evictedNewer, lostStrike, seenDisabled, seenReenabled, sawOlderStale>>
               ELSE /\ spc' = [spc EXCEPT ![s] = "held"]
                    /\ held' = [held EXCEPT ![s] = slot]
                    /\ est' = [e \in E |-> IF e = slot THEN "live"
                                           ELSE IF e \in toFree THEN "freed"
                                           ELSE est[e]]
                    /\ egen' = [egen EXCEPT ![slot] = g]
                    /\ refcnt' = [refcnt EXCEPT ![slot] = 1]
                    /\ stale' = [e \in E |-> IF e = slot THEN newStale
                                             ELSE IF e \in toEvict THEN TRUE
                                             ELSE stale[e]]
                    /\ dis' = [dis EXCEPT ![slot] = FALSE]
                    /\ streak' = [streak EXCEPT ![slot] = 0]
                    /\ eseq' = [eseq EXCEPT ![slot] = adminSeq]
                    /\ uaf' = (uaf \/ uafHit)
                    /\ evictedNewer' = (evictedNewer \/ evictNewerHit)
                    /\ sawOlderStale' = (sawOlderStale \/ newStale)
                    /\ UNCHANGED <<gen, adminSeq, obsGen, struck, localStreak, disGen, disSeq, lostStrike, seenDisabled, seenReenabled, oomCount>>

(* Simulate calloc failure in qr_shared_acquire (OOM returns NULL without leaking). *)
AcquireOOM(s) ==
  /\ spc[s] = "obs"
  /\ oomCount < NS
  /\ spc' = [spc EXCEPT ![s] = "done"]
  /\ oomCount' = oomCount + 1
  /\ UNCHANGED <<gen, adminSeq, obsGen, held, struck, localStreak, evars, disGen, disSeq, uaf, evictedNewer, lostStrike, seenDisabled, seenReenabled, sawOlderStale>>

(* qr_record_exec for QR_ERR_AMBIGUOUS under qr_shared_lock (atomic read-inc-demote). *)
RecordStrikeAtomic(s) ==
  /\ spc[s] = "held"
  /\ ~struck[s]
  /\ Mutant # "no_lock"
  /\ LET e == held[s]
         nextS == IF streak[e] < StrikeMax THEN streak[e] + 1 ELSE streak[e]
     IN
       /\ IF est[e] # "live"
            THEN /\ uaf' = TRUE  \* dead-ok: only reachable under free_while_in_use
                 /\ UNCHANGED <<streak, dis, eseq, disGen, disSeq, seenDisabled>>
            ELSE /\ streak' = [streak EXCEPT ![e] = nextS]
                 /\ IF nextS >= StrikeMax
                      THEN /\ dis' = [dis EXCEPT ![e] = TRUE]
                           /\ eseq' = [eseq EXCEPT ![e] = adminSeq]
                           /\ disGen' = IF ~stale[e] /\ egen[e] = gen
                                          THEN egen[e] ELSE disGen
                           /\ disSeq' = IF ~stale[e] /\ egen[e] = gen
                                          THEN adminSeq ELSE disSeq
                           /\ seenDisabled' = [seenDisabled EXCEPT ![s] = TRUE]
                      ELSE UNCHANGED <<dis, eseq, disGen, disSeq, seenDisabled>>
                 /\ UNCHANGED uaf
       /\ struck' = [struck EXCEPT ![s] = TRUE]
       /\ UNCHANGED <<gen, adminSeq, spc, obsGen, held, localStreak, est, egen, refcnt, stale, evictedNewer, lostStrike, seenReenabled, sawOlderStale, oomCount>>

(* Mutant no_lock splits read and write of fail_streak without qr_shared_lock. *)
RecordStrikeRead(s) ==
  \* dead-ok: only enabled when Mutant = "no_lock"
  /\ spc[s] = "held"
  /\ ~struck[s]
  /\ Mutant = "no_lock"
  \* dead-ok: only enabled when Mutant = "no_lock"
  /\ LET e == held[s] IN
       \* dead-ok: only enabled when Mutant = "no_lock"
       /\ spc' = [spc EXCEPT ![s] = "rwrite"]
       /\ localStreak' = [localStreak EXCEPT ![s] = streak[e]]
       /\ UNCHANGED <<gen, adminSeq, obsGen, held, struck, evars, gvars>>

RecordStrikeWrite(s) ==
  \* dead-ok: only enabled when Mutant = "no_lock"
  /\ spc[s] = "rwrite"
  \* dead-ok: only enabled when Mutant = "no_lock"
  /\ LET e == held[s]
         nextS == IF localStreak[s] < StrikeMax THEN localStreak[s] + 1 ELSE localStreak[s]
     IN
       \* dead-ok: only enabled when Mutant = "no_lock"
       /\ lostStrike' = (lostStrike \/ nextS <= streak[e])
       /\ streak' = [streak EXCEPT ![e] = nextS]
       /\ IF nextS >= StrikeMax
            \* dead-ok: only enabled when Mutant = "no_lock"
            THEN /\ dis' = [dis EXCEPT ![e] = TRUE]
                 /\ eseq' = [eseq EXCEPT ![e] = adminSeq]
            ELSE UNCHANGED <<dis, eseq>>
       /\ spc' = [spc EXCEPT ![s] = "held"]
       /\ struck' = [struck EXCEPT ![s] = TRUE]
       /\ UNCHANGED <<gen, adminSeq, obsGen, held, localStreak, est, egen, refcnt, stale, disGen, disSeq, uaf, evictedNewer, seenDisabled, seenReenabled, sawOlderStale, oomCount>>

(* qr_set_disabled under qr_shared_lock (direct rule-defect demote). *)
SetDisabled(s) ==
  /\ spc[s] = "held"
  /\ LET e == held[s] IN
       /\ IF est[e] # "live"
            THEN /\ uaf' = TRUE  \* dead-ok: only reachable under free_while_in_use
                 /\ UNCHANGED <<dis, eseq, disGen, disSeq, seenDisabled>>
            ELSE /\ ~dis[e]
                 /\ dis' = [dis EXCEPT ![e] = TRUE]
                 /\ eseq' = [eseq EXCEPT ![e] = adminSeq]
                 /\ disGen' = IF ~stale[e] /\ egen[e] = gen
                                THEN egen[e] ELSE disGen
                 /\ disSeq' = IF ~stale[e] /\ egen[e] = gen
                                THEN adminSeq ELSE disSeq
                 /\ seenDisabled' = [seenDisabled EXCEPT ![s] = TRUE]
                 /\ UNCHANGED uaf
       /\ UNCHANGED <<gen, adminSeq, spc, obsGen, held, struck, localStreak, est, egen, refcnt, stale, streak, evictedNewer, lostStrike, seenReenabled, sawOlderStale, oomCount>>

(* qr_is_disabled under qr_shared_lock: observes disable, or clears it when admin_seq increased. *)
IsDisabled(s) ==
  /\ spc[s] = "held"
  /\ LET e == held[s] IN
       IF est[e] # "live"
         THEN /\ uaf' = TRUE  \* dead-ok: only reachable under free_while_in_use
              /\ UNCHANGED <<dis, eseq, streak, seenDisabled, seenReenabled>>
         ELSE IF dis[e] /\ eseq[e] < adminSeq
           THEN /\ dis' = [dis EXCEPT ![e] = FALSE]
                /\ eseq' = [eseq EXCEPT ![e] = adminSeq]
                /\ streak' = [streak EXCEPT ![e] = 0]
                /\ seenReenabled' = [seenReenabled EXCEPT ![s] = TRUE]
                /\ UNCHANGED <<uaf, seenDisabled>>
           ELSE IF dis[e]
             THEN /\ seenDisabled' = [seenDisabled EXCEPT ![s] = TRUE]
                  /\ UNCHANGED <<uaf, dis, eseq, streak, seenReenabled>>
             ELSE UNCHANGED <<uaf, dis, eseq, streak, seenDisabled, seenReenabled>>
  /\ UNCHANGED <<gen, adminSeq, spc, obsGen, held, struck, localStreak, est, egen, refcnt, stale, disGen, disSeq, evictedNewer, lostStrike, sawOlderStale, oomCount>>

(* qr_shared_release under qr_shared_lock. *)
Release(s) ==
  /\ spc[s] = "held"
  /\ LET e == held[s] IN
       IF est[e] # "live"
         THEN /\ uaf' = TRUE  \* dead-ok: only reachable under free_while_in_use
              /\ spc' = [spc EXCEPT ![s] = "done"]
              /\ held' = [held EXCEPT ![s] = 0]
              /\ UNCHANGED <<est, refcnt>>
         ELSE
           LET newRef == refcnt[e] - 1
               doFree == stale[e] /\ newRef = 0 /\ Mutant # "no_stale_free"
           IN
             /\ spc' = [spc EXCEPT ![s] = "done"]
             /\ held' = [held EXCEPT ![s] = 0]
             /\ refcnt' = [refcnt EXCEPT ![e] = newRef]
             /\ est' = IF doFree THEN [est EXCEPT ![e] = "freed"] ELSE est
             /\ UNCHANGED uaf
  /\ UNCHANGED <<gen, adminSeq, obsGen, struck, localStreak, egen, stale, dis, streak, eseq, disGen, disSeq, evictedNewer, lostStrike, seenDisabled, seenReenabled, sawOlderStale, oomCount>>

Finished ==
  /\ \A s \in S : spc[s] = "done"
  /\ UNCHANGED vars

Next ==
  \/ BrokerRestart
  \/ AdminReenable
  \/ \E s \in S :
       \/ Observe(s)
       \/ Acquire(s)
       \/ AcquireOOM(s)
       \/ RecordStrikeAtomic(s)
       \/ RecordStrikeRead(s)
       \/ RecordStrikeWrite(s)
       \/ SetDisabled(s)
       \/ IsDisabled(s)
       \/ Release(s)
  \/ Finished

Spec == Init /\ [][Next]_vars

(* ---- safety properties ---- *)

\* C1: no session ever accesses or holds a freed entry
NoUAF ==
  /\ ~uaf
  /\ \A s \in S : spc[s] \in {"held", "rwrite"} => (held[s] # 0 /\ est[held[s]] = "live")

\* C2: exact refcnt and zero leaked stale entries
RefcntAndNoLeak ==
  /\ \A e \in E : est[e] = "live" => refcnt[e] = Cardinality(Holders(e))
  /\ \A e \in E : (est[e] = "live" /\ stale[e]) => refcnt[e] > 0

\* C3: delayed older-generation acquire never evicts a newer entry; at most one non-stale entry
NewestGenNotStale ==
  /\ ~evictedNewer
  /\ \A e1, e2 \in E :
       (est[e1] = "live" /\ est[e2] = "live" /\ ~stale[e1] /\ ~stale[e2]) => e1 = e2

\* C4: fail_streak increments never overwrite each other
NoLostStrike == ~lostStrike

\* C5: shared failure disable is visible to every session attached to the same generation/admin_seq
SharedDisableVisible ==
  \A s \in S :
    (spc[s] = "held" /\ disGen # 0 /\ disGen = egen[held[s]] /\ disSeq = adminSeq
     /\ ~stale[held[s]] /\ eseq[held[s]] = adminSeq)
      => dis[held[s]]

(* ---- inductive invariant ---- *)

WfSession ==
  \A s \in S :
    /\ spc[s] \in {"idle", "obs", "done"} => held[s] = 0
    /\ spc[s] \in {"held", "rwrite"} => held[s] \in E
    /\ spc[s] = "obs" => obsGen[s] \in 1..gen
    /\ spc[s] = "rwrite" => Mutant = "no_lock"

WfEntry ==
  \A e \in E :
    /\ est[e] = "free" => refcnt[e] = 0 /\ egen[e] = 0 /\ ~stale[e] /\ ~dis[e] /\ streak[e] = 0 /\ eseq[e] = 0
    /\ est[e] = "live" => egen[e] \in 1..gen /\ eseq[e] <= adminSeq
    /\ est[e] = "freed" => refcnt[e] = 0 /\ stale[e]

WfDis ==
  /\ disGen <= gen
  /\ disSeq <= adminSeq
  /\ disGen # 0 =>
       /\ disGen = gen
       /\ disSeq = adminSeq
       /\ \E e \in E : est[e] = "live" /\ ~stale[e] /\ egen[e] = disGen /\ dis[e] /\ eseq[e] = disSeq

IndInv ==
  /\ TypeOK
  /\ WfSession
  /\ WfEntry
  /\ WfDis
  /\ NoUAF
  /\ RefcntAndNoLeak
  /\ NewestGenNotStale
  /\ NoLostStrike
  /\ SharedDisableVisible

CInit ==
  /\ NS = 2
  /\ NG = 2
  /\ NE = 3
  /\ StrikeMax = 2
  /\ MaxAdminSeq = 1
  /\ Mutant = "none"

(* ---- witnesses ---- *)
NotSharedDemote == ~\E s \in S : seenDisabled[s] /\ struck[s]
NotOlderGenStale == ~sawOlderStale
NotAdminReenable == ~\E s \in S : seenReenabled[s]

===============================================================================
