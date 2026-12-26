------------------------------- MODULE LogAdd -------------------------------
(* A log record gets its place by one atomic addition to a byte counter. The place is taken before the space is sure and
   before the thread knows that the layout fits; the flush links the records in address order before it writes them.
   Positions are units of the log; a page has U of them, the buffer N pages. The first two units of a record (its header and
   its data header) may not be cut by the end of a page: such a record starts with its header and goes on at the next page.
   A crash can happen in every state: DiskRecoverable is an invariant of the disk alone. *)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS U, N,          \* units of a page, pages of the buffer
          Writers,       \* threads that write one record each
          RecLen(_),        \* units of the record of a thread, without a gap
          Checkpoint,    \* TRUE: a thread with LOG_CS closes the counter, reads all transactions and writes one record
          Reader,        \* TRUE: a thread reads the record of another one; with LOG_CS if ReaderCs
          ReaderCs,
          Fails,         \* so many times a flush can go away without having done anything
          Max,           \* units of the log
          Mutant

None == -1
Old == [o |-> -2, k |-> "old", b |-> -1]
Eof == [o |-> -3, k |-> "eof", b |-> -1]
CK == 100  FD == 101  RD == 102
Ckpts == IF Checkpoint THEN {CK} ELSE {}
Readers == IF Reader THEN {RD} ELSE {}
Threads == Writers \cup Ckpts
Units == 0 .. (U - 1)
Slots == 0 .. (N - 1)
Pos == 0 .. Max
PageOf(x) == x \div U
SlotOf(p) == p % N
MinOf(S) == CHOOSE x \in S : \A y \in S : x <= y
MaxOf(S) == CHOOSE x \in S : \A y \in S : x >= y
Cut(a, n) == n >= 2 /\ a % U = U - 1                       \* the end of a page would cut the two headers
Slack == 2                                                 \* the largest gap and an empty record behind it
HasSpace(x, sp) == PageOf(x) <= PageOf(sp) + N - 1

(* --algorithm LogAdd {
variables
  ctr = [closed |-> FALSE, v |-> 0];          \* the counter. What is added while it is closed is lost
  gpos = None;                                \* the true end of the log while the counter is closed
  line = [t \in Threads |-> None];            \* each record of the thread that is not whole starts at or behind it
  buf = [s \in Slots |-> [u \in Units |-> Old]];
  tag = [s \in Slots |-> None];
  plan = [x \in Pos |-> Old];                 \* ghost: what has to be at a position; k is "head" where a record starts
  disk = [x \in Pos |-> IF x = 0 THEN Eof ELSE Old];
  nxio = 0;                                   \* the log is durable below it
  walked = 0; prev = None;                    \* the walk of the flush: its place and the record before it
  cs = None;
  mine = [t \in Threads |-> None];            \* the address in the transaction (tail_lsa)
  start = [t \in Threads |-> None];           \* ghost: place of the record
  stop = [t \in Threads |-> None];
  finished = {};
  acked = {};
  missed = FALSE;                             \* the checkpoint did not see a record that is before its own
  badWrite = FALSE; badRead = FALSE;
  fails = 0;

define {
  End == IF ctr.closed THEN gpos ELSE ctr.v
  Heads == {x \in Pos : plan[x].k = "head"}
  Taken == MaxOf({0} \cup {x + 1 : x \in {y \in Pos : plan[y] # Old}})
  EofAt == {x \in Pos : disk[x] = Eof}
  Before(x) == IF \E y \in Heads : y < x THEN MaxOf({y \in Heads : y < x}) ELSE None
  DiskRecoverable ==
    /\ EofAt # {}
    /\ LET e == MinOf(EofAt) IN
       /\ \A x \in Pos : x < e => disk[x].o = plan[x].o /\ disk[x].k = plan[x].k /\ plan[x] # Old
       /\ \A x \in Pos : (x < e /\ plan[x].k = "head") => disk[x].b = Before(x)
       /\ e \in Heads \cup {Taken}
       /\ \A t \in acked : stop[t] <= e
  DurableIsDurable == nxio <= MinOf(EofAt)
  NoBadWrite == ~badWrite
  NoBadRead == ~badRead
  CheckpointSeesAll == ~missed
  PlacesAreApart == \A t, o \in Threads : (t # o /\ start[t] # None /\ start[o] # None) => (stop[t] <= start[o] \/ stop[o] <= start[t])
}

\* the caller has LOG_CS
procedure flush ()
  variables e = 0; c = 0; todo = {}; pg = 0;
{
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 f_sample:                                    \* the end first, then the lines
  if (fails < Fails) { either { fails := fails + 1; return } or { skip } };
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 f_end: await ~ctr.closed \/ gpos # None;
  e := IF Mutant = "lines_first" THEN Max ELSE End; todo := Threads;
 f_scan:
  while (todo # {}) {
    with (t \in todo) {
      if (line[t] # None) { e := MinOf({e, line[t]}) };
      todo := todo \ {t} } };
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 f_plan:
  c := IF Mutant = "past_hole" THEN End ELSE IF Mutant = "lines_first" THEN MinOf({e, End}) ELSE e;
 f_ask: if (c <= nxio) { return };
 f_walk:                                      \* fill the back link of each new record
  while (walked < c) {
    if (buf[SlotOf(PageOf(walked))][walked % U].k = "head") {
      buf[SlotOf(PageOf(walked))][walked % U].b := prev;
      prev := walked };
    walked := walked + 1 };
  pg := PageOf(nxio) + 1;
 f_rest:
  while (pg <= PageOf(c)) {
    disk := [x \in Pos |-> IF PageOf(x) # pg THEN disk[x] ELSE IF x < c THEN buf[SlotOf(pg)][x % U] ELSE IF x = c THEN Eof ELSE Old];
    badWrite := badWrite \/ (pg * U < c /\ tag[SlotOf(pg)] # pg);
    pg := pg + 1 };
 f_first:                                     \* the page that has the end of the log on disk goes last
  with (p = PageOf(nxio)) {
    badWrite := badWrite \/ (p * U < c /\ tag[SlotOf(p)] # p);
    disk := [x \in Pos |-> IF PageOf(x) # p THEN disk[x] ELSE IF x < c THEN buf[SlotOf(p)][x % U] ELSE IF x = c THEN Eof ELSE Old] };
 f_done:
  nxio := c;
  return
}

procedure append ()
  variables first = None; last = 0; from = 0; at = 0; to = 0; try = 1; real = FALSE; again = FALSE;
{
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 a_bound:                                     \* a lower bound: a record boundary that this thread has seen
  if (Mutant # "no_bound") { line[self] := last };
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 a_add:                                       \* fetch_add
  with (n = IF try = 1 \/ Mutant = "retry_same" THEN RecLen(self) ELSE RecLen(self) + Slack, a = IF self = CK THEN gpos ELSE ctr.v) {
    if (ctr.closed /\ self # CK) { again := TRUE; goto a_closed }
    else {
      if (self = CK) { gpos := a + n } else { ctr.v := a + n };
      from := a;
      if (first = None) { first := a; at := a };
      to := a + n; last := a + n;
      if ((try = 1 \/ Mutant = "retry_same") /\ Cut(a, RecLen(self))) {   \* the whole place becomes an empty record
        plan := [x \in Pos |-> IF x < a \/ x >= a + n THEN plan[x] ELSE [o |-> self, k |-> IF x = a THEN "head" ELSE "empty", b |-> None]] }
      else {
        with (r = IF Cut(a, RecLen(self)) THEN RecLen(self) + 1 ELSE RecLen(self)) {               \* the rest of a second try is an empty record
          plan := [x \in Pos |-> IF x < a \/ x >= a + n THEN plan[x]
                                 ELSE [o |-> self, k |-> IF x = a \/ x = a + r THEN "head" ELSE IF x > a + r THEN "empty" ELSE "data", b |-> None]];
          start[self] := a || stop[self] := a + r };
        real := TRUE } } };
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 a_exact:
  line[self] := first;
  if (~real) { try := try + 1; goto a_add };
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 a_own:                                       \* the fields of the transaction
  if (real) { if (Mutant # "own_late") { mine[self] := start[self] } };
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 a_slot:                                      \* the thread that owns the first unit of a page waits for its slot and takes it
  while (at < to) {
    if (at % U = 0 /\ (HasSpace(at, nxio) \/ Mutant = "no_space_check")) { tag[SlotOf(PageOf(at))] := PageOf(at) }
    else if (at % U # 0 /\ (tag[SlotOf(PageOf(at))] = PageOf(at) \/ Mutant = "no_tag_wait")) { skip }
    else if (self = CK /\ Mutant # "cs_waits") { call flush (); goto a_slot }
    else { await FALSE };
   a_unit:
    buf[SlotOf(PageOf(at))][at % U] := plan[at];
    at := at + 1;
   \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
   a_next:                                    \* a record is whole: the flush may have it before the thread waits for the next one
    if (at < to /\ plan[at].k = "head" /\ Mutant # "line_stays") { line[self] := at } };
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 a_done:
  line[self] := None;
  first := None;
  if (again) { again := FALSE; goto a_wait };
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 a_late:
  if (Mutant = "own_late") { mine[self] := start[self] };
 a_ret:
  finished := finished \cup {self};
  return;
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 a_closed:                                    \* no place. Empty records that it has already must become whole first
  if (first # None /\ Mutant # "drop_empty") { line[self] := first; goto a_slot }
  else { line[self] := None; first := None; again := FALSE };
 \* dead-ok: a branch of a mutant, of a thread with LOG_CS or of a closed gate; LogAdd.ckpt and LogAdd.reader reach the last two
 a_wait:
  await ~ctr.closed; goto a_bound
}

fair process (w \in Writers)
{
 w_append: call append ();
 w_commit: await nxio >= stop[self]; acked := acked \cup {self}
}

fair process (k \in Ckpts)
  variables see = {}; low = 0;
{
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_cs: await cs = None; cs := self;
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_close: gpos := ctr.v || ctr := [closed |-> TRUE, v |-> 0];      \* an exchange, then the store of the end; nobody uses gpos between them
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_wait: see := Threads \ {self}; low := gpos;
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_scan:                                      \* until every line is empty; it flushes meanwhile
  while (see # {}) {
    with (t \in see) { if (line[t] # None /\ Mutant # "chkpt_no_wait") { low := None }; see := see \ {t} } };
  if (low = None) { call flush (); goto k_wait };
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_read: missed := \E t \in Writers : start[t] # None /\ mine[t] = None;
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_append: call append ();
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_open: ctr := [closed |-> FALSE, v |-> gpos] || gpos := None;
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_flush: call flush ();
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_out: if (nxio < stop[self]) { goto k_flush };
 \* dead-ok: a cfg without a checkpoint; LogAdd.ckpt reaches it
 k_exit: cs := None
}

fair process (d = FD)
{
 d_loop:
  while (~(finished = Threads /\ nxio = End)) {
   d_cs: await cs = None; cs := FD;
   d_flush: call flush ();
   d_out: cs := None }
}

fair process (r \in Readers)
  variables who = None; todoR = {}; eR = 0; seen = Old;
{
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_pick: either { with (t \in {x \in Writers : mine[x] # None}) { who := t } } or { goto r_end };
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_cs: if (ReaderCs) { await cs = None; cs := RD };
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_line:                                      \* only the record that it wants has to be whole: each line, one after the other
  todoR := Threads;
  eR := Max;
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_scan:
  while (todoR # {}) { with (t \in todoR) { if (line[t] # None) { eR := MinOf({eR, line[t]}) }; todoR := todoR \ {t} } };
  if (eR <= start[who] /\ Mutant # "reader_no_wait") {
    if (ReaderCs /\ Mutant # "reader_cs_waits") { call flush () };
   \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
   r_more: goto r_line };
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_tag: if (tag[SlotOf(PageOf(start[who]))] # PageOf(start[who])) { goto r_disk };
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_read: seen := buf[SlotOf(PageOf(start[who]))][start[who] % U];
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_again:
  if (tag[SlotOf(PageOf(start[who]))] # PageOf(start[who])) { goto r_disk }
  else { badRead := badRead \/ seen.o # who \/ seen.k # "head"; goto r_leave };
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_disk: badRead := badRead \/ disk[start[who]].o # who;
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_leave: if (ReaderCs) { cs := None };
 \* dead-ok: a cfg without a reader; LogAdd.reader reaches it
 r_end: skip
}
} *)
\* BEGIN TRANSLATION
VARIABLES ctr, gpos, line, buf, tag, plan, disk, nxio, walked, prev, cs, mine, 
          start, stop, finished, acked, missed, badWrite, badRead, fails, pc, 
          stack

(* define statement *)
End == IF ctr.closed THEN gpos ELSE ctr.v
Heads == {x \in Pos : plan[x].k = "head"}
Taken == MaxOf({0} \cup {x + 1 : x \in {y \in Pos : plan[y] # Old}})
EofAt == {x \in Pos : disk[x] = Eof}
Before(x) == IF \E y \in Heads : y < x THEN MaxOf({y \in Heads : y < x}) ELSE None
DiskRecoverable ==
  /\ EofAt # {}
  /\ LET e == MinOf(EofAt) IN
     /\ \A x \in Pos : x < e => disk[x].o = plan[x].o /\ disk[x].k = plan[x].k /\ plan[x] # Old
     /\ \A x \in Pos : (x < e /\ plan[x].k = "head") => disk[x].b = Before(x)
     /\ e \in Heads \cup {Taken}
     /\ \A t \in acked : stop[t] <= e
DurableIsDurable == nxio <= MinOf(EofAt)
NoBadWrite == ~badWrite
NoBadRead == ~badRead
CheckpointSeesAll == ~missed
PlacesAreApart == \A t, o \in Threads : (t # o /\ start[t] # None /\ start[o] # None) => (stop[t] <= start[o] \/ stop[o] <= start[t])

VARIABLES e, c, todo, pg, first, last, from, at, to, try, real, again, see, 
          low, who, todoR, eR, seen

vars == << ctr, gpos, line, buf, tag, plan, disk, nxio, walked, prev, cs, 
           mine, start, stop, finished, acked, missed, badWrite, badRead, 
           fails, pc, stack, e, c, todo, pg, first, last, from, at, to, try, 
           real, again, see, low, who, todoR, eR, seen >>

ProcSet == (Writers) \cup (Ckpts) \cup {FD} \cup (Readers)

Init == (* Global variables *)
        /\ ctr = [closed |-> FALSE, v |-> 0]
        /\ gpos = None
        /\ line = [t \in Threads |-> None]
        /\ buf = [s \in Slots |-> [u \in Units |-> Old]]
        /\ tag = [s \in Slots |-> None]
        /\ plan = [x \in Pos |-> Old]
        /\ disk = [x \in Pos |-> IF x = 0 THEN Eof ELSE Old]
        /\ nxio = 0
        /\ walked = 0
        /\ prev = None
        /\ cs = None
        /\ mine = [t \in Threads |-> None]
        /\ start = [t \in Threads |-> None]
        /\ stop = [t \in Threads |-> None]
        /\ finished = {}
        /\ acked = {}
        /\ missed = FALSE
        /\ badWrite = FALSE
        /\ badRead = FALSE
        /\ fails = 0
        (* Procedure flush *)
        /\ e = [ self \in ProcSet |-> 0]
        /\ c = [ self \in ProcSet |-> 0]
        /\ todo = [ self \in ProcSet |-> {}]
        /\ pg = [ self \in ProcSet |-> 0]
        (* Procedure append *)
        /\ first = [ self \in ProcSet |-> None]
        /\ last = [ self \in ProcSet |-> 0]
        /\ from = [ self \in ProcSet |-> 0]
        /\ at = [ self \in ProcSet |-> 0]
        /\ to = [ self \in ProcSet |-> 0]
        /\ try = [ self \in ProcSet |-> 1]
        /\ real = [ self \in ProcSet |-> FALSE]
        /\ again = [ self \in ProcSet |-> FALSE]
        (* Process k *)
        /\ see = [self \in Ckpts |-> {}]
        /\ low = [self \in Ckpts |-> 0]
        (* Process r *)
        /\ who = [self \in Readers |-> None]
        /\ todoR = [self \in Readers |-> {}]
        /\ eR = [self \in Readers |-> 0]
        /\ seen = [self \in Readers |-> Old]
        /\ stack = [self \in ProcSet |-> << >>]
        /\ pc = [self \in ProcSet |-> CASE self \in Writers -> "w_append"
                                        [] self \in Ckpts -> "k_cs"
                                        [] self = FD -> "d_loop"
                                        [] self \in Readers -> "r_pick"]

f_sample(self) == /\ pc[self] = "f_sample"
                  /\ IF fails < Fails
                        THEN /\ \/ /\ fails' = fails + 1
                                   /\ pc' = [pc EXCEPT ![self] = Head(stack[self]).pc]
                                   /\ e' = [e EXCEPT ![self] = Head(stack[self]).e]
                                   /\ c' = [c EXCEPT ![self] = Head(stack[self]).c]
                                   /\ todo' = [todo EXCEPT ![self] = Head(stack[self]).todo]
                                   /\ pg' = [pg EXCEPT ![self] = Head(stack[self]).pg]
                                   /\ stack' = [stack EXCEPT ![self] = Tail(stack[self])]
                                \/ /\ TRUE
                                   /\ pc' = [pc EXCEPT ![self] = "f_end"]
                                   /\ UNCHANGED <<fails, stack, e, c, todo, pg>>
                        ELSE /\ pc' = [pc EXCEPT ![self] = "f_end"]
                             /\ UNCHANGED << fails, stack, e, c, todo, pg >>
                  /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                  walked, prev, cs, mine, start, stop, 
                                  finished, acked, missed, badWrite, badRead, 
                                  first, last, from, at, to, try, real, again, 
                                  see, low, who, todoR, eR, seen >>

f_end(self) == /\ pc[self] = "f_end"
               /\ ~ctr.closed \/ gpos # None
               /\ e' = [e EXCEPT ![self] = IF Mutant = "lines_first" THEN Max ELSE End]
               /\ todo' = [todo EXCEPT ![self] = Threads]
               /\ pc' = [pc EXCEPT ![self] = "f_scan"]
               /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                               walked, prev, cs, mine, start, stop, finished, 
                               acked, missed, badWrite, badRead, fails, stack, 
                               c, pg, first, last, from, at, to, try, real, 
                               again, see, low, who, todoR, eR, seen >>

f_scan(self) == /\ pc[self] = "f_scan"
                /\ IF todo[self] # {}
                      THEN /\ \E t \in todo[self]:
                                /\ IF line[t] # None
                                      THEN /\ e' = [e EXCEPT ![self] = MinOf({e[self], line[t]})]
                                      ELSE /\ TRUE
                                           /\ e' = e
                                /\ todo' = [todo EXCEPT ![self] = todo[self] \ {t}]
                           /\ pc' = [pc EXCEPT ![self] = "f_scan"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "f_plan"]
                           /\ UNCHANGED << e, todo >>
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, stack, 
                                c, pg, first, last, from, at, to, try, real, 
                                again, see, low, who, todoR, eR, seen >>

f_plan(self) == /\ pc[self] = "f_plan"
                /\ c' = [c EXCEPT ![self] = IF Mutant = "past_hole" THEN End ELSE IF Mutant = "lines_first" THEN MinOf({e[self], End}) ELSE e[self]]
                /\ pc' = [pc EXCEPT ![self] = "f_ask"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, stack, 
                                e, todo, pg, first, last, from, at, to, try, 
                                real, again, see, low, who, todoR, eR, seen >>

f_ask(self) == /\ pc[self] = "f_ask"
               /\ IF c[self] <= nxio
                     THEN /\ pc' = [pc EXCEPT ![self] = Head(stack[self]).pc]
                          /\ e' = [e EXCEPT ![self] = Head(stack[self]).e]
                          /\ c' = [c EXCEPT ![self] = Head(stack[self]).c]
                          /\ todo' = [todo EXCEPT ![self] = Head(stack[self]).todo]
                          /\ pg' = [pg EXCEPT ![self] = Head(stack[self]).pg]
                          /\ stack' = [stack EXCEPT ![self] = Tail(stack[self])]
                     ELSE /\ pc' = [pc EXCEPT ![self] = "f_walk"]
                          /\ UNCHANGED << stack, e, c, todo, pg >>
               /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                               walked, prev, cs, mine, start, stop, finished, 
                               acked, missed, badWrite, badRead, fails, first, 
                               last, from, at, to, try, real, again, see, low, 
                               who, todoR, eR, seen >>

f_walk(self) == /\ pc[self] = "f_walk"
                /\ IF walked < c[self]
                      THEN /\ IF buf[SlotOf(PageOf(walked))][walked % U].k = "head"
                                 THEN /\ buf' = [buf EXCEPT ![SlotOf(PageOf(walked))][walked % U].b = prev]
                                      /\ prev' = walked
                                 ELSE /\ TRUE
                                      /\ UNCHANGED << buf, prev >>
                           /\ walked' = walked + 1
                           /\ pc' = [pc EXCEPT ![self] = "f_walk"]
                           /\ pg' = pg
                      ELSE /\ pg' = [pg EXCEPT ![self] = PageOf(nxio) + 1]
                           /\ pc' = [pc EXCEPT ![self] = "f_rest"]
                           /\ UNCHANGED << buf, walked, prev >>
                /\ UNCHANGED << ctr, gpos, line, tag, plan, disk, nxio, cs, 
                                mine, start, stop, finished, acked, missed, 
                                badWrite, badRead, fails, stack, e, c, todo, 
                                first, last, from, at, to, try, real, again, 
                                see, low, who, todoR, eR, seen >>

f_rest(self) == /\ pc[self] = "f_rest"
                /\ IF pg[self] <= PageOf(c[self])
                      THEN /\ disk' = [x \in Pos |-> IF PageOf(x) # pg[self] THEN disk[x] ELSE IF x < c[self] THEN buf[SlotOf(pg[self])][x % U] ELSE IF x = c[self] THEN Eof ELSE Old]
                           /\ badWrite' = (badWrite \/ (pg[self] * U < c[self] /\ tag[SlotOf(pg[self])] # pg[self]))
                           /\ pg' = [pg EXCEPT ![self] = pg[self] + 1]
                           /\ pc' = [pc EXCEPT ![self] = "f_rest"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "f_first"]
                           /\ UNCHANGED << disk, badWrite, pg >>
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, nxio, walked, 
                                prev, cs, mine, start, stop, finished, acked, 
                                missed, badRead, fails, stack, e, c, todo, 
                                first, last, from, at, to, try, real, again, 
                                see, low, who, todoR, eR, seen >>

f_first(self) == /\ pc[self] = "f_first"
                 /\ LET p == PageOf(nxio) IN
                      /\ badWrite' = (badWrite \/ (p * U < c[self] /\ tag[SlotOf(p)] # p))
                      /\ disk' = [x \in Pos |-> IF PageOf(x) # p THEN disk[x] ELSE IF x < c[self] THEN buf[SlotOf(p)][x % U] ELSE IF x = c[self] THEN Eof ELSE Old]
                 /\ pc' = [pc EXCEPT ![self] = "f_done"]
                 /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, nxio, walked, 
                                 prev, cs, mine, start, stop, finished, acked, 
                                 missed, badRead, fails, stack, e, c, todo, pg, 
                                 first, last, from, at, to, try, real, again, 
                                 see, low, who, todoR, eR, seen >>

f_done(self) == /\ pc[self] = "f_done"
                /\ nxio' = c[self]
                /\ pc' = [pc EXCEPT ![self] = Head(stack[self]).pc]
                /\ e' = [e EXCEPT ![self] = Head(stack[self]).e]
                /\ c' = [c EXCEPT ![self] = Head(stack[self]).c]
                /\ todo' = [todo EXCEPT ![self] = Head(stack[self]).todo]
                /\ pg' = [pg EXCEPT ![self] = Head(stack[self]).pg]
                /\ stack' = [stack EXCEPT ![self] = Tail(stack[self])]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, walked, 
                                prev, cs, mine, start, stop, finished, acked, 
                                missed, badWrite, badRead, fails, first, last, 
                                from, at, to, try, real, again, see, low, who, 
                                todoR, eR, seen >>

flush(self) == f_sample(self) \/ f_end(self) \/ f_scan(self)
                  \/ f_plan(self) \/ f_ask(self) \/ f_walk(self)
                  \/ f_rest(self) \/ f_first(self) \/ f_done(self)

a_bound(self) == /\ pc[self] = "a_bound"
                 /\ IF Mutant # "no_bound"
                       THEN /\ line' = [line EXCEPT ![self] = last[self]]
                       ELSE /\ TRUE
                            /\ line' = line
                 /\ pc' = [pc EXCEPT ![self] = "a_add"]
                 /\ UNCHANGED << ctr, gpos, buf, tag, plan, disk, nxio, walked, 
                                 prev, cs, mine, start, stop, finished, acked, 
                                 missed, badWrite, badRead, fails, stack, e, c, 
                                 todo, pg, first, last, from, at, to, try, 
                                 real, again, see, low, who, todoR, eR, seen >>

a_add(self) == /\ pc[self] = "a_add"
               /\ LET n == IF try[self] = 1 \/ Mutant = "retry_same" THEN RecLen(self) ELSE RecLen(self) + Slack IN
                    LET a == IF self = CK THEN gpos ELSE ctr.v IN
                      IF ctr.closed /\ self # CK
                         THEN /\ again' = [again EXCEPT ![self] = TRUE]
                              /\ pc' = [pc EXCEPT ![self] = "a_closed"]
                              /\ UNCHANGED << ctr, gpos, plan, start, stop, 
                                              first, last, from, at, to, real >>
                         ELSE /\ IF self = CK
                                    THEN /\ gpos' = a + n
                                         /\ ctr' = ctr
                                    ELSE /\ ctr' = [ctr EXCEPT !.v = a + n]
                                         /\ gpos' = gpos
                              /\ from' = [from EXCEPT ![self] = a]
                              /\ IF first[self] = None
                                    THEN /\ first' = [first EXCEPT ![self] = a]
                                         /\ at' = [at EXCEPT ![self] = a]
                                    ELSE /\ TRUE
                                         /\ UNCHANGED << first, at >>
                              /\ to' = [to EXCEPT ![self] = a + n]
                              /\ last' = [last EXCEPT ![self] = a + n]
                              /\ IF (try[self] = 1 \/ Mutant = "retry_same") /\ Cut(a, RecLen(self))
                                    THEN /\ plan' = [x \in Pos |-> IF x < a \/ x >= a + n THEN plan[x] ELSE [o |-> self, k |-> IF x = a THEN "head" ELSE "empty", b |-> None]]
                                         /\ UNCHANGED << start, stop, real >>
                                    ELSE /\ LET r == IF Cut(a, RecLen(self)) THEN RecLen(self) + 1 ELSE RecLen(self) IN
                                              /\ plan' = [x \in Pos |-> IF x < a \/ x >= a + n THEN plan[x]
                                                                        ELSE [o |-> self, k |-> IF x = a \/ x = a + r THEN "head" ELSE IF x > a + r THEN "empty" ELSE "data", b |-> None]]
                                              /\ /\ start' = [start EXCEPT ![self] = a]
                                                 /\ stop' = [stop EXCEPT ![self] = a + r]
                                         /\ real' = [real EXCEPT ![self] = TRUE]
                              /\ pc' = [pc EXCEPT ![self] = "a_exact"]
                              /\ again' = again
               /\ UNCHANGED << line, buf, tag, disk, nxio, walked, prev, cs, 
                               mine, finished, acked, missed, badWrite, 
                               badRead, fails, stack, e, c, todo, pg, try, see, 
                               low, who, todoR, eR, seen >>

a_exact(self) == /\ pc[self] = "a_exact"
                 /\ line' = [line EXCEPT ![self] = first[self]]
                 /\ IF ~real[self]
                       THEN /\ try' = [try EXCEPT ![self] = try[self] + 1]
                            /\ pc' = [pc EXCEPT ![self] = "a_add"]
                       ELSE /\ pc' = [pc EXCEPT ![self] = "a_own"]
                            /\ try' = try
                 /\ UNCHANGED << ctr, gpos, buf, tag, plan, disk, nxio, walked, 
                                 prev, cs, mine, start, stop, finished, acked, 
                                 missed, badWrite, badRead, fails, stack, e, c, 
                                 todo, pg, first, last, from, at, to, real, 
                                 again, see, low, who, todoR, eR, seen >>

a_own(self) == /\ pc[self] = "a_own"
               /\ IF real[self]
                     THEN /\ IF Mutant # "own_late"
                                THEN /\ mine' = [mine EXCEPT ![self] = start[self]]
                                ELSE /\ TRUE
                                     /\ mine' = mine
                     ELSE /\ TRUE
                          /\ mine' = mine
               /\ pc' = [pc EXCEPT ![self] = "a_slot"]
               /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                               walked, prev, cs, start, stop, finished, acked, 
                               missed, badWrite, badRead, fails, stack, e, c, 
                               todo, pg, first, last, from, at, to, try, real, 
                               again, see, low, who, todoR, eR, seen >>

a_slot(self) == /\ pc[self] = "a_slot"
                /\ IF at[self] < to[self]
                      THEN /\ IF at[self] % U = 0 /\ (HasSpace(at[self], nxio) \/ Mutant = "no_space_check")
                                 THEN /\ tag' = [tag EXCEPT ![SlotOf(PageOf(at[self]))] = PageOf(at[self])]
                                      /\ pc' = [pc EXCEPT ![self] = "a_unit"]
                                      /\ UNCHANGED << stack, e, c, todo, pg >>
                                 ELSE /\ IF at[self] % U # 0 /\ (tag[SlotOf(PageOf(at[self]))] = PageOf(at[self]) \/ Mutant = "no_tag_wait")
                                            THEN /\ TRUE
                                                 /\ pc' = [pc EXCEPT ![self] = "a_unit"]
                                                 /\ UNCHANGED << stack, e, c, 
                                                                 todo, pg >>
                                            ELSE /\ IF self = CK /\ Mutant # "cs_waits"
                                                       THEN /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "flush",
                                                                                                     pc        |->  "a_slot",
                                                                                                     e         |->  e[self],
                                                                                                     c         |->  c[self],
                                                                                                     todo      |->  todo[self],
                                                                                                     pg        |->  pg[self] ] >>
                                                                                                 \o stack[self]]
                                                            /\ e' = [e EXCEPT ![self] = 0]
                                                            /\ c' = [c EXCEPT ![self] = 0]
                                                            /\ todo' = [todo EXCEPT ![self] = {}]
                                                            /\ pg' = [pg EXCEPT ![self] = 0]
                                                            /\ pc' = [pc EXCEPT ![self] = "f_sample"]
                                                       ELSE /\ FALSE
                                                            /\ pc' = [pc EXCEPT ![self] = "a_unit"]
                                                            /\ UNCHANGED << stack, 
                                                                            e, 
                                                                            c, 
                                                                            todo, 
                                                                            pg >>
                                      /\ tag' = tag
                      ELSE /\ pc' = [pc EXCEPT ![self] = "a_done"]
                           /\ UNCHANGED << tag, stack, e, c, todo, pg >>
                /\ UNCHANGED << ctr, gpos, line, buf, plan, disk, nxio, walked, 
                                prev, cs, mine, start, stop, finished, acked, 
                                missed, badWrite, badRead, fails, first, last, 
                                from, at, to, try, real, again, see, low, who, 
                                todoR, eR, seen >>

a_unit(self) == /\ pc[self] = "a_unit"
                /\ buf' = [buf EXCEPT ![SlotOf(PageOf(at[self]))][at[self] % U] = plan[at[self]]]
                /\ at' = [at EXCEPT ![self] = at[self] + 1]
                /\ pc' = [pc EXCEPT ![self] = "a_next"]
                /\ UNCHANGED << ctr, gpos, line, tag, plan, disk, nxio, walked, 
                                prev, cs, mine, start, stop, finished, acked, 
                                missed, badWrite, badRead, fails, stack, e, c, 
                                todo, pg, first, last, from, to, try, real, 
                                again, see, low, who, todoR, eR, seen >>

a_next(self) == /\ pc[self] = "a_next"
                /\ IF at[self] < to[self] /\ plan[at[self]].k = "head" /\ Mutant # "line_stays"
                      THEN /\ line' = [line EXCEPT ![self] = at[self]]
                      ELSE /\ TRUE
                           /\ line' = line
                /\ pc' = [pc EXCEPT ![self] = "a_slot"]
                /\ UNCHANGED << ctr, gpos, buf, tag, plan, disk, nxio, walked, 
                                prev, cs, mine, start, stop, finished, acked, 
                                missed, badWrite, badRead, fails, stack, e, c, 
                                todo, pg, first, last, from, at, to, try, real, 
                                again, see, low, who, todoR, eR, seen >>

a_done(self) == /\ pc[self] = "a_done"
                /\ line' = [line EXCEPT ![self] = None]
                /\ first' = [first EXCEPT ![self] = None]
                /\ IF again[self]
                      THEN /\ again' = [again EXCEPT ![self] = FALSE]
                           /\ pc' = [pc EXCEPT ![self] = "a_wait"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "a_late"]
                           /\ again' = again
                /\ UNCHANGED << ctr, gpos, buf, tag, plan, disk, nxio, walked, 
                                prev, cs, mine, start, stop, finished, acked, 
                                missed, badWrite, badRead, fails, stack, e, c, 
                                todo, pg, last, from, at, to, try, real, see, 
                                low, who, todoR, eR, seen >>

a_late(self) == /\ pc[self] = "a_late"
                /\ IF Mutant = "own_late"
                      THEN /\ mine' = [mine EXCEPT ![self] = start[self]]
                      ELSE /\ TRUE
                           /\ mine' = mine
                /\ pc' = [pc EXCEPT ![self] = "a_ret"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, start, stop, finished, acked, 
                                missed, badWrite, badRead, fails, stack, e, c, 
                                todo, pg, first, last, from, at, to, try, real, 
                                again, see, low, who, todoR, eR, seen >>

a_ret(self) == /\ pc[self] = "a_ret"
               /\ finished' = (finished \cup {self})
               /\ pc' = [pc EXCEPT ![self] = Head(stack[self]).pc]
               /\ first' = [first EXCEPT ![self] = Head(stack[self]).first]
               /\ last' = [last EXCEPT ![self] = Head(stack[self]).last]
               /\ from' = [from EXCEPT ![self] = Head(stack[self]).from]
               /\ at' = [at EXCEPT ![self] = Head(stack[self]).at]
               /\ to' = [to EXCEPT ![self] = Head(stack[self]).to]
               /\ try' = [try EXCEPT ![self] = Head(stack[self]).try]
               /\ real' = [real EXCEPT ![self] = Head(stack[self]).real]
               /\ again' = [again EXCEPT ![self] = Head(stack[self]).again]
               /\ stack' = [stack EXCEPT ![self] = Tail(stack[self])]
               /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                               walked, prev, cs, mine, start, stop, acked, 
                               missed, badWrite, badRead, fails, e, c, todo, 
                               pg, see, low, who, todoR, eR, seen >>

a_closed(self) == /\ pc[self] = "a_closed"
                  /\ IF first[self] # None /\ Mutant # "drop_empty"
                        THEN /\ line' = [line EXCEPT ![self] = first[self]]
                             /\ pc' = [pc EXCEPT ![self] = "a_slot"]
                             /\ UNCHANGED << first, again >>
                        ELSE /\ line' = [line EXCEPT ![self] = None]
                             /\ first' = [first EXCEPT ![self] = None]
                             /\ again' = [again EXCEPT ![self] = FALSE]
                             /\ pc' = [pc EXCEPT ![self] = "a_wait"]
                  /\ UNCHANGED << ctr, gpos, buf, tag, plan, disk, nxio, 
                                  walked, prev, cs, mine, start, stop, 
                                  finished, acked, missed, badWrite, badRead, 
                                  fails, stack, e, c, todo, pg, last, from, at, 
                                  to, try, real, see, low, who, todoR, eR, 
                                  seen >>

a_wait(self) == /\ pc[self] = "a_wait"
                /\ ~ctr.closed
                /\ pc' = [pc EXCEPT ![self] = "a_bound"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, stack, 
                                e, c, todo, pg, first, last, from, at, to, try, 
                                real, again, see, low, who, todoR, eR, seen >>

append(self) == a_bound(self) \/ a_add(self) \/ a_exact(self)
                   \/ a_own(self) \/ a_slot(self) \/ a_unit(self)
                   \/ a_next(self) \/ a_done(self) \/ a_late(self)
                   \/ a_ret(self) \/ a_closed(self) \/ a_wait(self)

w_append(self) == /\ pc[self] = "w_append"
                  /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "append",
                                                           pc        |->  "w_commit",
                                                           first     |->  first[self],
                                                           last      |->  last[self],
                                                           from      |->  from[self],
                                                           at        |->  at[self],
                                                           to        |->  to[self],
                                                           try       |->  try[self],
                                                           real      |->  real[self],
                                                           again     |->  again[self] ] >>
                                                       \o stack[self]]
                  /\ first' = [first EXCEPT ![self] = None]
                  /\ last' = [last EXCEPT ![self] = 0]
                  /\ from' = [from EXCEPT ![self] = 0]
                  /\ at' = [at EXCEPT ![self] = 0]
                  /\ to' = [to EXCEPT ![self] = 0]
                  /\ try' = [try EXCEPT ![self] = 1]
                  /\ real' = [real EXCEPT ![self] = FALSE]
                  /\ again' = [again EXCEPT ![self] = FALSE]
                  /\ pc' = [pc EXCEPT ![self] = "a_bound"]
                  /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                  walked, prev, cs, mine, start, stop, 
                                  finished, acked, missed, badWrite, badRead, 
                                  fails, e, c, todo, pg, see, low, who, todoR, 
                                  eR, seen >>

w_commit(self) == /\ pc[self] = "w_commit"
                  /\ nxio >= stop[self]
                  /\ acked' = (acked \cup {self})
                  /\ pc' = [pc EXCEPT ![self] = "Done"]
                  /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                  walked, prev, cs, mine, start, stop, 
                                  finished, missed, badWrite, badRead, fails, 
                                  stack, e, c, todo, pg, first, last, from, at, 
                                  to, try, real, again, see, low, who, todoR, 
                                  eR, seen >>

w(self) == w_append(self) \/ w_commit(self)

k_cs(self) == /\ pc[self] = "k_cs"
              /\ cs = None
              /\ cs' = self
              /\ pc' = [pc EXCEPT ![self] = "k_close"]
              /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                              walked, prev, mine, start, stop, finished, acked, 
                              missed, badWrite, badRead, fails, stack, e, c, 
                              todo, pg, first, last, from, at, to, try, real, 
                              again, see, low, who, todoR, eR, seen >>

k_close(self) == /\ pc[self] = "k_close"
                 /\ /\ ctr' = [closed |-> TRUE, v |-> 0]
                    /\ gpos' = ctr.v
                 /\ pc' = [pc EXCEPT ![self] = "k_wait"]
                 /\ UNCHANGED << line, buf, tag, plan, disk, nxio, walked, 
                                 prev, cs, mine, start, stop, finished, acked, 
                                 missed, badWrite, badRead, fails, stack, e, c, 
                                 todo, pg, first, last, from, at, to, try, 
                                 real, again, see, low, who, todoR, eR, seen >>

k_wait(self) == /\ pc[self] = "k_wait"
                /\ see' = [see EXCEPT ![self] = Threads \ {self}]
                /\ low' = [low EXCEPT ![self] = gpos]
                /\ pc' = [pc EXCEPT ![self] = "k_scan"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, stack, 
                                e, c, todo, pg, first, last, from, at, to, try, 
                                real, again, who, todoR, eR, seen >>

k_scan(self) == /\ pc[self] = "k_scan"
                /\ IF see[self] # {}
                      THEN /\ \E t \in see[self]:
                                /\ IF line[t] # None /\ Mutant # "chkpt_no_wait"
                                      THEN /\ low' = [low EXCEPT ![self] = None]
                                      ELSE /\ TRUE
                                           /\ low' = low
                                /\ see' = [see EXCEPT ![self] = see[self] \ {t}]
                           /\ pc' = [pc EXCEPT ![self] = "k_scan"]
                           /\ UNCHANGED << stack, e, c, todo, pg >>
                      ELSE /\ IF low[self] = None
                                 THEN /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "flush",
                                                                               pc        |->  "k_wait",
                                                                               e         |->  e[self],
                                                                               c         |->  c[self],
                                                                               todo      |->  todo[self],
                                                                               pg        |->  pg[self] ] >>
                                                                           \o stack[self]]
                                      /\ e' = [e EXCEPT ![self] = 0]
                                      /\ c' = [c EXCEPT ![self] = 0]
                                      /\ todo' = [todo EXCEPT ![self] = {}]
                                      /\ pg' = [pg EXCEPT ![self] = 0]
                                      /\ pc' = [pc EXCEPT ![self] = "f_sample"]
                                 ELSE /\ pc' = [pc EXCEPT ![self] = "k_read"]
                                      /\ UNCHANGED << stack, e, c, todo, pg >>
                           /\ UNCHANGED << see, low >>
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, first, 
                                last, from, at, to, try, real, again, who, 
                                todoR, eR, seen >>

k_read(self) == /\ pc[self] = "k_read"
                /\ missed' = (\E t \in Writers : start[t] # None /\ mine[t] = None)
                /\ pc' = [pc EXCEPT ![self] = "k_append"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, badWrite, badRead, fails, stack, e, c, 
                                todo, pg, first, last, from, at, to, try, real, 
                                again, see, low, who, todoR, eR, seen >>

k_append(self) == /\ pc[self] = "k_append"
                  /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "append",
                                                           pc        |->  "k_open",
                                                           first     |->  first[self],
                                                           last      |->  last[self],
                                                           from      |->  from[self],
                                                           at        |->  at[self],
                                                           to        |->  to[self],
                                                           try       |->  try[self],
                                                           real      |->  real[self],
                                                           again     |->  again[self] ] >>
                                                       \o stack[self]]
                  /\ first' = [first EXCEPT ![self] = None]
                  /\ last' = [last EXCEPT ![self] = 0]
                  /\ from' = [from EXCEPT ![self] = 0]
                  /\ at' = [at EXCEPT ![self] = 0]
                  /\ to' = [to EXCEPT ![self] = 0]
                  /\ try' = [try EXCEPT ![self] = 1]
                  /\ real' = [real EXCEPT ![self] = FALSE]
                  /\ again' = [again EXCEPT ![self] = FALSE]
                  /\ pc' = [pc EXCEPT ![self] = "a_bound"]
                  /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                  walked, prev, cs, mine, start, stop, 
                                  finished, acked, missed, badWrite, badRead, 
                                  fails, e, c, todo, pg, see, low, who, todoR, 
                                  eR, seen >>

k_open(self) == /\ pc[self] = "k_open"
                /\ /\ ctr' = [closed |-> FALSE, v |-> gpos]
                   /\ gpos' = None
                /\ pc' = [pc EXCEPT ![self] = "k_flush"]
                /\ UNCHANGED << line, buf, tag, plan, disk, nxio, walked, prev, 
                                cs, mine, start, stop, finished, acked, missed, 
                                badWrite, badRead, fails, stack, e, c, todo, 
                                pg, first, last, from, at, to, try, real, 
                                again, see, low, who, todoR, eR, seen >>

k_flush(self) == /\ pc[self] = "k_flush"
                 /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "flush",
                                                          pc        |->  "k_out",
                                                          e         |->  e[self],
                                                          c         |->  c[self],
                                                          todo      |->  todo[self],
                                                          pg        |->  pg[self] ] >>
                                                      \o stack[self]]
                 /\ e' = [e EXCEPT ![self] = 0]
                 /\ c' = [c EXCEPT ![self] = 0]
                 /\ todo' = [todo EXCEPT ![self] = {}]
                 /\ pg' = [pg EXCEPT ![self] = 0]
                 /\ pc' = [pc EXCEPT ![self] = "f_sample"]
                 /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                 walked, prev, cs, mine, start, stop, finished, 
                                 acked, missed, badWrite, badRead, fails, 
                                 first, last, from, at, to, try, real, again, 
                                 see, low, who, todoR, eR, seen >>

k_out(self) == /\ pc[self] = "k_out"
               /\ IF nxio < stop[self]
                     THEN /\ pc' = [pc EXCEPT ![self] = "k_flush"]
                     ELSE /\ pc' = [pc EXCEPT ![self] = "k_exit"]
               /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                               walked, prev, cs, mine, start, stop, finished, 
                               acked, missed, badWrite, badRead, fails, stack, 
                               e, c, todo, pg, first, last, from, at, to, try, 
                               real, again, see, low, who, todoR, eR, seen >>

k_exit(self) == /\ pc[self] = "k_exit"
                /\ cs' = None
                /\ pc' = [pc EXCEPT ![self] = "Done"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, stack, 
                                e, c, todo, pg, first, last, from, at, to, try, 
                                real, again, see, low, who, todoR, eR, seen >>

k(self) == k_cs(self) \/ k_close(self) \/ k_wait(self) \/ k_scan(self)
              \/ k_read(self) \/ k_append(self) \/ k_open(self)
              \/ k_flush(self) \/ k_out(self) \/ k_exit(self)

d_loop == /\ pc[FD] = "d_loop"
          /\ IF ~(finished = Threads /\ nxio = End)
                THEN /\ pc' = [pc EXCEPT ![FD] = "d_cs"]
                ELSE /\ pc' = [pc EXCEPT ![FD] = "Done"]
          /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, walked, 
                          prev, cs, mine, start, stop, finished, acked, missed, 
                          badWrite, badRead, fails, stack, e, c, todo, pg, 
                          first, last, from, at, to, try, real, again, see, 
                          low, who, todoR, eR, seen >>

d_cs == /\ pc[FD] = "d_cs"
        /\ cs = None
        /\ cs' = FD
        /\ pc' = [pc EXCEPT ![FD] = "d_flush"]
        /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, walked, 
                        prev, mine, start, stop, finished, acked, missed, 
                        badWrite, badRead, fails, stack, e, c, todo, pg, first, 
                        last, from, at, to, try, real, again, see, low, who, 
                        todoR, eR, seen >>

d_flush == /\ pc[FD] = "d_flush"
           /\ stack' = [stack EXCEPT ![FD] = << [ procedure |->  "flush",
                                                  pc        |->  "d_out",
                                                  e         |->  e[FD],
                                                  c         |->  c[FD],
                                                  todo      |->  todo[FD],
                                                  pg        |->  pg[FD] ] >>
                                              \o stack[FD]]
           /\ e' = [e EXCEPT ![FD] = 0]
           /\ c' = [c EXCEPT ![FD] = 0]
           /\ todo' = [todo EXCEPT ![FD] = {}]
           /\ pg' = [pg EXCEPT ![FD] = 0]
           /\ pc' = [pc EXCEPT ![FD] = "f_sample"]
           /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, walked, 
                           prev, cs, mine, start, stop, finished, acked, 
                           missed, badWrite, badRead, fails, first, last, from, 
                           at, to, try, real, again, see, low, who, todoR, eR, 
                           seen >>

d_out == /\ pc[FD] = "d_out"
         /\ cs' = None
         /\ pc' = [pc EXCEPT ![FD] = "d_loop"]
         /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, walked, 
                         prev, mine, start, stop, finished, acked, missed, 
                         badWrite, badRead, fails, stack, e, c, todo, pg, 
                         first, last, from, at, to, try, real, again, see, low, 
                         who, todoR, eR, seen >>

d == d_loop \/ d_cs \/ d_flush \/ d_out

r_pick(self) == /\ pc[self] = "r_pick"
                /\ \/ /\ \E t \in {x \in Writers : mine[x] # None}:
                           who' = [who EXCEPT ![self] = t]
                      /\ pc' = [pc EXCEPT ![self] = "r_cs"]
                   \/ /\ pc' = [pc EXCEPT ![self] = "r_end"]
                      /\ who' = who
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, stack, 
                                e, c, todo, pg, first, last, from, at, to, try, 
                                real, again, see, low, todoR, eR, seen >>

r_cs(self) == /\ pc[self] = "r_cs"
              /\ IF ReaderCs
                    THEN /\ cs = None
                         /\ cs' = RD
                    ELSE /\ TRUE
                         /\ cs' = cs
              /\ pc' = [pc EXCEPT ![self] = "r_line"]
              /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                              walked, prev, mine, start, stop, finished, acked, 
                              missed, badWrite, badRead, fails, stack, e, c, 
                              todo, pg, first, last, from, at, to, try, real, 
                              again, see, low, who, todoR, eR, seen >>

r_line(self) == /\ pc[self] = "r_line"
                /\ todoR' = [todoR EXCEPT ![self] = Threads]
                /\ eR' = [eR EXCEPT ![self] = Max]
                /\ pc' = [pc EXCEPT ![self] = "r_scan"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, stack, 
                                e, c, todo, pg, first, last, from, at, to, try, 
                                real, again, see, low, who, seen >>

r_scan(self) == /\ pc[self] = "r_scan"
                /\ IF todoR[self] # {}
                      THEN /\ \E t \in todoR[self]:
                                /\ IF line[t] # None
                                      THEN /\ eR' = [eR EXCEPT ![self] = MinOf({eR[self], line[t]})]
                                      ELSE /\ TRUE
                                           /\ eR' = eR
                                /\ todoR' = [todoR EXCEPT ![self] = todoR[self] \ {t}]
                           /\ pc' = [pc EXCEPT ![self] = "r_scan"]
                           /\ UNCHANGED << stack, e, c, todo, pg >>
                      ELSE /\ IF eR[self] <= start[who[self]] /\ Mutant # "reader_no_wait"
                                 THEN /\ IF ReaderCs /\ Mutant # "reader_cs_waits"
                                            THEN /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "flush",
                                                                                          pc        |->  "r_more",
                                                                                          e         |->  e[self],
                                                                                          c         |->  c[self],
                                                                                          todo      |->  todo[self],
                                                                                          pg        |->  pg[self] ] >>
                                                                                      \o stack[self]]
                                                 /\ e' = [e EXCEPT ![self] = 0]
                                                 /\ c' = [c EXCEPT ![self] = 0]
                                                 /\ todo' = [todo EXCEPT ![self] = {}]
                                                 /\ pg' = [pg EXCEPT ![self] = 0]
                                                 /\ pc' = [pc EXCEPT ![self] = "f_sample"]
                                            ELSE /\ pc' = [pc EXCEPT ![self] = "r_more"]
                                                 /\ UNCHANGED << stack, e, c, 
                                                                 todo, pg >>
                                 ELSE /\ pc' = [pc EXCEPT ![self] = "r_tag"]
                                      /\ UNCHANGED << stack, e, c, todo, pg >>
                           /\ UNCHANGED << todoR, eR >>
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, first, 
                                last, from, at, to, try, real, again, see, low, 
                                who, seen >>

r_more(self) == /\ pc[self] = "r_more"
                /\ pc' = [pc EXCEPT ![self] = "r_line"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, stack, 
                                e, c, todo, pg, first, last, from, at, to, try, 
                                real, again, see, low, who, todoR, eR, seen >>

r_tag(self) == /\ pc[self] = "r_tag"
               /\ IF tag[SlotOf(PageOf(start[who[self]]))] # PageOf(start[who[self]])
                     THEN /\ pc' = [pc EXCEPT ![self] = "r_disk"]
                     ELSE /\ pc' = [pc EXCEPT ![self] = "r_read"]
               /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                               walked, prev, cs, mine, start, stop, finished, 
                               acked, missed, badWrite, badRead, fails, stack, 
                               e, c, todo, pg, first, last, from, at, to, try, 
                               real, again, see, low, who, todoR, eR, seen >>

r_read(self) == /\ pc[self] = "r_read"
                /\ seen' = [seen EXCEPT ![self] = buf[SlotOf(PageOf(start[who[self]]))][start[who[self]] % U]]
                /\ pc' = [pc EXCEPT ![self] = "r_again"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, badRead, fails, stack, 
                                e, c, todo, pg, first, last, from, at, to, try, 
                                real, again, see, low, who, todoR, eR >>

r_again(self) == /\ pc[self] = "r_again"
                 /\ IF tag[SlotOf(PageOf(start[who[self]]))] # PageOf(start[who[self]])
                       THEN /\ pc' = [pc EXCEPT ![self] = "r_disk"]
                            /\ UNCHANGED badRead
                       ELSE /\ badRead' = (badRead \/ seen[self].o # who[self] \/ seen[self].k # "head")
                            /\ pc' = [pc EXCEPT ![self] = "r_leave"]
                 /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                 walked, prev, cs, mine, start, stop, finished, 
                                 acked, missed, badWrite, fails, stack, e, c, 
                                 todo, pg, first, last, from, at, to, try, 
                                 real, again, see, low, who, todoR, eR, seen >>

r_disk(self) == /\ pc[self] = "r_disk"
                /\ badRead' = (badRead \/ disk[start[who[self]]].o # who[self])
                /\ pc' = [pc EXCEPT ![self] = "r_leave"]
                /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                walked, prev, cs, mine, start, stop, finished, 
                                acked, missed, badWrite, fails, stack, e, c, 
                                todo, pg, first, last, from, at, to, try, real, 
                                again, see, low, who, todoR, eR, seen >>

r_leave(self) == /\ pc[self] = "r_leave"
                 /\ IF ReaderCs
                       THEN /\ cs' = None
                       ELSE /\ TRUE
                            /\ cs' = cs
                 /\ pc' = [pc EXCEPT ![self] = "r_end"]
                 /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                                 walked, prev, mine, start, stop, finished, 
                                 acked, missed, badWrite, badRead, fails, 
                                 stack, e, c, todo, pg, first, last, from, at, 
                                 to, try, real, again, see, low, who, todoR, 
                                 eR, seen >>

r_end(self) == /\ pc[self] = "r_end"
               /\ TRUE
               /\ pc' = [pc EXCEPT ![self] = "Done"]
               /\ UNCHANGED << ctr, gpos, line, buf, tag, plan, disk, nxio, 
                               walked, prev, cs, mine, start, stop, finished, 
                               acked, missed, badWrite, badRead, fails, stack, 
                               e, c, todo, pg, first, last, from, at, to, try, 
                               real, again, see, low, who, todoR, eR, seen >>

r(self) == r_pick(self) \/ r_cs(self) \/ r_line(self) \/ r_scan(self)
              \/ r_more(self) \/ r_tag(self) \/ r_read(self)
              \/ r_again(self) \/ r_disk(self) \/ r_leave(self)
              \/ r_end(self)

(* Allow infinite stuttering to prevent deadlock on termination. *)
Terminating == /\ \A self \in ProcSet: pc[self] = "Done"
               /\ UNCHANGED vars

Next == d
           \/ (\E self \in ProcSet: flush(self) \/ append(self))
           \/ (\E self \in Writers: w(self))
           \/ (\E self \in Ckpts: k(self))
           \/ (\E self \in Readers: r(self))
           \/ Terminating

Spec == /\ Init /\ [][Next]_vars
        /\ \A self \in Writers : WF_vars(w(self)) /\ WF_vars(append(self)) /\ WF_vars(flush(self))
        /\ \A self \in Ckpts : WF_vars(k(self)) /\ WF_vars(flush(self)) /\ WF_vars(append(self))
        /\ WF_vars(d) /\ WF_vars(flush(FD))
        /\ \A self \in Readers : WF_vars(r(self)) /\ WF_vars(flush(self))

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION

LenA(t) == CASE t = 1 -> 1 [] t = 2 -> 3 [] t = 3 -> 2 [] OTHER -> 1

LenPage(t) == CASE t = 1 -> 2 [] t = 2 -> 3 [] OTHER -> 1
LenCk(t) == CASE t = 1 -> 2 [] OTHER -> 3
Finishes == <>(acked = Writers /\ finished = Threads)
TwoTries == \A t \in Threads : try[t] <= 2
NotEmptyRecord == ~(\E x \in Pos : plan[x].k = "head" /\ \E t \in Threads : plan[x].o = t /\ start[t] # None /\ start[t] > x)
NotHole == ~(\E t, o \in Threads : line[t] # None /\ nxio = line[t] /\ nxio > 0 /\ o \in finished /\ start[o] > nxio)
NotWaited == ~(\E t \in Writers : pc[t] = "a_slot" /\ at[t] < to[t] /\ at[t] % U = 0 /\ ~HasSpace(at[t], nxio))
NotRefused == ~(\E t \in Writers : pc[t] = "a_wait")
NotRefusedWithEmpty == ~(\E t \in Writers : pc[t] = "a_closed" /\ first[t] # None)
=============================================================================
