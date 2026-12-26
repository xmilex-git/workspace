----------------------------- MODULE XcachePlan -----------------------------
(* The life of a plan in the plan cache (xasl_cache.c): the blob the client sent with its link table (one payload),
   the cache entry that owns them, and the execution contexts kept beside the entry. All statements are the same
   query, so every entry has the same key. One action is one step of the code; MAP.md names it. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Preps, Recs, Execs, Ddls, Drops, Cleaners, Readers,
          Entries, Pays, Ctxs, MaxOps, Mutant

\* apalache-type: Preps Set(Str)
\* apalache-type: Recs Set(Str)
\* apalache-type: Execs Set(Str)
\* apalache-type: Ddls Set(Str)
\* apalache-type: Drops Set(Str)
\* apalache-type: Cleaners Set(Str)
\* apalache-type: Readers Set(Str)
\* apalache-type: Entries Set(Int)
\* apalache-type: Pays Set(Int)
\* apalache-type: Ctxs Set(Int)
\* apalache-type: MaxOps Int
\* apalache-type: Mutant Str

(* 0 stands for no entry, no payload and no context *)
Builders == Preps \cup Recs
Procs == Builders \cup Execs \cup Ddls \cup Drops \cup Cleaners \cup Readers

VARIABLES st, fix, mark, rec, pay, own, acct, by, grace, pool,
          pst, linked, pver, cst, cpay, chg, nalloc, ndrop,
          pc, nx, cur, old, mine, ctx, lead, todo, dels, ops,
          lf, slock, xlock, ver, bad

\* apalache-type: st Int -> Str
\* apalache-type: fix Int -> Int
\* apalache-type: mark Int -> Str
\* apalache-type: rec Int -> Str
\* apalache-type: pay Int -> Int
\* apalache-type: own Int -> Bool
\* apalache-type: acct Int -> Bool
\* apalache-type: by Int -> Str
\* apalache-type: grace Int -> Set(Str)
\* apalache-type: pool Int -> Set(Int)
\* apalache-type: pst Int -> Str
\* apalache-type: linked Int -> Bool
\* apalache-type: pver Int -> Int
\* apalache-type: cst Int -> Str
\* apalache-type: cpay Int -> Int
\* apalache-type: chg Set(Int)
\* apalache-type: nalloc Int -> Int
\* apalache-type: ndrop Int -> Int
\* apalache-type: pc Str -> Str
\* apalache-type: nx Str -> Str
\* apalache-type: cur Str -> Int
\* apalache-type: old Str -> Int
\* apalache-type: mine Str -> Int
\* apalache-type: ctx Str -> Int
\* apalache-type: lead Str -> Str
\* apalache-type: todo Str -> Set(Int)
\* apalache-type: dels Str -> Set(Int)
\* apalache-type: ops Str -> Int
\* apalache-type: lf Set(Str)
\* apalache-type: slock Set(Str)
\* apalache-type: xlock Str
\* apalache-type: ver Int
\* apalache-type: bad Set(Str)

entv == <<st, fix, mark, rec, pay, own, acct, by, grace, pool>>
payv == <<pst, linked, pver>>
ctxv == <<cst, cpay, chg, nalloc, ndrop>>
locv == <<lf, slock, xlock, ver>>
vars == <<st, fix, mark, rec, pay, own, acct, by, grace, pool, pst, linked, pver, cst, cpay, chg, nalloc, ndrop,
          pc, nx, cur, old, mine, ctx, lead, todo, dels, ops, lf, slock, xlock, ver, bad>>

InHash(e) == st[e] = "hash"
(* what xcache_compare_key () gives a lookup *)
Findable(e) == InHash(e) /\ mark[e] = "no" /\ rec[e] # "was"
Current(e) == Findable(e) /\ rec[e] = "none"
(* the entry has no plan to read *)
NoPlan(e) == pay[e] = 0 \/ pst[pay[e]] # "live"

Flag(cond, name) == IF cond THEN {name} ELSE {}

(* the cache starts empty, or with one entry that a statement left before *)
Init ==
  \E warm \in BOOLEAN :
    LET first(e) == warm /\ e = 1 IN
    /\ st = [e \in Entries |-> IF first(e) THEN "hash" ELSE "free"]
    /\ fix = [e \in Entries |-> 0]
    /\ mark = [e \in Entries |-> "no"]
    /\ rec = [e \in Entries |-> "none"]
    /\ pay = [e \in Entries |-> IF first(e) THEN 1 ELSE 0]
    /\ own = [e \in Entries |-> first(e)]
    /\ acct = [e \in Entries |-> first(e)]
    /\ by = [e \in Entries |-> "-"]
    /\ grace = [e \in Entries |-> {}]
    /\ pool = [e \in Entries |-> {}]
    /\ pst = [q \in Pays |-> IF warm /\ q = 1 THEN "live" ELSE "none"]
    /\ linked = [q \in Pays |-> warm /\ q = 1]
    /\ pver = [q \in Pays |-> 0]
    /\ cst = [c \in Ctxs |-> "none"]
    /\ cpay = [c \in Ctxs |-> 0]
    /\ chg = {}
    /\ nalloc = [q \in Pays |-> 0]
    /\ ndrop = [q \in Pays |-> 0]
    /\ pc = [p \in Procs |-> "idle"]
    /\ nx = [p \in Procs |-> "-"]
    /\ cur = [p \in Procs |-> 0]
    /\ old = [p \in Procs |-> 0]
    /\ mine = [p \in Procs |-> 0]
    /\ ctx = [p \in Procs |-> 0]
    /\ lead = [p \in Procs |-> "-"]
    /\ todo = [p \in Procs |-> {}]
    /\ dels = [p \in Procs |-> {}]
    /\ ops = [p \in Procs |-> 0]
    /\ lf = {} /\ slock = {} /\ xlock = "-" /\ ver = 0 /\ bad = {}

\* dead-ok: the body of an operator, which TLC counts again at each call; the calls of absent roles never run
Go(p, l) == pc' = [pc EXCEPT ![p] = l]
Finish(p) == pc' = [pc EXCEPT ![p] = "idle"] /\ ops' = [ops EXCEPT ![p] = @ + 1]

FreshPay(q) == pst[q] = "none" /\ \A r \in Pays : r < q => pst[r] # "none"
FreshCtx(c) == cst[c] = "none" /\ \A d \in Ctxs : d < c => cst[d] # "none"
FreeEntry(e) == st[e] = "free" /\ \A f \in Entries : f < e => st[f] # "free"

(* -------------------------------------------------------------- unfix, for every process that fixed an entry *)
(* xcache_unfix (): the compare-and-swap; the last user of a deleted or replaced entry makes it its own to erase *)
LastOut(e) == fix[e] = 1 /\ (mark[e] = "yes" \/ rec[e] = "was")
Unfix(p) ==
  /\ pc[p] = "unfix"
  /\ LET e == cur[p] IN
     /\ fix' = [fix EXCEPT ![e] = @ - 1]
     /\ IF LastOut(e)
        THEN /\ mark' = [mark EXCEPT ![e] = "mine"] /\ rec' = [rec EXCEPT ![e] = "none"]
             /\ by' = [by EXCEPT ![e] = p]
             /\ Go(p, IF Mutant = "free_before_drain" THEN "sfree" ELSE "drain")
             /\ UNCHANGED cur
        ELSE /\ Go(p, nx[p]) /\ cur' = [cur EXCEPT ![p] = 0]
             /\ UNCHANGED <<mark, rec, by>>
     /\ bad' = bad \cup Flag(st[e] = "free" \/ fix[e] = 0, "uaf_entry")
  /\ UNCHANGED <<st, pay, own, acct, grace, pool, payv, ctxv, nx, old, mine, ctx, lead, todo, dels, ops, locv>>

(* the contexts kept in the pool are destroyed under cache_clones_mutex: destroying one reads its plan *)
DrainEffect(e) ==
  \* dead-ok: an entry deleted while somebody uses it, a mutant's branch, or a kept context; the cfgs without that role do not reach it
  /\ cst' = [c \in Ctxs |-> IF c \in pool[e] THEN "freed" ELSE cst[c]]
  /\ pool' = [pool EXCEPT ![e] = {}]
  /\ ndrop' = [q \in Pays |-> ndrop[q] + Cardinality({c \in pool[e] : cpay[c] = q})]
DrainBad(e) == Flag(\E c \in pool[e] : pst[cpay[c]] # "live", "ctx_after_plan")

Emptied(p) == IF Mutant = "candidate_pointer" /\ p \in Cleaners THEN old[p] ELSE cur[p]

(* the entry's size leaves the counter, then its clones go. The entry is this process's: nobody else can fix or erase
   it (the mark carries the transaction's index) *)
Drain(p) ==
  /\ pc[p] = "drain"
  /\ acct' = [acct EXCEPT ![Emptied(p)] = FALSE]
  \* dead-ok: an entry deleted while somebody uses it, a mutant's branch, or a kept context; the cfgs without that role do not reach it
  /\ IF Mutant = "no_drain" THEN UNCHANGED <<cst, pool, ndrop>> ELSE DrainEffect(Emptied(p))
  /\ bad' = bad \cup DrainBad(Emptied(p))
  /\ Go(p, IF Mutant = "free_before_drain" THEN "erase" ELSE "sfree")
  /\ UNCHANGED <<st, fix, mark, rec, pay, own, by, grace, payv, cpay, chg, nalloc, nx, cur, old, mine, ctx, lead,
                 todo, dels, ops, locv>>

(* xcache_free_deleted_stream (): the plan and its link table go while the entry is still in the hash, where a reader
   that fixed nothing may be on it. An invalidation does it inside its iteration *)
SFree(p) ==
  /\ pc[p] = "sfree"
  /\ LET e == Emptied(p) IN
     /\ bad' = bad \cup Flag(NoPlan(e), "double_free")
     /\ pst' = [q \in Pays |-> IF q = pay[e] THEN "freed" ELSE pst[q]]
     /\ pay' = [pay EXCEPT ![e] = 0]
  /\ IF p \in Ddls \cup Drops
     \* dead-ok: an entry deleted while somebody uses it, a mutant's branch, or a kept context; the cfgs without that role do not reach it
     THEN Go(p, "iter") /\ cur' = [cur EXCEPT ![p] = 0]
     ELSE Go(p, IF Mutant = "free_before_drain" THEN "drain" ELSE "erase") /\ UNCHANGED cur
  /\ UNCHANGED <<st, fix, mark, rec, own, acct, by, grace, pool, linked, pver, ctxv, nx, old, mine, ctx, lead, todo,
                 dels, ops, locv>>

(* unlink from the hash and retire: readers of the list that started before may still hold the pointer *)
EraseEffect(p, e) ==
  \* dead-ok: an entry deleted while somebody uses it, a mutant's branch, or a kept context; the cfgs without that role do not reach it
  /\ st' = [st EXCEPT ![e] = "retired"]
  /\ grace' = [grace EXCEPT ![e] = lf \ {p}]
  /\ by' = [by EXCEPT ![e] = p]
Erase(p) ==
  /\ pc[p] = "erase"
  /\ EraseEffect(p, cur[p])
  /\ bad' = bad \cup Flag(st[cur[p]] # "hash", "erase_twice")
  /\ cur' = [cur EXCEPT ![p] = 0]
  /\ Go(p, nx[p])
  /\ UNCHANGED <<fix, mark, rec, pay, own, acct, pool, payv, ctxv, nx, old, mine, ctx, lead, todo, dels, ops, locv>>

(* xcache_entry_uninit (), when the retiring thread next touches its freelist (a claim, an insert that loses, an erase), or
   asks for it at the end of an unfix, an invalidation or a cleanup (reclaim ()), and no older reader is left. An entry the cache owned has only its key, its
   texts and its related objects left: they go here *)
AtFreelist(p) == pc[p] \in {"idle", "claim", "insert", "erase", "ierase", "find", "begin", "second", "finish"}
Reclaim(e) ==
  /\ st[e] = "retired"
  /\ grace[e] = {} \/ Mutant = "no_grace"
  /\ AtFreelist(by[e])
  /\ st' = [st EXCEPT ![e] = "free"]
  /\ bad' = bad \cup Flag(own[e] /\ (pay[e] # 0 \/ pool[e] # {}), "late_free")
  /\ pay' = [pay EXCEPT ![e] = 0]
  /\ own' = [own EXCEPT ![e] = FALSE]
  /\ mark' = [mark EXCEPT ![e] = "no"] /\ rec' = [rec EXCEPT ![e] = "none"]
  /\ fix' = [fix EXCEPT ![e] = 0]
  /\ by' = [by EXCEPT ![e] = "-"]
  /\ UNCHANGED <<acct, grace, pool, payv, ctxv, pc, nx, cur, old, mine, ctx, lead, todo, dels, ops, locv>>

(* ------------------------------------------------------------------------------------- prepare and recompile *)
(* the client compiled with the locks of the classes held, which the transaction keeps to its end *)
PStart(p) ==
  /\ p \in Builders /\ pc[p] = "idle" /\ ops[p] < MaxOps
  /\ xlock = "-"
  /\ slock' = (IF Mutant = "no_class_lock" THEN slock ELSE slock \cup {p})
  /\ Go(p, IF p \in Recs THEN "build" ELSE "find")
  /\ UNCHANGED <<entv, payv, ctxv, nx, cur, old, mine, ctx, lead, todo, dels, ops, lf, xlock, ver, bad>>

FixCur(p, e) ==
  \* dead-ok: needs a builder, and its second branch a recompiler or a race of two; the cfgs without them do not reach it
  /\ cur' = [cur EXCEPT ![p] = e]
  /\ fix' = [fix EXCEPT ![e] = @ + 1]

(* xcache_find_sha1 (): the fix is taken inside the key comparison *)
PFind(p) ==
  /\ p \in Preps /\ pc[p] = "find"
  /\ \/ \E e \in Entries : Findable(e) /\ FixCur(p, e) /\ Go(p, "meta")
     \/ /\ \A e \in Entries : ~Findable(e)
        \* dead-ok: needs a preparer; the cfgs without one do not reach it
        /\ Go(p, "build") /\ UNCHANGED <<cur, fix>>
  /\ UNCHANGED <<st, mark, rec, pay, own, acct, by, grace, pool, payv, ctxv, nx, old, mine, ctx, lead, todo, dels, ops,
                 locv, bad>>

(* the prepare reply is made from the plan's meta while the entry is fixed *)
PMeta(p) ==
  /\ pc[p] = "meta"
  \* dead-ok: needs a preparer; the cfgs without one do not reach it
  /\ bad' = bad \cup Flag(NoPlan(cur[p]), "uaf_plan")
  /\ Go(p, "unfix") /\ nx' = [nx EXCEPT ![p] = "finish"]
  /\ UNCHANGED <<entv, payv, ctxv, cur, old, mine, ctx, lead, todo, dels, ops, locv>>

(* xasl_plan_validate () and xasl_plan_link () on the bytes received; either refuses the plan *)
PBuild(p) ==
  /\ pc[p] = "build"
  /\ \/ \E q \in Pays :
          /\ FreshPay(q)
          /\ pst' = [pst EXCEPT ![q] = "live"]
          /\ linked' = [linked EXCEPT ![q] = (Mutant # "link_after_insert")]
          /\ pver' = [pver EXCEPT ![q] = ver]
          /\ mine' = [mine EXCEPT ![p] = q]
          /\ Go(p, "claim")
     \/ Go(p, "finish") /\ UNCHANGED <<payv, mine>>
  /\ UNCHANGED <<entv, ctxv, nx, cur, old, ctx, lead, todo, dels, ops, locv, bad>>

(* an entry of the freelist, filled before anyone can find it *)
PClaim(p) ==
  /\ pc[p] = "claim"
  /\ \E e \in Entries :
       /\ FreeEntry(e)
       /\ st' = [st EXCEPT ![e] = "claimed"]
       /\ fix' = [fix EXCEPT ![e] = 1]
       /\ pay' = [pay EXCEPT ![e] = mine[p]]
       /\ own' = [own EXCEPT ![e] = (Mutant = "own_before_insert")]
       /\ by' = [by EXCEPT ![e] = p]
       /\ cur' = [cur EXCEPT ![p] = e]
  /\ Go(p, "insert")
  /\ UNCHANGED <<acct, mark, rec, grace, pool, payv, ctxv, nx, old, mine, ctx, lead, todo, dels, ops, locv, bad>>

(* the claim fails for lack of memory: what this preparer built goes, and an entry it was replacing stays *)
PClaimFail(p) ==
  /\ pc[p] = "claim"
  /\ pst' = [pst EXCEPT ![mine[p]] = "freed"]
  /\ mine' = [mine EXCEPT ![p] = 0]
  /\ IF old[p] # 0
     \* dead-ok: needs a builder, and its second branch a recompiler or a race of two; the cfgs without them do not reach it
     THEN /\ rec' = [rec EXCEPT ![old[p]] = "none"]
          /\ cur' = [cur EXCEPT ![p] = old[p]] /\ old' = [old EXCEPT ![p] = 0]
          /\ Go(p, "unfix") /\ nx' = [nx EXCEPT ![p] = "finish"]
     ELSE Go(p, "finish") /\ UNCHANGED <<rec, cur, old, nx>>
  /\ UNCHANGED <<st, fix, mark, pay, own, acct, by, grace, pool, linked, pver, ctxv, ctx, lead, todo, dels, ops, locv, bad>>

(* insert_given (): links the entry at the end of the list, or fixes the entry it finds and retires the given one *)
Seen(p, e) == Findable(e) /\ ~(old[p] # 0 /\ rec[e] = "tobe")
PInsert(p) ==
  /\ pc[p] = "insert"
  /\ LET g == cur[p] IN
     \/ /\ \A e \in Entries : ~Seen(p, e)
        /\ st' = [st EXCEPT ![g] = "hash"]
        /\ by' = [by EXCEPT ![g] = "-"]
        /\ Go(p, "own")
        /\ UNCHANGED <<fix, grace, cur>>
     \/ \E e \in Entries :
          /\ Seen(p, e)
          \* dead-ok: needs a builder, and its second branch a recompiler or a race of two; the cfgs without them do not reach it
          /\ st' = [st EXCEPT ![g] = "retired"]
          /\ grace' = [grace EXCEPT ![g] = lf \ {p}]
          /\ fix' = [fix EXCEPT ![e] = @ + 1]
          /\ cur' = [cur EXCEPT ![p] = e]
          /\ Go(p, IF p \in Recs THEN "tobe" ELSE "lose")
          \* dead-ok: needs a builder, and its second branch a recompiler or a race of two; the cfgs without them do not reach it
          /\ UNCHANGED by
  /\ UNCHANGED <<mark, rec, pay, own, acct, pool, payv, ctxv, nx, old, mine, ctx, lead, todo, dels, ops, locv, bad>>

(* free_data_on_uninit: from here the entry frees the plan, not the preparer *)
POwn(p) ==
  /\ pc[p] = "own"
  /\ own' = [own EXCEPT ![cur[p]] = TRUE]
  /\ acct' = [acct EXCEPT ![cur[p]] = TRUE]
  /\ linked' = [linked EXCEPT ![mine[p]] = TRUE]
  /\ mine' = [mine EXCEPT ![p] = 0]
  /\ IF old[p] # 0
     \* dead-ok: needs a builder, and its second branch a recompiler or a race of two; the cfgs without them do not reach it
     THEN Go(p, "was") /\ UNCHANGED nx
     ELSE Go(p, "unfix") /\ nx' = [nx EXCEPT ![p] = "finish"]
  /\ UNCHANGED <<st, fix, mark, rec, pay, by, grace, pool, pst, pver, ctxv, cur, old, ctx, lead, todo, dels, ops,
                 locv, bad>>

(* another preparer's plan is in the cache: this one goes *)
PLose(p) ==
  /\ pc[p] = "lose"
  \* dead-ok: needs a preparer; the cfgs without one do not reach it
  /\ bad' = bad \cup Flag(pst[mine[p]] # "live", "double_free")
  /\ pst' = (IF Mutant = "loser_keeps" THEN pst ELSE [pst EXCEPT ![mine[p]] = "freed"])
  /\ mine' = [mine EXCEPT ![p] = 0]
  /\ Go(p, "unfix") /\ nx' = [nx EXCEPT ![p] = "finish"]
  /\ UNCHANGED <<entv, linked, pver, ctxv, cur, old, ctx, lead, todo, dels, ops, locv>>

(* the recompiler takes the entry it found for its own to replace, or lets it go and inserts again *)
PToBe(p) ==
  /\ pc[p] = "tobe"
  /\ LET e == cur[p] IN
     IF mark[e] # "no" \/ rec[e] # "none"
     \* dead-ok: needs a recompiler; the cfgs without one do not reach it
     THEN Go(p, "unfix") /\ nx' = [nx EXCEPT ![p] = "claim"] /\ UNCHANGED <<rec, old, cur>>
     ELSE /\ rec' = [rec EXCEPT ![e] = "tobe"]
          /\ old' = [old EXCEPT ![p] = e] /\ cur' = [cur EXCEPT ![p] = 0]
          /\ Go(p, "claim") /\ UNCHANGED nx
  /\ UNCHANGED <<st, fix, mark, pay, own, acct, by, grace, pool, payv, ctxv, mine, ctx, lead, todo, dels, ops, locv, bad>>

(* the replaced entry is marked and unfixed; the new one is unfixed after it *)
PWas(p) ==
  /\ pc[p] = "was"
  /\ LET e == old[p] IN
     \* dead-ok: needs a recompiler; the cfgs without one do not reach it
     /\ bad' = bad \cup Flag(rec[e] # "tobe" \/ mark[e] # "no", "unexpected_flag")
     /\ rec' = [rec EXCEPT ![e] = (CASE Mutant = "no_was_flag" -> "none"
                                         [] Mutant = "keeps_tobe" -> "tobe"
                                         [] OTHER -> "was")]
     \* dead-ok: needs a recompiler; the cfgs without one do not reach it
     /\ old' = [old EXCEPT ![p] = cur[p]]
     /\ cur' = [cur EXCEPT ![p] = e]
  /\ Go(p, "unfix") /\ nx' = [nx EXCEPT ![p] = "second"]
  /\ UNCHANGED <<st, fix, mark, pay, own, acct, by, grace, pool, payv, ctxv, mine, ctx, lead, todo, dels, ops, locv>>
PSecond(p) ==
  /\ pc[p] = "second"
  \* dead-ok: needs a recompiler; the cfgs without one do not reach it
  /\ cur' = [cur EXCEPT ![p] = old[p]] /\ old' = [old EXCEPT ![p] = 0]
  /\ Go(p, "unfix") /\ nx' = [nx EXCEPT ![p] = "finish"]
  /\ UNCHANGED <<entv, payv, ctxv, mine, ctx, lead, todo, dels, ops, locv, bad>>

(* the transaction ends: its class locks go *)
End(p) ==
  /\ p \in Builders \cup Execs \cup Cleaners
  /\ pc[p] = "finish"
  /\ slock' = slock \ {p}
  /\ Finish(p)
  /\ lead' = [lead EXCEPT ![p] = "-"]
  /\ UNCHANGED <<entv, payv, ctxv, nx, cur, old, mine, ctx, todo, dels, lf, xlock, ver, bad>>

(* ------------------------------------------------------------------------------------------------- execution *)
XFind(x) ==
  /\ x \in Execs /\ pc[x] = "idle" /\ ops[x] < MaxOps
  /\ \E e \in Entries :
       /\ Findable(e)
       \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
       /\ cur' = [cur EXCEPT ![x] = e]
       /\ fix' = (IF Mutant = "no_fix" THEN fix ELSE [fix EXCEPT ![e] = @ + 1])
  /\ Go(x, "lock")
  \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
  /\ UNCHANGED <<st, mark, rec, pay, own, acct, by, grace, pool, payv, ctxv, nx, old, mine, ctx, lead, todo, dels, ops,
                 locv, bad>>

(* the locks of the classes; a refusal is a lock timeout, a deadlock, an interrupt, or an entry of another
   generation, for which the client prepares again *)
XLock(x) ==
  /\ pc[x] = "lock"
  \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
  /\ \/ /\ xlock = "-" /\ slock' = slock \cup {x} /\ Go(x, "check") /\ UNCHANGED nx
     \/ Go(x, "unfix") /\ nx' = [nx EXCEPT ![x] = "finish"] /\ UNCHANGED slock
  /\ UNCHANGED <<entv, payv, ctxv, cur, old, mine, ctx, lead, todo, dels, ops, lf, xlock, ver, bad>>

(* with the locks held, an entry a DDL deleted meanwhile is refused *)
XCheck(x) ==
  /\ pc[x] = "check"
  /\ IF mark[cur[x]] # "no" /\ Mutant # "no_recheck"
     \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
     THEN Go(x, "unfix") /\ nx' = [nx EXCEPT ![x] = "finish"]
     ELSE Go(x, "take") /\ UNCHANGED nx
  /\ UNCHANGED <<entv, payv, ctxv, cur, old, mine, ctx, lead, todo, dels, ops, locv, bad>>

(* a kept clone with its context, or a new one, which may fail for lack of memory. xcache_charge_clone () counts it for
   the query that runs it; the model takes the case of a pool over its limit, where every running clone is counted *)
XTake(x) ==
  /\ pc[x] = "take"
  /\ LET e == cur[x] IN
     /\ \/ /\ pool[e] # {}
           /\ \E c \in pool[e] :
                \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
                /\ pool' = [pool EXCEPT ![e] = @ \ {c}]
                /\ ctx' = [ctx EXCEPT ![x] = c]
                /\ bad' = bad \cup Flag(cst[c] # "live" \/ cpay[c] # pay[e], "wrong_ctx")
           /\ chg' = chg \cup {ctx'[x]}
           /\ Go(x, "run") /\ UNCHANGED <<cst, cpay, nalloc, ndrop, nx>>
        \/ /\ pool[e] = {}
           /\ \E c \in Ctxs :
                /\ FreshCtx(c)
                \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
                /\ cst' = [cst EXCEPT ![c] = "live"]
                /\ cpay' = [cpay EXCEPT ![c] = pay[e]]
                /\ ctx' = [ctx EXCEPT ![x] = c]
                /\ chg' = chg \cup {c}
           /\ nalloc' = [nalloc EXCEPT ![pay[e]] = @ + 1]
           /\ UNCHANGED ndrop
           /\ bad' = bad \cup Flag(NoPlan(e), "uaf_plan")
           /\ Go(x, "run") /\ UNCHANGED <<pool, nx>>
        \/ /\ pool[e] = {}
           \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
           /\ Go(x, "unfix") /\ nx' = [nx EXCEPT ![x] = "finish"]
           /\ UNCHANGED <<pool, ctxv, ctx, bad>>
  /\ UNCHANGED <<st, fix, mark, rec, pay, own, acct, by, grace, payv, cur, old, mine, lead, todo, dels, ops, locv>>

(* the run reads the plan, its link table and its context; a DDL cannot run meanwhile *)
XRunBad(x) ==
  LET q == pay[cur[x]] IN
  Flag(st[cur[x]] = "free", "uaf_entry")
  \cup (IF NoPlan(cur[x]) THEN {"uaf_plan"} ELSE Flag(~linked[q], "unlinked") \cup Flag(pver[q] # ver, "stale_plan"))
  \cup Flag(cst[ctx[x]] # "live", "uaf_ctx")
XRun(x) ==
  /\ pc[x] = "run"
  /\ \A w \in Execs : lead[w] # x
  \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
  /\ bad' = bad \cup XRunBad(x)
  /\ Go(x, "retire")
  \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
  /\ UNCHANGED <<entv, payv, ctxv, nx, cur, old, mine, ctx, lead, todo, dels, ops, locv>>

(* xcache_clone_fixed_entry (): a parallel worker fixes the entry its leader runs, whatever its flags *)
XJoin(w, x) ==
  /\ w \in Execs /\ x \in Execs /\ w # x
  /\ pc[w] = "idle" /\ ops[w] < MaxOps
  /\ pc[x] = "run" /\ lead[x] = "-"
  /\ FixCur(w, cur[x])
  \* dead-ok: needs an execution and a worker of it; the cfgs with fewer than two executions do not reach it
  /\ lead' = [lead EXCEPT ![w] = x]
  /\ Go(w, "take")
  \* dead-ok: needs an execution and a worker of it; the cfgs with fewer than two executions do not reach it
  /\ bad' = bad \cup Flag(fix[cur[x]] = 0, "uaf_entry")
  /\ UNCHANGED <<st, mark, rec, pay, own, acct, by, grace, pool, payv, ctxv, nx, old, mine, ctx, todo, dels, ops, locv>>

(* xcache_retire_clone (), under cache_clones_mutex: kept for the next execution, or destroyed when the entry is
   deleted or the pool or the memory limit is full *)
XRetire(x) ==
  /\ pc[x] = "retire"
  /\ LET e == cur[x] IN
     /\ \/ /\ mark[e] = "no" /\ Mutant # "never_keep"
           \* dead-ok: needs an execution, and a kept context a second one; the cfgs without them do not reach it
           /\ pool' = [pool EXCEPT ![e] = @ \cup {ctx[x]}] /\ UNCHANGED <<cst, ndrop, bad>>
        \/ /\ cst' = [cst EXCEPT ![ctx[x]] = "freed"] /\ UNCHANGED pool
           /\ ndrop' = (IF Mutant = "never_keep" THEN ndrop ELSE [ndrop EXCEPT ![cpay[ctx[x]]] = @ + 1])
           /\ bad' = bad \cup Flag(pst[cpay[ctx[x]]] # "live", "ctx_after_plan")
     /\ ctx' = [ctx EXCEPT ![x] = 0]
     /\ chg' = (IF Mutant = "keeps_charge" THEN chg ELSE chg \ {ctx[x]})
  /\ Go(x, "unfix") /\ nx' = [nx EXCEPT ![x] = "finish"]
  /\ UNCHANGED <<st, fix, mark, rec, pay, own, acct, by, grace, payv, cpay, nalloc, cur, old, mine, lead, todo, dels, ops,
                 locv>>

(* ------------------------------------------- invalidation: a DDL (class lock) and a removal by sha1 (no lock) *)
IStart(d) ==
  /\ d \in Ddls \cup Drops /\ pc[d] = "idle" /\ ops[d] < MaxOps
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ IF d \in Ddls THEN xlock = "-" /\ slock = {} /\ xlock' = d ELSE UNCHANGED xlock
  /\ Go(d, "begin")
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ UNCHANGED <<entv, payv, ctxv, nx, cur, old, mine, ctx, lead, todo, dels, ops, lf, slock, ver, bad>>

IBegin(d) ==
  /\ d \in Ddls \cup Drops /\ pc[d] = "begin"
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ lf' = lf \cup {d}
  /\ todo' = [todo EXCEPT ![d] = {e \in Entries : InHash(e)}]
  /\ Go(d, "iter")
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ UNCHANGED <<entv, payv, ctxv, nx, cur, old, mine, ctx, lead, dels, ops, slock, xlock, ver, bad>>

(* xcache_entry_mark_deleted (): the compare-and-swap. The iteration passes every entry that was there when it began, and
   may pass one that was linked behind it since *)
IMark(d) ==
  /\ pc[d] = "iter"
  /\ \E e \in todo[d] \cup {f \in Entries : InHash(f)} :
       \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
       /\ todo' = [todo EXCEPT ![d] = @ \ {e}]
       /\ bad' = bad \cup Flag(st[e] = "free", "uaf_entry")
       /\ IF mark[e] # "no" \/ rec[e] = "tobe"
          \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
          THEN UNCHANGED <<mark, rec, by, cur, dels, pc>>
          ELSE /\ rec' = [rec EXCEPT ![e] = "none"]
               /\ cur' = [cur EXCEPT ![d] = e]
               /\ Go(d, "idrain")
               /\ IF fix[e] = 0 \/ Mutant = "erase_in_use"
                  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
                  THEN /\ mark' = [mark EXCEPT ![e] = "mine"] /\ by' = [by EXCEPT ![e] = d]
                       /\ dels' = [dels EXCEPT ![d] = @ \cup {e}]
                  ELSE mark' = [mark EXCEPT ![e] = "yes"] /\ UNCHANGED <<by, dels>>
  /\ UNCHANGED <<st, fix, pay, own, acct, grace, pool, payv, ctxv, nx, old, mine, ctx, lead, ops, locv>>

(* the size and the pool go while the iteration still protects the entry; an entry nobody uses loses its plan too *)
IDrain(d) ==
  /\ pc[d] = "idrain"
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ acct' = [acct EXCEPT ![cur[d]] = FALSE]
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ IF Mutant = "no_drain" THEN UNCHANGED <<cst, pool, ndrop>> ELSE DrainEffect(cur[d])
  /\ pst' = (IF Mutant = "free_at_mark" THEN [pst EXCEPT ![pay[cur[d]]] = "freed"] ELSE pst)
  /\ bad' = bad \cup DrainBad(cur[d]) \cup Flag(st[cur[d]] = "free", "uaf_entry")
  /\ IF cur[d] \in dels[d]
     \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
     THEN Go(d, "sfree") /\ UNCHANGED cur
     ELSE Go(d, "iter") /\ cur' = [cur EXCEPT ![d] = 0]
  /\ UNCHANGED <<st, fix, mark, rec, pay, own, by, grace, linked, pver, cpay, chg, nalloc, nx, old, mine, ctx, lead, todo,
                 dels, ops, locv>>

IEnd(d) ==
  /\ pc[d] = "iter" /\ todo[d] = {}
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ lf' = lf \ {d} /\ grace' = [e \in Entries |-> grace[e] \ {d}]
  /\ Go(d, "ierase")
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ UNCHANGED <<st, fix, mark, rec, pay, own, acct, by, pool, payv, ctxv, nx, cur, old, mine, ctx, lead, todo, dels, ops,
                 slock, xlock, ver, bad>>

IErase(d) ==
  /\ pc[d] = "ierase"
  /\ \E e \in dels[d] :
       /\ EraseEffect(d, e)
       \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
       /\ dels' = [dels EXCEPT ![d] = @ \ {e}]
       /\ bad' = bad \cup Flag(st[e] # "hash", "erase_twice")
  /\ UNCHANGED <<fix, mark, rec, pay, own, acct, pool, payv, ctxv, pc, nx, cur, old, mine, ctx, lead, todo, ops, locv>>

(* the DDL commits: the class has a new schema and its lock goes *)
ICommit(d) ==
  /\ pc[d] = "ierase" /\ dels[d] = {}
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ IF d \in Ddls THEN ver' = ver + 1 /\ xlock' = "-" ELSE UNCHANGED <<ver, xlock>>
  /\ Finish(d)
  \* dead-ok: needs an invalidation, and the lock and version branches a DDL; the cfgs without them do not reach it
  /\ UNCHANGED <<entv, payv, ctxv, nx, cur, old, mine, ctx, lead, todo, dels, lf, slock, bad>>

(* ---------------------------------------------------------------------------------- eviction (xcache_cleanup) *)
(* the keys of the candidates are copied while iterating: entries nobody fixed, without a flag. No pointer to an entry
   is kept past the iteration; the mutant keeps one, as the code once did *)
Evictable(e) == InHash(e) /\ fix[e] = 0 /\ mark[e] = "no" /\ rec[e] = "none"
CCollect(c) ==
  /\ c \in Cleaners /\ pc[c] = "idle" /\ ops[c] < MaxOps
  \* dead-ok: needs a cleanup; the cfgs without one do not reach it
  /\ \E e \in Entries : Evictable(e) /\ old' = [old EXCEPT ![c] = IF Mutant = "candidate_pointer" THEN e ELSE 0]
  /\ Go(c, "evict")
  \* dead-ok: needs a cleanup; the cfgs without one do not reach it
  /\ UNCHANGED <<entv, payv, ctxv, nx, cur, mine, ctx, lead, todo, dels, ops, locv, bad>>

(* the entry the key finds now is marked inside the comparison, and from then on is this process's to empty and erase *)
CEvict(c) ==
  /\ pc[c] = "evict"
  /\ \/ \E e \in Entries :
          /\ IF Mutant = "evict_in_use" THEN Findable(e) ELSE Evictable(e)
          \* dead-ok: needs a cleanup; the cfgs without one do not reach it
          /\ mark' = [mark EXCEPT ![e] = "mine"] /\ by' = [by EXCEPT ![e] = c]
          /\ cur' = [cur EXCEPT ![c] = e]
          /\ Go(c, "drain")
     \/ /\ \A e \in Entries : ~Evictable(e)
        \* dead-ok: needs a cleanup; the cfgs without one do not reach it
        /\ Go(c, "finish") /\ UNCHANGED <<mark, by, cur>>
  /\ nx' = [nx EXCEPT ![c] = "finish"]
  /\ UNCHANGED <<st, fix, rec, pay, own, acct, grace, pool, payv, ctxv, old, mine, ctx, lead, todo, dels, ops, locv, bad>>

(* ------------------------------------------------------------- a reader that fixes nothing (xcache_dump) *)
RBegin(r) ==
  /\ r \in Readers /\ pc[r] = "idle" /\ ops[r] < MaxOps
  \* dead-ok: needs a reader; the cfgs without one do not reach it
  /\ lf' = lf \cup {r}
  /\ \E e \in Entries : InHash(e) /\ cur' = [cur EXCEPT ![r] = e]
  /\ Go(r, "read")
  \* dead-ok: needs a reader; the cfgs without one do not reach it
  /\ UNCHANGED <<entv, payv, ctxv, nx, old, mine, ctx, lead, todo, dels, ops, slock, xlock, ver, bad>>
(* it reads the key, the texts, the related objects and the size, which stay until the entry is reclaimed; never the plan *)
RRead(r) ==
  /\ pc[r] = "read"
  \* dead-ok: needs a reader; the cfgs without one do not reach it
  /\ bad' = bad \cup Flag(st[cur[r]] = "free", "uaf_entry")
                 \cup (IF Mutant = "reader_reads_plan" THEN Flag(NoPlan(cur[r]), "uaf_plan") ELSE {})
  \* dead-ok: needs a reader; the cfgs without one do not reach it
  /\ cur' = [cur EXCEPT ![r] = 0]
  /\ lf' = lf \ {r} /\ grace' = [e \in Entries |-> grace[e] \ {r}]
  /\ Finish(r)
  \* dead-ok: needs a reader; the cfgs without one do not reach it
  /\ UNCHANGED <<st, fix, mark, rec, pay, own, acct, by, pool, payv, ctxv, nx, old, mine, ctx, lead, todo, dels, slock,
                 xlock, ver>>

Step(p) ==
  \/ Unfix(p) \/ Drain(p) \/ SFree(p) \/ Erase(p)
  \/ PStart(p) \/ PFind(p) \/ PMeta(p) \/ PBuild(p) \/ PClaim(p) \/ PClaimFail(p) \/ PInsert(p) \/ POwn(p)
  \/ PLose(p) \/ PToBe(p) \/ PWas(p) \/ PSecond(p) \/ End(p)
  \/ XFind(p) \/ XLock(p) \/ XCheck(p) \/ XTake(p) \/ XRun(p) \/ XRetire(p) \/ (\E x \in Execs : XJoin(p, x))
  \/ IStart(p) \/ IBegin(p) \/ IMark(p) \/ IDrain(p) \/ IEnd(p) \/ IErase(p) \/ ICommit(p)
  \/ CCollect(p) \/ CEvict(p)
  \/ RBegin(p) \/ RRead(p)

Quiet == \A p \in Procs : pc[p] = "idle"
(* every process is between two operations: what is left to do is to reclaim, or nothing *)
Rest == Quiet /\ (\A e \in Entries : st[e] # "retired") /\ UNCHANGED vars

Next == (\E p \in Procs : Step(p)) \/ (\E e \in Entries : Reclaim(e)) \/ Rest

Spec == Init /\ [][Next]_vars
FairSpec == Spec /\ (\A p \in Procs : WF_vars(Step(p) /\ pc[p] # "idle")) /\ (\A e \in Entries : WF_vars(Reclaim(e)))

(* ------------------------------------------------------------------------------------------------ properties *)
NoBadAccess == bad = {}

(* a live plan has exactly one owner: the preparer that built it, or the one entry that frees it *)
Owners(q) == Cardinality({p \in Procs : mine[p] = q}) + Cardinality({e \in Entries : own[e] /\ pay[e] = q})
OneOwner == \A q \in Pays : (pst[q] = "live") = (Owners(q) = 1)
NoSecondOwner == \A q \in Pays : Owners(q) <= 1

(* a live context is run by one execution or kept by one entry, over a live plan *)
Holders(c) == Cardinality({x \in Execs : ctx[x] = c}) + Cardinality({e \in Entries : c \in pool[e]})
OneHolder == \A c \in Ctxs : IF cst[c] = "live" THEN Holders(c) = 1 /\ pst[cpay[c]] = "live" ELSE Holders(c) = 0

(* the memory counter of the cache holds the size of the entries that can be found, and of none that is gone *)
SizeCounted ==
  \A e \in Entries :
    /\ acct[e] => InHash(e) /\ own[e]
    /\ InHash(e) /\ own[e] /\ mark[e] = "no" => acct[e]

(* a clone is counted for a query only while that query runs it *)
ChargedRuns == \A c \in chg : \E x \in Execs : ctx[x] = c

(* one entry of the query is the current one *)
OneCurrent == Cardinality({e \in Entries : Current(e)}) <= 1

(* a committed DDL leaves no entry of the old schema to be found *)
NoStaleEntry == xlock = "-" => \A e \in Entries : Findable(e) => pver[pay[e]] = ver

(* an execution makes a context only when none is kept: a plan has no more than run at once, besides those thrown
   away for a reason (the entry was deleted, or the pool or the memory limit was full) *)
KeptContexts == \A q \in Pays : nalloc[q] <= Cardinality(Execs) + ndrop[q]

(* at rest nothing is left but what the entries in the hash own *)
NoLeak ==
  (Quiet /\ \A e \in Entries : st[e] # "retired") =>
    /\ \A q \in Pays : pst[q] = "live" => \E e \in Entries : InHash(e) /\ pay[e] = q
    /\ \A e \in Entries : InHash(e) => fix[e] = 0 /\ mark[e] = "no" /\ rec[e] = "none"

(* -------------------------------------------------------------------------------------- inductive invariant *)
Invals == Ddls \cup Drops
Users == Builders \cup Execs
UnfixPcs == {"unfix", "drain", "sfree", "erase"}

(* the bounds of what the actions index with *)
TypeInv ==
  /\ st \in [Entries -> {"free", "claimed", "hash", "retired"}]
  /\ fix \in [Entries -> 0..12]
  /\ mark \in [Entries -> {"no", "yes", "mine"}]
  /\ rec \in [Entries -> {"none", "tobe", "was"}]
  /\ pay \in [Entries -> Pays \cup {0}]
  /\ own \in [Entries -> BOOLEAN]
  /\ acct \in [Entries -> BOOLEAN]
  /\ by \in [Entries -> Procs \cup {"-"}]
  /\ grace \in [Entries -> SUBSET Procs]
  /\ pool \in [Entries -> SUBSET Ctxs]
  /\ pst \in [Pays -> {"none", "live", "freed"}]
  /\ linked \in [Pays -> BOOLEAN]
  /\ pver \in [Pays -> Nat]
  /\ cst \in [Ctxs -> {"none", "live", "freed"}]
  /\ cpay \in [Ctxs -> Pays \cup {0}]
  /\ chg \in SUBSET Ctxs
  /\ nalloc \in [Pays -> Nat]
  /\ ndrop \in [Pays -> Nat]
  /\ pc \in [Procs -> {"idle", "find", "build", "meta", "claim", "insert", "own", "lose", "tobe", "was", "second",
                       "finish", "unfix", "drain", "sfree", "erase", "lock", "check", "take", "run", "retire", "begin", "iter",
                       "idrain", "ierase", "evict", "read"}]
  /\ nx \in [Procs -> {"-", "finish", "claim", "second"}]
  /\ cur \in [Procs -> Entries \cup {0}]
  /\ old \in [Procs -> Entries \cup {0}]
  /\ mine \in [Procs -> Pays \cup {0}]
  /\ ctx \in [Procs -> Ctxs \cup {0}]
  /\ lead \in [Procs -> Execs \cup {"-"}]
  /\ todo \in [Procs -> SUBSET Entries]
  /\ dels \in [Procs -> SUBSET Entries]
  /\ ops \in [Procs -> Nat]
  /\ lf \in SUBSET Procs
  /\ slock \in SUBSET Procs
  /\ xlock \in Procs \cup {"-"}
  /\ ver \in Nat
  /\ bad = {}

(* where each role can be, and what it holds there *)
PcInv ==
  /\ \A p \in Builders :
       /\ pc[p] \in {"idle", "find", "build", "meta", "claim", "insert", "own", "lose", "tobe", "was", "second",
                     "finish"} \cup UnfixPcs
       /\ (pc[p] \in {"find", "meta", "lose"} => p \in Preps) /\ (pc[p] \in {"tobe", "was", "second"} => p \in Recs)
       /\ pc[p] \in UnfixPcs => nx[p] \in {"finish", "claim", "second"} /\ (p \in Preps => nx[p] = "finish")
       /\ ctx[p] = 0 /\ lead[p] = "-"
  /\ \A x \in Execs :
       /\ pc[x] \in {"idle", "lock", "check", "take", "run", "retire", "finish"} \cup UnfixPcs
       /\ pc[x] \in UnfixPcs => nx[x] = "finish"
       /\ old[x] = 0 /\ mine[x] = 0
  /\ \A d \in Invals : pc[d] \in {"idle", "begin", "iter", "idrain", "sfree", "ierase"} /\ old[d] = 0 /\ mine[d] = 0
                       /\ ctx[d] = 0 /\ lead[d] = "-"
  /\ \A c \in Cleaners : pc[c] \in {"idle", "evict", "drain", "sfree", "erase", "finish"}
                         /\ (pc[c] \in {"drain", "sfree", "erase"} => nx[c] = "finish") /\ old[c] = 0 /\ mine[c] = 0 /\ ctx[c] = 0
                         /\ lead[c] = "-"
  /\ \A r \in Readers : pc[r] \in {"idle", "read"} /\ old[r] = 0 /\ mine[r] = 0 /\ ctx[r] = 0 /\ lead[r] = "-"
  /\ \A p \in Procs \ Invals : todo[p] = {} /\ dels[p] = {}

CurInv ==
  \A p \in Procs :
    (cur[p] # 0) = (pc[p] \in {"meta", "insert", "own", "lose", "tobe", "was", "lock", "check", "take", "run",
                               "retire", "idrain", "read"} \cup UnfixPcs)

(* the fixes: one for each user at cur, and one for each entry a recompiler keeps in old *)
FixPcs == {"meta", "own", "lose", "tobe", "was", "lock", "check", "take", "run", "retire", "unfix"}
FixCount(e) == Cardinality({p \in Users : cur[p] = e /\ pc[p] \in FixPcs}) + Cardinality({p \in Recs : old[p] = e})
FixInv ==
  /\ \A p \in Users : pc[p] \in FixPcs => st[cur[p]] = "hash"
  /\ \A p \in Recs : old[p] # 0 => st[old[p]] = "hash"
  /\ \A e \in Entries : st[e] = "hash" => fix[e] = FixCount(e)

FreeInv ==
  \A e \in Entries :
    st[e] = "free" => fix[e] = 0 /\ mark[e] = "no" /\ rec[e] = "none" /\ pay[e] = 0 /\ ~own[e] /\ pool[e] = {}

ClaimedInv ==
  /\ \A p \in Users : pc[p] = "insert" =>
       LET e == cur[p] IN st[e] = "claimed" /\ fix[e] = 1 /\ mark[e] = "no" /\ rec[e] = "none" /\ ~own[e]
                          /\ pool[e] = {} /\ pay[e] = mine[p] /\ by[e] = p
  /\ \A e \in Entries : st[e] = "claimed" => \E p \in Builders : pc[p] = "insert" /\ cur[p] = e
  /\ \A p, q \in Builders : pc[p] = "insert" /\ pc[q] = "insert" /\ cur[p] = cur[q] => p = q

(* the one process that may still touch an entry nobody uses, and how far it is *)
Eraser(e) == by[e]
Emptying(e) == pc[Eraser(e)] \in {"drain", "idrain"} /\ cur[Eraser(e)] = e
Freeing(e) == pc[Eraser(e)] = "sfree" /\ cur[Eraser(e)] = e
HashInv ==
  \A e \in Entries :
    st[e] = "hash" =>
      /\ mark[e] # "mine" => pay[e] # 0 /\ pst[pay[e]] = "live" /\ linked[pay[e]]
      /\ own[e] \/ \E p \in Builders : pc[p] = "own" /\ cur[p] = e /\ mine[p] = pay[e]
      /\ mark[e] = "yes" => fix[e] > 0 /\ rec[e] = "none"
      /\ mark[e] = "mine" => /\ fix[e] = 0 /\ rec[e] = "none" /\ own[e]
                             /\ by[e] \in Users \cup Invals \cup Cleaners
                             /\ IF by[e] \in Invals THEN e \in dels[by[e]]
                                ELSE pc[by[e]] \in {"drain", "sfree", "erase"} /\ cur[by[e]] = e
                             /\ IF Emptying(e) \/ Freeing(e) THEN pay[e] # 0 /\ pst[pay[e]] = "live" ELSE pay[e] = 0
                             /\ ~Emptying(e) => pool[e] = {} /\ ~acct[e]
      /\ rec[e] = "was" => fix[e] > 0
      /\ rec[e] = "tobe" => \E r \in Recs : old[r] = e /\ pc[r] \in {"claim", "insert", "own", "was"}
OwnPcInv ==
  \A p \in Builders : pc[p] = "own" => ~own[cur[p]] /\ mine[p] = pay[cur[p]] /\ old[p] # cur[p]

EraserInv ==
  /\ \A p \in Users \cup Cleaners : pc[p] \in {"drain", "sfree", "erase"} =>
       st[cur[p]] = "hash" /\ mark[cur[p]] = "mine" /\ by[cur[p]] = p
  /\ \A d \in Invals : \A e \in dels[d] :
       st[e] = "hash" /\ mark[e] = "mine" /\ by[e] = d /\ pc[d] \in {"iter", "idrain", "sfree", "ierase"}
  /\ \A d \in Invals : /\ pc[d] = "sfree" => cur[d] \in dels[d]
                       /\ pc[d] = "idrain" /\ st[cur[d]] = "hash" /\ mark[cur[d]] = "mine" /\ by[cur[d]] = d => cur[d] \in dels[d]
                       /\ pc[d] = "idrain" /\ st[cur[d]] = "hash" => mark[cur[d]] # "no"

RetiredInv ==
  \A e \in Entries :
    st[e] = "retired" => /\ pool[e] = {}
                         /\ own[e] => pay[e] = 0 /\ mark[e] = "mine"
                         /\ ~own[e] => pay[e] # 0
                         /\ by[e] # "-"

RecInv ==
  \A r \in Builders :
    /\ old[r] # 0 => /\ r \in Recs
                     /\ pc[r] \in {"claim", "insert", "own", "was", "second"} \cup UnfixPcs
                     /\ pc[r] \in {"claim", "insert", "own", "was"} => rec[old[r]] = "tobe" /\ mark[old[r]] = "no"
                     /\ pc[r] \in UnfixPcs => nx[r] = "second"
    /\ pc[r] \in {"was", "second"} \/ (pc[r] \in UnfixPcs /\ nx[r] = "second") => old[r] # 0
    /\ pc[r] = "was" => old[r] # cur[r] /\ own[cur[r]]

(* an entry has one replacer, and until its replacement is in the hash no other is current; the replacement may itself be
   taken for replacing before the old entry is marked, so several replacers can be past that point *)
Replacing(r) == old[r] # 0 /\ pc[r] \in {"claim", "insert"}
Replaced(r) == old[r] # 0 /\ pc[r] \in {"own", "was"}
ReplaceInv ==
  /\ \A p, q \in Recs :
       (p # q /\ (Replacing(p) \/ Replaced(p)) /\ (Replacing(q) \/ Replaced(q))) => old[p] # old[q]
  /\ \A p, q \in Recs : (Replacing(p) /\ Replacing(q)) => p = q
  /\ \A r \in Recs : Replacing(r) => \A e \in Entries : ~Current(e)
CurrentInv == \A e, f \in Entries : Current(e) /\ Current(f) => e = f

(* what a preparer built is its own until the entry takes it *)
MineInv ==
  /\ \A p \in Builders :
       /\ (mine[p] # 0) = (pc[p] \in {"claim", "insert", "own", "lose", "tobe"}
                           \/ (pc[p] \in UnfixPcs /\ nx[p] = "claim"))
       /\ mine[p] # 0 => pst[mine[p]] = "live" /\ linked[mine[p]] /\ pver[mine[p]] = ver
  /\ \A p, q \in Builders : mine[p] # 0 /\ mine[p] = mine[q] => p = q
  /\ \A p \in Builders : \A e \in Entries : mine[p] # 0 /\ own[e] => pay[e] # mine[p]
  /\ \A e, f \in Entries : own[e] /\ own[f] /\ pay[e] = pay[f] /\ pay[e] # 0 => e = f
  /\ \A e \in Entries : own[e] => st[e] \in {"hash", "retired"}
  /\ \A q \in Pays : pst[q] = "live" => (\E p \in Builders : mine[p] = q) \/ (\E e \in Entries : own[e] /\ pay[e] = q)

CtxInv ==
  /\ \A x \in Execs : (ctx[x] # 0) = (pc[x] \in {"run", "retire"})
  /\ \A x \in Execs : ctx[x] # 0 => cst[ctx[x]] = "live" /\ cpay[ctx[x]] = pay[cur[x]]
  /\ \A x, y \in Execs : ctx[x] # 0 /\ ctx[x] = ctx[y] => x = y
  /\ \A e \in Entries : \A c \in pool[e] : cst[c] = "live" /\ cpay[c] = pay[e] /\ pay[e] # 0 /\ pst[pay[e]] = "live"
                                           /\ (\A x \in Execs : ctx[x] # c)
  /\ \A e, f \in Entries : e # f => pool[e] \cap pool[f] = {}
  /\ \A c \in Ctxs : cst[c] = "live" => (\E x \in Execs : ctx[x] = c) \/ (\E e \in Entries : c \in pool[e])
LiveCtxs(q) == {c \in Ctxs : cst[c] = "live" /\ cpay[c] = q}
CountInv ==
  \A q \in Pays : /\ nalloc[q] = Cardinality(LiveCtxs(q)) + ndrop[q]
                  /\ Cardinality(LiveCtxs(q)) <= Cardinality(Execs)

(* the class locks *)
LockInv ==
  /\ \A p \in Builders : (p \in slock) = (pc[p] # "idle")
  /\ \A x \in Execs : /\ x \in slock => pc[x] # "idle" /\ lead[x] = "-"
                      /\ pc[x] \in {"check", "take", "run", "retire"} /\ lead[x] = "-" => x \in slock
  /\ slock \in SUBSET Users
  /\ \A d \in Ddls : (xlock = d) = (pc[d] # "idle")
  /\ xlock \in Ddls \cup {"-"}
  /\ xlock # "-" => slock = {}
  /\ \A w \in Execs : lead[w] # "-" =>
       /\ lead[w] # w /\ pc[lead[w]] = "run" /\ lead[lead[w]] = "-"
       /\ pc[w] \in {"take", "run", "retire", "finish"} \cup UnfixPcs
       /\ pc[w] \in {"take", "run"} => pay[cur[w]] = pay[cur[lead[w]]]

(* the schema: what may still run was made for the current one *)
SchemaInv ==
  /\ \A e \in Entries : st[e] = "hash" /\ mark[e] = "no" =>
       /\ xlock = "-" \/ pc[xlock] = "begin" => pver[pay[e]] = ver
       /\ xlock # "-" => pc[xlock] # "ierase" /\ (pc[xlock] \in {"iter", "idrain", "sfree"} => e \in todo[xlock])
  /\ \A x \in Execs : pc[x] \in {"take", "run"} => pver[pay[cur[x]]] = ver

(* the lock-free readers *)
Held(p, e) == st[e] = "hash" \/ (st[e] = "retired" /\ p \in grace[e])
ReadInv ==
  /\ \A d \in Invals : (d \in lf) = (pc[d] \in {"iter", "idrain", "sfree"})
  /\ \A r \in Readers : (r \in lf) = (pc[r] = "read")
  /\ lf \in SUBSET (Invals \cup Readers)
  /\ \A d \in Invals : /\ pc[d] \notin {"iter", "idrain", "sfree"} => todo[d] = {}
                       /\ \A e \in todo[d] : Held(d, e)
                       /\ pc[d] = "idrain" => Held(d, cur[d])
  /\ \A r \in Readers : pc[r] = "read" => Held(r, cur[r])
  (* a retired entry another process still holds is one the cache owned *)
  /\ \A e \in Entries : st[e] = "retired" /\ ~own[e] => \A d \in Invals : e \notin todo[d] /\ (pc[d] = "idrain" => cur[d] # e)
  /\ \A e \in Entries : st[e] = "retired" /\ ~own[e] => \A r \in Readers : pc[r] = "read" => cur[r] # e

IndInv ==
  /\ TypeInv
  /\ PcInv
  /\ CurInv
  /\ FixInv
  /\ FreeInv
  /\ ClaimedInv
  /\ HashInv
  /\ OwnPcInv
  /\ EraserInv
  /\ RetiredInv
  /\ RecInv
  /\ ReplaceInv
  /\ CurrentInv
  /\ MineInv
  /\ CtxInv
  /\ CountInv
  /\ LockInv
  /\ SchemaInv
  /\ ReadInv
  /\ NoBadAccess
  /\ OneOwner
  /\ OneHolder
  /\ OneCurrent
  /\ NoStaleEntry
  /\ KeptContexts
  /\ SizeCounted
  /\ ChargedRuns

CInit ==
  /\ Preps = {"p1"} /\ Recs = {"r1", "r2"} /\ Execs = {"x1", "x2"} /\ Ddls = {"d1"} /\ Drops = {"o1"}
  /\ Cleaners = {"c1"} /\ Readers = {"t1"}
  /\ Entries = {1, 2, 3} /\ Pays = {1, 2, 3} /\ Ctxs = {1, 2, 3}
  /\ MaxOps \in Nat /\ Mutant = "none"

(* outcomes the model must be able to reach: each is checked as an invariant that has to fail *)
NotLoser == \A p \in Procs : pc[p] # "lose"
NotRemovedInUse == \A x \in Execs : ~(pc[x] = "run" /\ mark[cur[x]] = "yes")
NotOldPlanRuns == \A x \in Execs : ~(pc[x] = "run" /\ rec[cur[x]] = "was")
NotReused == \A x \in Execs : ~(pc[x] = "run" /\ ops[x] = 1 /\ nalloc[pay[cur[x]]] = 1)
NotReaderOnRetired == \A r \in Readers : ~(pc[r] = "read" /\ st[cur[r]] = "retired")
NotRefusedAfterDdl == \A x \in Execs : ~(pc[x] = "check" /\ mark[cur[x]] # "no")
NotWorkerRuns == \A x \in Execs : ~(pc[x] = "run" /\ lead[x] # "-")
NotEvicted == \A c \in Cleaners : pc[c] # "sfree"
NotReaderOnFreedPlan == \A r \in Readers : ~(pc[r] = "read" /\ InHash(cur[r]) /\ pay[cur[r]] = 0)

Done == <>[](Quiet /\ \A e \in Entries : st[e] # "retired")
=============================================================================
