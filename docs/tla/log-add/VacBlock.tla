------------------------------ MODULE VacBlock ------------------------------
(* The flush walks the log in address order and makes the entry of each vacuum block: the link of the MVCC records, the
   newest MVCCID and a lower bound of the MVCCIDs. A record is one position of the log; a block has B of them. *)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS B,             \* records of a block
          Trans,         \* transactions with an MVCCID
          Recs,          \* MVCC records of each
          Notify,        \* TRUE: a transaction that is over writes one more record with its old MVCCID
          Max,           \* positions of the log
          Samples,       \* flushes at most
          Mutant

None == -1
Pos == 1 .. Max
BlockOf(x) == (x - 1) \div B
Min(S) == CHOOSE x \in S : \A y \in S : x <= y
MaxOf(S) == CHOOSE x \in S : \A y \in S : x >= y

(* --algorithm VacBlock {
variables
  next = 1;                                   \* next MVCCID
  active = {};                                \* MVCCIDs that are not complete
  visible = 1;                                \* global oldest visible MVCCID, as the last look computed it
  cnt = 0;                                    \* the counter: records that have a place
  id = [x \in Pos |-> None];                  \* MVCCID of the record at a place
  late = [x \in Pos |-> FALSE];               \* the record names an MVCCID that was given, not that of an active transaction
  whole = {};                                 \* places whose record is copied
  link = [x \in Pos |-> None];                \* what the flush wrote into it
  walked = 0; prev = 0;
  open = FALSE; oldest = 0; newest = 0;       \* entry of the open block, in the log header
  floor = 1;                                  \* lower bound for each record behind the walk
  cand = [g |-> 1, end |-> 0];                \* a newer bound, good for the records behind .end
  given = <<>>;                               \* entries that vacuum got
  flushes = 0;
  over = {};

define {
  RunEnd(z) == MaxOf({x \in 0 .. z : \A y \in 1 .. x : y \in whole})
  EntryIsLow ==      \* no record of this block or of a later one has an MVCCID below the entry, except the late ones
    \A i \in 1 .. Len(given) : \A x \in 1 .. cnt : (BlockOf(x) >= given[i].block /\ ~late[x]) => given[i].oldest <= id[x]
  OpenIsLow == open => \A x \in 1 .. cnt : (BlockOf(x) >= BlockOf(prev) /\ ~late[x]) => oldest <= id[x]
  NeverFalls == \A i \in 1 .. (Len(given) - 1) : given[i].oldest <= given[i + 1].oldest
  NotAboveVisible == \A i \in 1 .. Len(given) : given[i].oldest <= visible
  NewestIsMax == \A i \in 1 .. Len(given) : given[i].newest = MaxOf({id[x] : x \in {y \in 1 .. cnt : BlockOf(y) = given[i].block}})
  EachBlockOnce == \A i \in 1 .. Len(given) : given[i].block = i - 1
  LinkIsExact == \A x \in 1 .. walked : link[x] = x - 1
  GivenIsWhole == \A i \in 1 .. Len(given) : \A y \in Pos : BlockOf(y) = given[i].block => y \in whole /\ link[y] # None
}

fair process (t \in Trans)
  variables n = 0; at = 0; my = None;
{
 t_begin: my := next; active := active \cup {next}; next := next + 1;
 t_loop:
  while (n < Recs) {
   t_place: cnt := cnt + 1; at := cnt; id[cnt] := my;                 \* one fetch_add; the MVCCID was in the record before
   t_copy: whole := whole \cup {at}; n := n + 1 };
 t_end: active := active \ {my};
 \* dead-ok: a cfg without records that name a given MVCCID; VacBlock reaches it
 t_note:
  if (Notify) {
    cnt := cnt + 1; at := cnt; id[cnt] := my; late[cnt] := TRUE;
   \* dead-ok: a cfg without records that name a given MVCCID; VacBlock reaches it
   t_ncopy: whole := whole \cup {at} };
 t_over: over := over \cup {self}
}

fair process (m = 200)                        \* the vacuum master computes the oldest visible MVCCID
{
 m_loop:
  while (over # Trans) { m_look: visible := Min(active \cup {next}) }
}

fair process (f = 100)                        \* one flush at a time: LOG_CS
  variables g = 0; e = 0; c = 0;
{
 f_loop:
  while (flushes < Samples) {
   \* dead-ok: a branch of a mutant
   f_first: if (Mutant = "end_before_bound") { e := cnt } else { g := visible };
   \* dead-ok: a branch of a mutant
   f_second: if (Mutant = "end_before_bound") { g := visible } else { e := cnt };
   \* dead-ok: a branch of a mutant
   f_target:                                  \* the end of the completed run
    c := IF Mutant = "past_hole" THEN e ELSE RunEnd (e);
    if (Mutant = "newest_sample") { floor := g; cand := [g |-> g, end |-> 0] }
    else if (cand.end <= walked) { floor := cand.g; cand := [g |-> g, end |-> e] };
   \* dead-ok: a branch of a mutant
   f_walk:
    while (walked < c) {
      with (x = walked + 1,
            low = IF cand.end < x \/ Mutant = "bound_too_early" THEN cand.g ELSE floor,
            first = (~open \/ BlockOf(prev) # BlockOf(x))) {
        floor := low;
        if (open /\ BlockOf(prev) # BlockOf(x)) {
          given := Append(given, [block |-> BlockOf(prev), oldest |-> oldest, newest |-> newest]) };
        link[x] := prev;
        if (first) { oldest := IF Mutant = "min_of_block" THEN id[x] ELSE low; newest := id[x] }
        else {
          newest := IF Mutant = "newest_is_last" THEN id[x] ELSE MaxOf({newest, id[x]});
          if (Mutant = "min_of_block") { oldest := Min({oldest, id[x]}) } };
        open := TRUE; prev := x; walked := x } };
    flushes := flushes + 1 }
}
} *)
\* BEGIN TRANSLATION
VARIABLES next, active, visible, cnt, id, late, whole, link, walked, prev, 
          open, oldest, newest, floor, cand, given, flushes, over, pc

(* define statement *)
RunEnd(z) == MaxOf({x \in 0 .. z : \A y \in 1 .. x : y \in whole})
EntryIsLow ==
  \A i \in 1 .. Len(given) : \A x \in 1 .. cnt : (BlockOf(x) >= given[i].block /\ ~late[x]) => given[i].oldest <= id[x]
OpenIsLow == open => \A x \in 1 .. cnt : (BlockOf(x) >= BlockOf(prev) /\ ~late[x]) => oldest <= id[x]
NeverFalls == \A i \in 1 .. (Len(given) - 1) : given[i].oldest <= given[i + 1].oldest
NotAboveVisible == \A i \in 1 .. Len(given) : given[i].oldest <= visible
NewestIsMax == \A i \in 1 .. Len(given) : given[i].newest = MaxOf({id[x] : x \in {y \in 1 .. cnt : BlockOf(y) = given[i].block}})
EachBlockOnce == \A i \in 1 .. Len(given) : given[i].block = i - 1
LinkIsExact == \A x \in 1 .. walked : link[x] = x - 1
GivenIsWhole == \A i \in 1 .. Len(given) : \A y \in Pos : BlockOf(y) = given[i].block => y \in whole /\ link[y] # None

VARIABLES n, at, my, g, e, c

vars == << next, active, visible, cnt, id, late, whole, link, walked, prev, 
           open, oldest, newest, floor, cand, given, flushes, over, pc, n, at, 
           my, g, e, c >>

ProcSet == (Trans) \cup {200} \cup {100}

Init == (* Global variables *)
        /\ next = 1
        /\ active = {}
        /\ visible = 1
        /\ cnt = 0
        /\ id = [x \in Pos |-> None]
        /\ late = [x \in Pos |-> FALSE]
        /\ whole = {}
        /\ link = [x \in Pos |-> None]
        /\ walked = 0
        /\ prev = 0
        /\ open = FALSE
        /\ oldest = 0
        /\ newest = 0
        /\ floor = 1
        /\ cand = [g |-> 1, end |-> 0]
        /\ given = <<>>
        /\ flushes = 0
        /\ over = {}
        (* Process t *)
        /\ n = [self \in Trans |-> 0]
        /\ at = [self \in Trans |-> 0]
        /\ my = [self \in Trans |-> None]
        (* Process f *)
        /\ g = 0
        /\ e = 0
        /\ c = 0
        /\ pc = [self \in ProcSet |-> CASE self \in Trans -> "t_begin"
                                        [] self = 200 -> "m_loop"
                                        [] self = 100 -> "f_loop"]

t_begin(self) == /\ pc[self] = "t_begin"
                 /\ my' = [my EXCEPT ![self] = next]
                 /\ active' = (active \cup {next})
                 /\ next' = next + 1
                 /\ pc' = [pc EXCEPT ![self] = "t_loop"]
                 /\ UNCHANGED << visible, cnt, id, late, whole, link, walked, 
                                 prev, open, oldest, newest, floor, cand, 
                                 given, flushes, over, n, at, g, e, c >>

t_loop(self) == /\ pc[self] = "t_loop"
                /\ IF n[self] < Recs
                      THEN /\ pc' = [pc EXCEPT ![self] = "t_place"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "t_end"]
                /\ UNCHANGED << next, active, visible, cnt, id, late, whole, 
                                link, walked, prev, open, oldest, newest, 
                                floor, cand, given, flushes, over, n, at, my, 
                                g, e, c >>

t_place(self) == /\ pc[self] = "t_place"
                 /\ cnt' = cnt + 1
                 /\ at' = [at EXCEPT ![self] = cnt']
                 /\ id' = [id EXCEPT ![cnt'] = my[self]]
                 /\ pc' = [pc EXCEPT ![self] = "t_copy"]
                 /\ UNCHANGED << next, active, visible, late, whole, link, 
                                 walked, prev, open, oldest, newest, floor, 
                                 cand, given, flushes, over, n, my, g, e, c >>

t_copy(self) == /\ pc[self] = "t_copy"
                /\ whole' = (whole \cup {at[self]})
                /\ n' = [n EXCEPT ![self] = n[self] + 1]
                /\ pc' = [pc EXCEPT ![self] = "t_loop"]
                /\ UNCHANGED << next, active, visible, cnt, id, late, link, 
                                walked, prev, open, oldest, newest, floor, 
                                cand, given, flushes, over, at, my, g, e, c >>

t_end(self) == /\ pc[self] = "t_end"
               /\ active' = active \ {my[self]}
               /\ pc' = [pc EXCEPT ![self] = "t_note"]
               /\ UNCHANGED << next, visible, cnt, id, late, whole, link, 
                               walked, prev, open, oldest, newest, floor, cand, 
                               given, flushes, over, n, at, my, g, e, c >>

t_note(self) == /\ pc[self] = "t_note"
                /\ IF Notify
                      THEN /\ cnt' = cnt + 1
                           /\ at' = [at EXCEPT ![self] = cnt']
                           /\ id' = [id EXCEPT ![cnt'] = my[self]]
                           /\ late' = [late EXCEPT ![cnt'] = TRUE]
                           /\ pc' = [pc EXCEPT ![self] = "t_ncopy"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "t_over"]
                           /\ UNCHANGED << cnt, id, late, at >>
                /\ UNCHANGED << next, active, visible, whole, link, walked, 
                                prev, open, oldest, newest, floor, cand, given, 
                                flushes, over, n, my, g, e, c >>

t_ncopy(self) == /\ pc[self] = "t_ncopy"
                 /\ whole' = (whole \cup {at[self]})
                 /\ pc' = [pc EXCEPT ![self] = "t_over"]
                 /\ UNCHANGED << next, active, visible, cnt, id, late, link, 
                                 walked, prev, open, oldest, newest, floor, 
                                 cand, given, flushes, over, n, at, my, g, e, 
                                 c >>

t_over(self) == /\ pc[self] = "t_over"
                /\ over' = (over \cup {self})
                /\ pc' = [pc EXCEPT ![self] = "Done"]
                /\ UNCHANGED << next, active, visible, cnt, id, late, whole, 
                                link, walked, prev, open, oldest, newest, 
                                floor, cand, given, flushes, n, at, my, g, e, 
                                c >>

t(self) == t_begin(self) \/ t_loop(self) \/ t_place(self) \/ t_copy(self)
              \/ t_end(self) \/ t_note(self) \/ t_ncopy(self)
              \/ t_over(self)

m_loop == /\ pc[200] = "m_loop"
          /\ IF over # Trans
                THEN /\ pc' = [pc EXCEPT ![200] = "m_look"]
                ELSE /\ pc' = [pc EXCEPT ![200] = "Done"]
          /\ UNCHANGED << next, active, visible, cnt, id, late, whole, link, 
                          walked, prev, open, oldest, newest, floor, cand, 
                          given, flushes, over, n, at, my, g, e, c >>

m_look == /\ pc[200] = "m_look"
          /\ visible' = Min(active \cup {next})
          /\ pc' = [pc EXCEPT ![200] = "m_loop"]
          /\ UNCHANGED << next, active, cnt, id, late, whole, link, walked, 
                          prev, open, oldest, newest, floor, cand, given, 
                          flushes, over, n, at, my, g, e, c >>

m == m_loop \/ m_look

f_loop == /\ pc[100] = "f_loop"
          /\ IF flushes < Samples
                THEN /\ pc' = [pc EXCEPT ![100] = "f_first"]
                ELSE /\ pc' = [pc EXCEPT ![100] = "Done"]
          /\ UNCHANGED << next, active, visible, cnt, id, late, whole, link, 
                          walked, prev, open, oldest, newest, floor, cand, 
                          given, flushes, over, n, at, my, g, e, c >>

f_first == /\ pc[100] = "f_first"
           /\ IF Mutant = "end_before_bound"
                 THEN /\ e' = cnt
                      /\ g' = g
                 ELSE /\ g' = visible
                      /\ e' = e
           /\ pc' = [pc EXCEPT ![100] = "f_second"]
           /\ UNCHANGED << next, active, visible, cnt, id, late, whole, link, 
                           walked, prev, open, oldest, newest, floor, cand, 
                           given, flushes, over, n, at, my, c >>

f_second == /\ pc[100] = "f_second"
            /\ IF Mutant = "end_before_bound"
                  THEN /\ g' = visible
                       /\ e' = e
                  ELSE /\ e' = cnt
                       /\ g' = g
            /\ pc' = [pc EXCEPT ![100] = "f_target"]
            /\ UNCHANGED << next, active, visible, cnt, id, late, whole, link, 
                            walked, prev, open, oldest, newest, floor, cand, 
                            given, flushes, over, n, at, my, c >>

f_target == /\ pc[100] = "f_target"
            /\ c' = (IF Mutant = "past_hole" THEN e ELSE RunEnd (e))
            /\ IF Mutant = "newest_sample"
                  THEN /\ floor' = g
                       /\ cand' = [g |-> g, end |-> 0]
                  ELSE /\ IF cand.end <= walked
                             THEN /\ floor' = cand.g
                                  /\ cand' = [g |-> g, end |-> e]
                             ELSE /\ TRUE
                                  /\ UNCHANGED << floor, cand >>
            /\ pc' = [pc EXCEPT ![100] = "f_walk"]
            /\ UNCHANGED << next, active, visible, cnt, id, late, whole, link, 
                            walked, prev, open, oldest, newest, given, flushes, 
                            over, n, at, my, g, e >>

f_walk == /\ pc[100] = "f_walk"
          /\ IF walked < c
                THEN /\ LET x == walked + 1 IN
                          LET low == IF cand.end < x \/ Mutant = "bound_too_early" THEN cand.g ELSE floor IN
                            LET first == (~open \/ BlockOf(prev) # BlockOf(x)) IN
                              /\ floor' = low
                              /\ IF open /\ BlockOf(prev) # BlockOf(x)
                                    THEN /\ given' = Append(given, [block |-> BlockOf(prev), oldest |-> oldest, newest |-> newest])
                                    ELSE /\ TRUE
                                         /\ given' = given
                              /\ link' = [link EXCEPT ![x] = prev]
                              /\ IF first
                                    THEN /\ oldest' = (IF Mutant = "min_of_block" THEN id[x] ELSE low)
                                         /\ newest' = id[x]
                                    ELSE /\ newest' = (IF Mutant = "newest_is_last" THEN id[x] ELSE MaxOf({newest, id[x]}))
                                         /\ IF Mutant = "min_of_block"
                                               THEN /\ oldest' = Min({oldest, id[x]})
                                               ELSE /\ TRUE
                                                    /\ UNCHANGED oldest
                              /\ open' = TRUE
                              /\ prev' = x
                              /\ walked' = x
                     /\ pc' = [pc EXCEPT ![100] = "f_walk"]
                     /\ UNCHANGED flushes
                ELSE /\ flushes' = flushes + 1
                     /\ pc' = [pc EXCEPT ![100] = "f_loop"]
                     /\ UNCHANGED << link, walked, prev, open, oldest, newest, 
                                     floor, given >>
          /\ UNCHANGED << next, active, visible, cnt, id, late, whole, cand, 
                          over, n, at, my, g, e, c >>

f == f_loop \/ f_first \/ f_second \/ f_target \/ f_walk

(* Allow infinite stuttering to prevent deadlock on termination. *)
Terminating == /\ \A self \in ProcSet: pc[self] = "Done"
               /\ UNCHANGED vars

Next == m \/ f
           \/ (\E self \in Trans: t(self))
           \/ Terminating

Spec == /\ Init /\ [][Next]_vars
        /\ \A self \in Trans : WF_vars(t(self))
        /\ WF_vars(m)
        /\ WF_vars(f)

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION

\* the bound follows the MVCCIDs, it is not the first one for ever
NotMoved == \A i \in 1 .. Len(given) : given[i].oldest = 1
NotHole == ~(\E x \in whole : x > walked + 1 /\ (walked + 1) \notin whole /\ walked + 1 <= cnt /\ flushes > 0)
NotKept == ~(cand.end > walked /\ flushes > 1)
=============================================================================
