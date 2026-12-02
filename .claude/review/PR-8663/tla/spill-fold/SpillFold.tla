---------------------------- MODULE SpillFold ----------------------------
(* PR 8663 (CBRD-28181), head 615d10946b: a serial hash GROUP BY whose table evicts groups (query_executor.c).
   - Row (qexec_hash_gby_agg_tuple ()): a row of a key the table holds folds into its group (moved to the MRU end); a
     row of another key makes a group, and a full table first evicts its LRU group.
   - Evict (qexec_gby_spill_group () / qdata_save_agg_htable_to_list ()): before the partitions are on, the group goes
     to the shared partial list (the leftovers, in eviction order); after, to its partition's list (by its key's
     hash).  A key made again after an eviction counts a re-creation; qexec_gby_spill_check () turns the partitions
     on once the re-creations reach the threshold.
   - End of input (qexec_gby_spill_table ()): with the partitions on, the table's groups go to their partitions
     after the evicted ones.
   - Fold (qexec_gby_hash_merge (), 615d10946b): each partition folds the leftovers split by partition first, then
     its own list linked after them (qfile_connect_list ()); a group's first tuple is the first entry the fold
     reads.  Without the partitions, the leftovers and the table go to develop's sort, which reads the leftovers in
     eviction order first.
   The groups' first tuples, counts and the set of keys are the answer. *)
EXTENDS Integers, Sequences, FiniteSets

\* apalache-type: Mutant Str
\* apalache-type: N Int
\* apalache-type: C Int
\* apalache-type: Th Int
\* apalache-type: Keys Set(Int)

\* Mutant: "none" (head) | "partitions-first" (1d41976a2: the partition's own list before the leftovers) |
\* "drop-leftovers" (the leftovers left out of the fold) | "table-first" (the table's groups written before the
\* evicted ones) | "no-activate" (the partitions never on: develop's path, a pass)
CONSTANTS N,      \* rows
  C,              \* groups the table holds
  Th,             \* re-creations that turn the partitions on
  Keys,
  Mutant

\* the partition of a key (its hash)
Part(k) == k % 2

VARIABLES r, input, table, seen, recreated, active, left, part, done, out

vars == <<r, input, table, seen, recreated, active, left, part, done, out>>

\* a group: its key, the row it began on (its first tuple), its rows
Entry(k, f, c) == [key |-> k, first |-> f, cnt |-> c]

Init ==
  /\ r = 1 /\ input = <<>> /\ table = <<>> /\ seen = {} /\ recreated = 0 /\ active = FALSE
  /\ left = <<>> /\ part = [p \in {0, 1} |-> <<>>] /\ done = FALSE /\ out = [k \in {} |-> Entry(0, 0, 0)]

InTable(k) == \E j \in 1..Len(table) : table[j].key = k
IdxOf(k) == CHOOSE j \in 1..Len(table) : table[j].key = k
Remove(s, j) == [m \in 1..(Len(s) - 1) |-> IF m < j THEN s[m] ELSE s[m + 1]]

\* one row of key k at row index idx over the state st (the table, the keys seen, the re-creations, the partitions'
\* switch, the leftovers, the partitions' lists)
Step(st, k, idx) ==
  LET tb == st.table
      inT == \E j \in 1..Len(tb) : tb[j].key = k
  IN IF inT
     THEN LET j == CHOOSE j \in 1..Len(tb) : tb[j].key = k
          IN [st EXCEPT !.table = Append(Remove(tb, j), [tb[j] EXCEPT !.cnt = @ + 1])]
     ELSE LET full == Len(tb) = C
              ev == tb[1]
              rest == IF full THEN Tail(tb) ELSE tb
              rec == IF k \in st.seen THEN st.recreated + 1 ELSE st.recreated
          IN [table |-> Append(rest, Entry(k, idx, 1)),
              seen |-> st.seen \cup {k},
              recreated |-> rec,
              \* qexec_gby_spill_check (): the partitions on for the evictions after this one
              active |-> (st.active \/ (Mutant # "no-activate" /\ rec >= Th)),
              left |-> IF full /\ ~st.active THEN Append(st.left, ev) ELSE st.left,
              part |-> IF full /\ st.active THEN [st.part EXCEPT ![Part(ev.key)] = Append(@, ev)] ELSE st.part]

St0 == [table |-> <<>>, seen |-> {}, recreated |-> 0, active |-> FALSE, left |-> <<>>, part |-> [p \in {0, 1} |-> <<>>]]
Cur == [table |-> table, seen |-> seen, recreated |-> recreated, active |-> active, left |-> left, part |-> part]

\* the state the rows of s leave
Replay(s) == LET F[m \in 0..Len(s)] == IF m = 0 THEN St0 ELSE Step(F[m - 1], s[m], m) IN F[Len(s)]

Row ==
  /\ ~done /\ r <= N
  /\ \E k \in Keys :
       LET st == Step(Cur, k, r)
       IN /\ input' = Append(input, k)
          /\ table' = st.table /\ seen' = st.seen /\ recreated' = st.recreated /\ active' = st.active
          /\ left' = st.left /\ part' = st.part
  /\ r' = r + 1
  /\ UNCHANGED <<done, out>>

\* fold a sequence of entries into groups: the first entry of a key gives its first tuple, the counts add up
\* @type: (Seq({key: Int, first: Int, cnt: Int})) => (Int -> {key: Int, first: Int, cnt: Int});
Fold(s) ==
  LET ks == {s[j].key : j \in 1..Len(s)}
      firstIdx(k) == CHOOSE j \in 1..Len(s) : s[j].key = k /\ \A m \in 1..(j - 1) : s[m].key # k
      total(k) == LET F[m \in 0..Len(s)] == IF m = 0 THEN 0 ELSE F[m - 1] + (IF s[m].key = k THEN s[m].cnt ELSE 0)
                  IN F[Len(s)]
  IN [k \in ks |-> Entry(k, s[firstIdx(k)].first, total(k))]

Filter(s, p) == SelectSeq(s, LAMBDA e : Part(e.key) = p)

\* the fold at the end of the input over the state st
Final(st) ==
  LET tbl == st.table
      \* qexec_gby_spill_table (): the table after the evicted groups (or before, under "table-first")
      parts == [p \in {0, 1} |-> IF Mutant = "table-first" THEN Filter(tbl, p) \o st.part[p] ELSE st.part[p] \o Filter(tbl, p)]
      lft == IF Mutant = "drop-leftovers" THEN <<>> ELSE st.left
      seqOf(p) == IF Mutant = "partitions-first" THEN parts[p] \o Filter(lft, p) ELSE Filter(lft, p) \o parts[p]
      f0 == Fold(seqOf(0))
      f1 == Fold(seqOf(1))
  IN IF st.active
       THEN [k \in DOMAIN f0 \cup DOMAIN f1 |-> IF k \in DOMAIN f0 THEN f0[k] ELSE f1[k]]
       \* develop's sort of the leftovers then the table
       ELSE Fold(lft \o tbl)

\* the end of the input and the fold
End ==
  /\ ~done /\ r > N
  /\ done' = TRUE
  /\ out' = Final(Cur)
  /\ UNCHANGED <<r, input, table, seen, recreated, active, left, part>>

Stop == done /\ UNCHANGED vars

Next == Row \/ End \/ Stop
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
\* what develop's sort GROUP BY answers on the input: every key's first row and count
Truth == [k \in {input[j] : j \in 1..Len(input)} |->
            Entry(k, CHOOSE j \in 1..Len(input) : input[j] = k /\ \A m \in 1..(j - 1) : input[m] # k,
                  Cardinality({j \in 1..Len(input) : input[j] = k}))]

\* C1 (PR Purpose, JIRA): the groups and their aggregates are develop's
SameGroups == done => (DOMAIN out = DOMAIN Truth /\ \A k \in DOMAIN out : out[k].cnt = Truth[k].cnt)
\* C2 (615d10946b, HyunukLee's review 4673340987): a group's first tuple is the first row of its key, as develop's
FirstTuple == done => \A k \in DOMAIN out \cap DOMAIN Truth : out[k].first = Truth[k].first

K3 == {1, 2, 3}
K4 == {1, 2, 3, 4}

\* the state is the replay of the rows read so far, and the answer the fold of it (the run is a function of its input)
IndInv ==
  /\ r \in 1..(N + 1)
  /\ input \in [1..(r - 1) -> Keys]
  /\ done \in BOOLEAN
  /\ (done => r = N + 1)
  /\ LET st == Replay(input)
     IN /\ table = st.table /\ seen = st.seen /\ recreated = st.recreated /\ active = st.active
        /\ left = st.left /\ part = st.part
        /\ out = IF done THEN Final(st) ELSE [k \in {} |-> Entry(0, 0, 0)]
  /\ SameGroups
  /\ FirstTuple

NotActive == ~(done /\ active /\ Len(left) > 0)
=============================================================================
