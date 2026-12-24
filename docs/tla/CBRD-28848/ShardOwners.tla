---------------------------- MODULE ShardOwners ----------------------------
(* Who may touch a shard of a query context, with the references that one thread takes several times (runtime_memory.c
   rtmem_qctx_attach, rtmem_qctx_detach, rtmem_qctx_destroy, rtmem_qctx_get_or_create_shard,
   rtmem_qctx_adopt_detached_shards). QueryCtxHandoff has the memory, the caches and the account, but a thread attaches one
   time there; the recorded runs show a thread with several references. A detach lets every shard of the thread go, also when the
   thread keeps other references. *)
EXTENDS Integers, FiniteSets
CONSTANTS
  \* @type: Set(Str);
  Threads,
  \* @type: Set(Str);
  Shards,
  \* @type: Int;
  MaxRef,
  \* @type: Str;
  Mutant
VARIABLES
  \* @type: Str;
  ctx,
  \* @type: Bool;
  first,
  \* @type: Int;
  users,
  \* @type: Str -> Int;
  refs,
  \* @type: Str -> Str;
  owner,
  \* @type: Str -> Str;
  letting,
  \* @type: Str -> Bool;
  used,
  \* @type: Str -> Set(Str);
  mine
vars == <<ctx, first, users, refs, owner, letting, used, mine>>
\* ctx: none, live, dead (freed); first: the reference of the query itself; refs: the references each thread took;
\* owner: "new" no such shard yet, "free" its owner let it go; letting: a thread is in a detach; used: the shard was given memory;
\* mine: a ghost, the shards that a thread claimed and did not let go: it writes them without a lock

Init == /\ ctx = "none" /\ first = FALSE /\ users = 0 /\ refs = [t \in Threads |-> 0] /\ owner = [s \in Shards |-> "new"]
        /\ letting = [t \in Threads |-> "no"] /\ used = [s \in Shards |-> FALSE] /\ mine = [t \in Threads |-> {}]

Create == ctx = "none" /\ ctx' = "live" /\ first' = TRUE /\ users' = 1 /\ UNCHANGED <<refs, owner, letting, used, mine>>
\* one atomic; the caller knows that somebody holds a reference meanwhile: the query, or the thread that waits for it
Attach(t) == /\ ctx = "live" /\ users > 0 /\ refs[t] < MaxRef /\ letting[t] = "no"
             /\ (first \/ \E r \in Threads : refs[r] > 0)
             /\ refs' = [refs EXCEPT ![t] = @ + 1] /\ users' = users + 1 /\ UNCHANGED <<ctx, first, owner, letting, used, mine>>
\* one CAS on owner_tid: a new shard, or one that its owner let go; the memory of the shard is touched after it
Claim(t, s) == /\ ctx = "live" /\ refs[t] > 0 /\ letting[t] = "no"
               /\ owner[s] \in {"new", "free"} \/ (Mutant = "take_owned" /\ owner[s] # t)
               /\ owner' = [owner EXCEPT ![s] = t] /\ used' = [used EXCEPT ![s] = TRUE]
               /\ mine' = [mine EXCEPT ![t] = @ \cup {s}] /\ UNCHANGED <<ctx, first, users, refs, letting>>
\* rtmem_qctx_detach: it lets its shards go one by one, then gives the reference back; the last one frees the context
StartDetach(t) == /\ refs[t] > 0 /\ letting[t] = "no" /\ letting' = [letting EXCEPT ![t] = "yes"]
                  /\ UNCHANGED <<ctx, first, users, refs, owner, used, mine>>
Let(t, s) == /\ letting[t] = "yes" /\ owner[s] = t /\ owner' = [owner EXCEPT ![s] = "free"]
             /\ mine' = [mine EXCEPT ![t] = @ \ {s}] /\ UNCHANGED <<ctx, first, users, refs, letting, used>>
Detach(t) == /\ letting[t] = "yes" /\ (Mutant = "keep_shard" \/ \A s \in Shards : owner[s] # t)
             /\ letting' = [letting EXCEPT ![t] = "no"]
             /\ refs' = [refs EXCEPT ![t] = @ - 1] /\ users' = users - 1
             /\ ctx' = IF users = 1 THEN "dead" ELSE ctx
             /\ UNCHANGED <<first, owner, used, mine>>
\* rtmem_qctx_destroy: the reference of the query, one time (destroy_pending)
Destroy == /\ ctx = "live" /\ first /\ first' = FALSE /\ users' = users - 1
           /\ ctx' = IF users = 1 \/ Mutant = "destroy_now" THEN "dead" ELSE ctx
           /\ UNCHANGED <<refs, owner, letting, used, mine>>
Next == \/ Create \/ Destroy
        \/ \E t \in Threads : Attach(t) \/ StartDetach(t) \/ Detach(t) \/ \E s \in Shards : Claim(t, s) \/ Let(t, s)
Spec == Init /\ [][Next]_vars

\* @type: (Str) => Int;
RefOf(t) == IF t \in Threads THEN refs[t] ELSE 0
TypeOK == /\ ctx \in {"none", "live", "dead"} /\ first \in BOOLEAN /\ users \in Int
          /\ refs \in [Threads -> Int] /\ (\A t \in Threads : refs[t] >= 0 /\ refs[t] <= MaxRef) /\ owner \in [Shards -> Threads \cup {"new", "free"}]
          /\ letting \in [Threads -> {"no", "yes"}] /\ used \in [Shards -> BOOLEAN] /\ mine \in [Threads -> SUBSET Shards]
\* S1 the count is exact: the context is freed by the last user, and never while a thread holds a reference
S1_Count == /\ users = (IF first THEN 1 ELSE 0) + RefOf("t1") + RefOf("t2") + RefOf("t3")
            /\ (ctx = "live" <=> users > 0)
\* S2 a shard has an owner only while that thread holds a reference
S2_OwnerAttached == \A t \in Threads : (\E s \in Shards : owner[s] = t) => refs[t] > 0
\* S3 nothing is owned in a context that is freed
S3_NothingOwnedAtEnd == ctx # "live" => \A s \in Shards : owner[s] \in {"new", "free"}
\* S4 no thread takes a shard from the one that uses it
S4_NeverTaken == \A t \in Threads, s \in Shards : (s \in mine[t]) <=> (owner[s] = t)
InDetach == \A t \in Threads : letting[t] = "yes" => refs[t] > 0
IndInv ==
  /\ TypeOK
  /\ S1_Count
  /\ S2_OwnerAttached
  /\ S3_NothingOwnedAtEnd
  /\ S4_NeverTaken
  /\ InDetach

W_Nested == ~(\E t \in Threads, s \in Shards : refs[t] > 1 /\ letting[t] = "yes" /\ owner[s] = t)
W_AdoptedBack == ~(\E t \in Threads, s \in Shards : ~first /\ refs[t] > 0 /\ owner[s] = t /\ \E r \in Threads \ {t} : letting[r] = "yes")
W_LastFrees == ~(ctx = "dead" /\ \E s \in Shards : used[s])
CInit == Threads = {"t1", "t2", "t3"} /\ Shards = {"s1", "s2"} /\ MaxRef \in 1..8 /\ Mutant = "none"
=============================================================================
