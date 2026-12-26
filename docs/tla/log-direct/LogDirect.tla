------------------------------ MODULE LogDirect ------------------------------
(* Threads write log records into the log page buffer themselves: reserve under one short lock, copy in parallel,
   flush the completed run. Positions are units of the log; a page has U of them, the buffer N pages.
   A process crash can happen in every state: DiskRecoverable is an invariant of the disk alone. *)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS U, N,          \* units of a page, pages of the buffer
          Writers,       \* threads that write one record each
          RecLen(_),        \* units of the record of a thread
          Checkpoint,    \* TRUE: a thread that owns LOG_CS writes a record
          Reader,        \* TRUE: a reader. It changes nothing, so the other configurations leave it out
          Max,           \* units of all records
          Mutant

None == -1
Old == -2                \* what a slot or the disk had before
Eof == -3
CK == 100                \* the checkpoint thread
FD == 101                \* the log flush daemon
RD == 102                \* a reader of a record that another thread wrote
Ckpts == IF Checkpoint THEN {CK} ELSE {}
Readers == IF Reader THEN {RD} ELSE {}
Threads == Writers \cup Ckpts
Units == 0 .. (U - 1)
Slots == 0 .. (N - 1)
Pos == 0 .. (Max + U)
PageOf(x) == x \div U
SlotOf(p) == p % N
Min2(a, b) == IF a < b THEN a ELSE b
Max2(a, b) == IF a > b THEN a ELSE b
IsBig(t) == 2 * RecLen(t) > N * U
PieceEnd(from, end) == Min2(end, (PageOf(from) + 1) * U)    \* a long record goes page by page
HasSpace(end, sp) == PageOf(end - 1) <= PageOf(sp) + N - 1

(* --algorithm LogDirect {
variables
  prior = 0;                                  \* where the next record goes
  slot = [t \in Threads |-> None];            \* start of the piece a thread is copying
  buf = [s \in Slots |-> [u \in Units |-> Old]];
  tag = [s \in Slots |-> None];               \* page that a slot belongs to
  owner = [x \in Pos |-> None];               \* ghost: whose unit it is
  starts = {0};                               \* ghost: the record boundaries
  disk = [x \in Pos |-> IF x = 0 THEN Eof ELSE Old];
  nxio = 0;                                   \* the log is durable below it
  space = 0;                                  \* the slots of the pages before this position can be used again
  kept = [page |-> None, data |-> [u \in Units |-> Old]];
  mtx = None; cs = None; gate = None;
  latched = {};                               \* writers that hold the latch of the page they changed
  long = None;                                \* start of the long record that is written in pieces
  cap = None;                                 \* no reader goes behind it while a long record is not durable
  acked = {};                                 \* threads that were told that their record is durable
  start = [t \in Threads |-> None];
  finish = [t \in Threads |-> None];
  finished = {};
  badWrite = FALSE; badRead = FALSE;

define {
  Boundary(x) == x \in starts
  EofAt == {x \in Pos : disk[x] = Eof}
  FirstEof == CHOOSE x \in EofAt : \A y \in EofAt : x <= y
  DiskRecoverable ==
    /\ EofAt # {}
    /\ \A x \in Pos : x < FirstEof => disk[x] = owner[x] /\ owner[x] # None
    /\ Boundary(FirstEof)
    /\ \A t \in acked : finish[t] <= FirstEof
  DurableIsDurable == nxio <= FirstEof
  NoBadWrite == ~badWrite
  NoBadRead == ~badRead
  (* the slots of what is not on disk belong to it *)
  SlotsHeld == \A x \in space .. (prior - 1) : tag[SlotOf(PageOf(x))] = PageOf(x)
  CanReserve(t) == gate = None /\ (IsBig(t) \/ Mutant \in {"no_space_check", "wait_after_reserve"} \/ HasSpace(prior + RecLen(t), space))
}

\* flush: LOG_CS is held by the caller
procedure flush ()
  variables e = 0; b = None; c = 0; todo = {}; pg = 0; top = 0;
{
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 f_sample:                                    \* prior and the long record are read under the lock
  await mtx = None;
  if (Mutant = "scan_prior_last") { e := Max + U } else { e := prior };
  b := long;
  todo := Threads;
 f_scan:
  while (todo # {}) {
    with (t \in todo) { 
      if (slot[t] # None) { e := Min2(e, slot[t]) };
      todo := todo \ {t} } };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 f_plan:
  if (Mutant = "scan_prior_last") { c := Min2(e, prior) }
  else if (Mutant = "flush_past_hole") { c := prior }
  else if (b # None /\ e > b /\ nxio < b) { c := b }          \* first bring the log to the start of the long record
  else { c := e };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 f_go:
  if (c <= nxio \/ (b # None /\ c > b /\ c <= space)) { return }
  else {
    pg := Max2(PageOf(nxio) + 1, PageOf(space));
    if (b # None /\ c > b /\ Mutant # "long_as_normal") {
      if (PageOf(c) > PageOf(b) /\ kept.page = None) { kept := [page |-> PageOf(b), data |-> buf[SlotOf(PageOf(b))]] };
      goto f_long }
    else if (PageOf(c) = PageOf(nxio)) { goto f_first }
    else if (Mutant = "first_page_first") { top := PageOf(c); goto f_first } };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 f_rest:                                      \* the pages behind the first one
  while (pg <= PageOf(c)) {
    disk := [x \in Pos |->
      IF PageOf(x) # pg THEN disk[x]
      ELSE IF x < c THEN buf[SlotOf(pg)][x % U]
      ELSE IF x = c /\ Mutant # "no_eof" THEN Eof
      ELSE Old];
    badWrite := badWrite \/ (pg * U < c /\ tag[SlotOf(pg)] # pg);
    pg := pg + 1 };
  if (Mutant = "first_page_first") { goto f_end };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 f_first:                                     \* the page that has the end of the log on disk goes last
  with (p = PageOf(nxio), data = IF kept.page = p THEN kept.data ELSE buf[SlotOf(p)]) {
    badWrite := badWrite \/ (kept.page # p /\ p * U < c /\ tag[SlotOf(p)] # p);
    disk := [x \in Pos |->
      IF PageOf(x) # p THEN disk[x]
      ELSE IF x < c THEN data[x % U]
      ELSE IF x = c THEN Eof
      ELSE IF Mutant = "eof_only" THEN data[x % U]
      ELSE Old] };
  if (Mutant = "first_page_first" /\ PageOf(c) # PageOf(nxio) /\ pg <= PageOf(c)) { goto f_rest };
 f_end:
  nxio := c || space := c || kept := [page |-> None, data |-> [u \in Units |-> Old]];
  return;
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 f_long:                                      \* a long record goes on: full pages only, the end of the log stays
  while (pg < PageOf(c)) {
    disk := [x \in Pos |-> IF PageOf(x) = pg THEN buf[SlotOf(pg)][x % U] ELSE disk[x]];
    badWrite := badWrite \/ tag[SlotOf(pg)] # pg;
    pg := pg + 1 };
  space := c;
  return
}

\* append: reserve, copy, complete. The caller of the checkpoint owns LOG_CS
procedure append ()
  variables from = 0; to = 0; stop = 0; at = 0;
{
 a_reserve:                                   \* wait for the gate and for space: nothing is changed before both are there
  await mtx = None /\ (CanReserve(self) \/ (self = CK /\ Mutant # "cs_holder_waits"));
  if (~CanReserve(self)) { call flush (); goto a_reserve }
  else {
    from := prior;
    stop := prior + RecLen(self);
    start[self] := prior || finish[self] := prior + RecLen(self);
    starts := starts \cup {prior + RecLen(self)};
    owner := [x \in Pos |-> IF x >= prior /\ x < prior + RecLen(self) THEN self ELSE owner[x]];
    if (IsBig(self)) { gate := self; long := prior; cap := prior; to := PieceEnd(prior, prior + RecLen(self)) }
    else { mtx := self; to := prior + RecLen(self); goto a_slot } };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 a_piece:                                     \* a long record: the gate is closed, wait for the space of the next piece
  await mtx = None /\ HasSpace(to, space);
  mtx := self;
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 a_slot:                                      \* under the lock: the slot of the thread, the tags of the pages that begin here
  if (Mutant # "publish_first") { slot[self] := from };
  if (Mutant # "tag_after_copy") {
    tag := [s \in Slots |-> IF \E p \in PageOf(from) .. PageOf(to - 1) : SlotOf(p) = s /\ p * U >= from
                            THEN CHOOSE p \in PageOf(from) .. PageOf(to - 1) : SlotOf(p) = s /\ p * U >= from ELSE tag[s]] };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 a_publish:
  prior := to;
  if (Mutant = "clear_long_early" /\ to = stop) { long := None };
  if (Mutant # "publish_first") { mtx := None };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 a_publish2:
  if (Mutant = "publish_first") { slot[self] := from; mtx := None };
  at := from;
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 a_wait:
  await Mutant # "wait_after_reserve" \/ HasSpace(to, space);
  if (Mutant = "clear_before_copy") { slot[self] := None };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 a_unit:
  while (at < to) {
    buf[SlotOf(PageOf(at))][at % U] := self;
    at := at + 1 };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 a_done:
  if (Mutant = "tag_after_copy") {
    tag := [s \in Slots |-> IF \E p \in PageOf(from) .. PageOf(to - 1) : SlotOf(p) = s /\ p * U >= from
                            THEN CHOOSE p \in PageOf(from) .. PageOf(to - 1) : SlotOf(p) = s /\ p * U >= from ELSE tag[s]] };
  slot[self] := None;
  if (to < stop) { from := to || to := PieceEnd(to, stop); goto a_piece }
  else if (~IsBig(self)) { goto a_ret };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 a_whole:                                     \* the long record is whole; the gate opens when it is durable
  await mtx = None; long := None;
  if (Mutant = "open_before_flush") { cap := None; gate := None; goto a_ret };
 \* dead-ok: a branch of a mutant; a branch of a long record is reached in LogDirect.long
 a_open:
  await mtx = None /\ nxio >= stop; cap := None; gate := None;
 a_ret:
  finished := finished \cup {self};
  return
}

fair process (w \in Writers)
{
 w_latch:                                     \* the caller has changed a page and holds its latch; each writer has its own page
  latched := latched \cup {self};
 w_append: call append ();
 w_unlatch: latched := latched \ {self};
 w_commit:
  await nxio >= finish[self] \/ Mutant = "ack_at_copy";
  acked := acked \cup {self}
}

fair process (k \in Ckpts)
{
 \* dead-ok: a cfg without a checkpoint; LogDirect reaches it
 k_cs: await cs = None; cs := self;
 \* dead-ok: a cfg without a checkpoint; LogDirect reaches it
 k_append: call append ();
 \* dead-ok: a cfg without a checkpoint; LogDirect reaches it
 k_flush: call flush ();
 \* dead-ok: a cfg without a checkpoint; LogDirect reaches it
 k_out:
  if (nxio < finish[self]) { goto k_flush };
 \* dead-ok: a cfg without a checkpoint; LogDirect reaches it
 k_exit: cs := None
}

fair process (d = FD)
{
 d_loop:
  while (~(finished = Threads /\ nxio = prior)) {
   d_cs:
    await cs = None /\ (Mutant # "flush_needs_latch" \/ latched = {}); cs := FD;
   d_flush: call flush ();
   d_out: cs := None }
}

process (r \in Readers)                              \* it can stop anywhere: no fairness
  variables who = None; todoR = {}; eR = 0; pos = 0; seen = None;
{
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_pick:
  either { with (t \in {x \in Threads : start[x] # None /\ start[x] < prior}) { who := t } } or { goto r_end };
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_prior: eR := prior; todoR := Threads;
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_cap: if (cap # None) { eR := Min2(eR, cap) };
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_scan:
  while (todoR # {}) { with (t \in todoR) { if (slot[t] # None) { eR := Min2(eR, slot[t]) }; todoR := todoR \ {t} } };
  if (eR <= start[who] /\ Mutant # "reader_no_wait") { goto r_prior };
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_found: pos := start[who];
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_tag:
  if (tag[SlotOf(PageOf(pos))] # PageOf(pos)) { goto r_disk };
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_read: seen := buf[SlotOf(PageOf(pos))][pos % U];
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_again:
  if (Mutant # "reader_no_recheck" /\ tag[SlotOf(PageOf(pos))] # PageOf(pos)) { goto r_disk }
  else { badRead := badRead \/ seen # who; goto r_end };
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_disk: badRead := badRead \/ disk[pos] # who;
 \* dead-ok: a cfg without a reader; LogDirect.reader and LogDirect.reader-long reach it
 r_end: skip
}
} *)
\* BEGIN TRANSLATION
VARIABLES prior, slot, buf, tag, owner, starts, disk, nxio, space, kept, mtx, 
          cs, gate, latched, long, cap, acked, start, finish, finished, 
          badWrite, badRead, pc, stack

(* define statement *)
Boundary(x) == x \in starts
EofAt == {x \in Pos : disk[x] = Eof}
FirstEof == CHOOSE x \in EofAt : \A y \in EofAt : x <= y
DiskRecoverable ==
  /\ EofAt # {}
  /\ \A x \in Pos : x < FirstEof => disk[x] = owner[x] /\ owner[x] # None
  /\ Boundary(FirstEof)
  /\ \A t \in acked : finish[t] <= FirstEof
DurableIsDurable == nxio <= FirstEof
NoBadWrite == ~badWrite
NoBadRead == ~badRead

SlotsHeld == \A x \in space .. (prior - 1) : tag[SlotOf(PageOf(x))] = PageOf(x)
CanReserve(t) == gate = None /\ (IsBig(t) \/ Mutant \in {"no_space_check", "wait_after_reserve"} \/ HasSpace(prior + RecLen(t), space))

VARIABLES e, b, c, todo, pg, top, from, to, stop, at, who, todoR, eR, pos, 
          seen

vars == << prior, slot, buf, tag, owner, starts, disk, nxio, space, kept, mtx, 
           cs, gate, latched, long, cap, acked, start, finish, finished, 
           badWrite, badRead, pc, stack, e, b, c, todo, pg, top, from, to, 
           stop, at, who, todoR, eR, pos, seen >>

ProcSet == (Writers) \cup (Ckpts) \cup {FD} \cup (Readers)

Init == (* Global variables *)
        /\ prior = 0
        /\ slot = [t \in Threads |-> None]
        /\ buf = [s \in Slots |-> [u \in Units |-> Old]]
        /\ tag = [s \in Slots |-> None]
        /\ owner = [x \in Pos |-> None]
        /\ starts = {0}
        /\ disk = [x \in Pos |-> IF x = 0 THEN Eof ELSE Old]
        /\ nxio = 0
        /\ space = 0
        /\ kept = [page |-> None, data |-> [u \in Units |-> Old]]
        /\ mtx = None
        /\ cs = None
        /\ gate = None
        /\ latched = {}
        /\ long = None
        /\ cap = None
        /\ acked = {}
        /\ start = [t \in Threads |-> None]
        /\ finish = [t \in Threads |-> None]
        /\ finished = {}
        /\ badWrite = FALSE
        /\ badRead = FALSE
        (* Procedure flush *)
        /\ e = [ self \in ProcSet |-> 0]
        /\ b = [ self \in ProcSet |-> None]
        /\ c = [ self \in ProcSet |-> 0]
        /\ todo = [ self \in ProcSet |-> {}]
        /\ pg = [ self \in ProcSet |-> 0]
        /\ top = [ self \in ProcSet |-> 0]
        (* Procedure append *)
        /\ from = [ self \in ProcSet |-> 0]
        /\ to = [ self \in ProcSet |-> 0]
        /\ stop = [ self \in ProcSet |-> 0]
        /\ at = [ self \in ProcSet |-> 0]
        (* Process r *)
        /\ who = [self \in Readers |-> None]
        /\ todoR = [self \in Readers |-> {}]
        /\ eR = [self \in Readers |-> 0]
        /\ pos = [self \in Readers |-> 0]
        /\ seen = [self \in Readers |-> None]
        /\ stack = [self \in ProcSet |-> << >>]
        /\ pc = [self \in ProcSet |-> CASE self \in Writers -> "w_latch"
                                        [] self \in Ckpts -> "k_cs"
                                        [] self = FD -> "d_loop"
                                        [] self \in Readers -> "r_pick"]

f_sample(self) == /\ pc[self] = "f_sample"
                  /\ mtx = None
                  /\ IF Mutant = "scan_prior_last"
                        THEN /\ e' = [e EXCEPT ![self] = Max + U]
                        ELSE /\ e' = [e EXCEPT ![self] = prior]
                  /\ b' = [b EXCEPT ![self] = long]
                  /\ todo' = [todo EXCEPT ![self] = Threads]
                  /\ pc' = [pc EXCEPT ![self] = "f_scan"]
                  /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                  nxio, space, kept, mtx, cs, gate, latched, 
                                  long, cap, acked, start, finish, finished, 
                                  badWrite, badRead, stack, c, pg, top, from, 
                                  to, stop, at, who, todoR, eR, pos, seen >>

f_scan(self) == /\ pc[self] = "f_scan"
                /\ IF todo[self] # {}
                      THEN /\ \E t \in todo[self]:
                                /\ IF slot[t] # None
                                      THEN /\ e' = [e EXCEPT ![self] = Min2(e[self], slot[t])]
                                      ELSE /\ TRUE
                                           /\ e' = e
                                /\ todo' = [todo EXCEPT ![self] = todo[self] \ {t}]
                           /\ pc' = [pc EXCEPT ![self] = "f_scan"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "f_plan"]
                           /\ UNCHANGED << e, todo >>
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                nxio, space, kept, mtx, cs, gate, latched, 
                                long, cap, acked, start, finish, finished, 
                                badWrite, badRead, stack, b, c, pg, top, from, 
                                to, stop, at, who, todoR, eR, pos, seen >>

f_plan(self) == /\ pc[self] = "f_plan"
                /\ IF Mutant = "scan_prior_last"
                      THEN /\ c' = [c EXCEPT ![self] = Min2(e[self], prior)]
                      ELSE /\ IF Mutant = "flush_past_hole"
                                 THEN /\ c' = [c EXCEPT ![self] = prior]
                                 ELSE /\ IF b[self] # None /\ e[self] > b[self] /\ nxio < b[self]
                                            THEN /\ c' = [c EXCEPT ![self] = b[self]]
                                            ELSE /\ c' = [c EXCEPT ![self] = e[self]]
                /\ pc' = [pc EXCEPT ![self] = "f_go"]
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                nxio, space, kept, mtx, cs, gate, latched, 
                                long, cap, acked, start, finish, finished, 
                                badWrite, badRead, stack, e, b, todo, pg, top, 
                                from, to, stop, at, who, todoR, eR, pos, seen >>

f_go(self) == /\ pc[self] = "f_go"
              /\ IF c[self] <= nxio \/ (b[self] # None /\ c[self] > b[self] /\ c[self] <= space)
                    THEN /\ pc' = [pc EXCEPT ![self] = Head(stack[self]).pc]
                         /\ e' = [e EXCEPT ![self] = Head(stack[self]).e]
                         /\ b' = [b EXCEPT ![self] = Head(stack[self]).b]
                         /\ c' = [c EXCEPT ![self] = Head(stack[self]).c]
                         /\ todo' = [todo EXCEPT ![self] = Head(stack[self]).todo]
                         /\ pg' = [pg EXCEPT ![self] = Head(stack[self]).pg]
                         /\ top' = [top EXCEPT ![self] = Head(stack[self]).top]
                         /\ stack' = [stack EXCEPT ![self] = Tail(stack[self])]
                         /\ kept' = kept
                    ELSE /\ pg' = [pg EXCEPT ![self] = Max2(PageOf(nxio) + 1, PageOf(space))]
                         /\ IF b[self] # None /\ c[self] > b[self] /\ Mutant # "long_as_normal"
                               THEN /\ IF PageOf(c[self]) > PageOf(b[self]) /\ kept.page = None
                                          THEN /\ kept' = [page |-> PageOf(b[self]), data |-> buf[SlotOf(PageOf(b[self]))]]
                                          ELSE /\ TRUE
                                               /\ kept' = kept
                                    /\ pc' = [pc EXCEPT ![self] = "f_long"]
                                    /\ top' = top
                               ELSE /\ IF PageOf(c[self]) = PageOf(nxio)
                                          THEN /\ pc' = [pc EXCEPT ![self] = "f_first"]
                                               /\ top' = top
                                          ELSE /\ IF Mutant = "first_page_first"
                                                     THEN /\ top' = [top EXCEPT ![self] = PageOf(c[self])]
                                                          /\ pc' = [pc EXCEPT ![self] = "f_first"]
                                                     ELSE /\ pc' = [pc EXCEPT ![self] = "f_rest"]
                                                          /\ top' = top
                                    /\ kept' = kept
                         /\ UNCHANGED << stack, e, b, c, todo >>
              /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, nxio, 
                              space, mtx, cs, gate, latched, long, cap, acked, 
                              start, finish, finished, badWrite, badRead, from, 
                              to, stop, at, who, todoR, eR, pos, seen >>

f_rest(self) == /\ pc[self] = "f_rest"
                /\ IF pg[self] <= PageOf(c[self])
                      THEN /\ disk' =       [x \in Pos |->
                                      IF PageOf(x) # pg[self] THEN disk[x]
                                      ELSE IF x < c[self] THEN buf[SlotOf(pg[self])][x % U]
                                      ELSE IF x = c[self] /\ Mutant # "no_eof" THEN Eof
                                      ELSE Old]
                           /\ badWrite' = (badWrite \/ (pg[self] * U < c[self] /\ tag[SlotOf(pg[self])] # pg[self]))
                           /\ pg' = [pg EXCEPT ![self] = pg[self] + 1]
                           /\ pc' = [pc EXCEPT ![self] = "f_rest"]
                      ELSE /\ IF Mutant = "first_page_first"
                                 THEN /\ pc' = [pc EXCEPT ![self] = "f_end"]
                                 ELSE /\ pc' = [pc EXCEPT ![self] = "f_first"]
                           /\ UNCHANGED << disk, badWrite, pg >>
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, nxio, 
                                space, kept, mtx, cs, gate, latched, long, cap, 
                                acked, start, finish, finished, badRead, stack, 
                                e, b, c, todo, top, from, to, stop, at, who, 
                                todoR, eR, pos, seen >>

f_first(self) == /\ pc[self] = "f_first"
                 /\ LET p == PageOf(nxio) IN
                      LET data == IF kept.page = p THEN kept.data ELSE buf[SlotOf(p)] IN
                        /\ badWrite' = (badWrite \/ (kept.page # p /\ p * U < c[self] /\ tag[SlotOf(p)] # p))
                        /\ disk' =       [x \in Pos |->
                                   IF PageOf(x) # p THEN disk[x]
                                   ELSE IF x < c[self] THEN data[x % U]
                                   ELSE IF x = c[self] THEN Eof
                                   ELSE IF Mutant = "eof_only" THEN data[x % U]
                                   ELSE Old]
                 /\ IF Mutant = "first_page_first" /\ PageOf(c[self]) # PageOf(nxio) /\ pg[self] <= PageOf(c[self])
                       THEN /\ pc' = [pc EXCEPT ![self] = "f_rest"]
                       ELSE /\ pc' = [pc EXCEPT ![self] = "f_end"]
                 /\ UNCHANGED << prior, slot, buf, tag, owner, starts, nxio, 
                                 space, kept, mtx, cs, gate, latched, long, 
                                 cap, acked, start, finish, finished, badRead, 
                                 stack, e, b, c, todo, pg, top, from, to, stop, 
                                 at, who, todoR, eR, pos, seen >>

f_end(self) == /\ pc[self] = "f_end"
               /\ /\ kept' = [page |-> None, data |-> [u \in Units |-> Old]]
                  /\ nxio' = c[self]
                  /\ space' = c[self]
               /\ pc' = [pc EXCEPT ![self] = Head(stack[self]).pc]
               /\ e' = [e EXCEPT ![self] = Head(stack[self]).e]
               /\ b' = [b EXCEPT ![self] = Head(stack[self]).b]
               /\ c' = [c EXCEPT ![self] = Head(stack[self]).c]
               /\ todo' = [todo EXCEPT ![self] = Head(stack[self]).todo]
               /\ pg' = [pg EXCEPT ![self] = Head(stack[self]).pg]
               /\ top' = [top EXCEPT ![self] = Head(stack[self]).top]
               /\ stack' = [stack EXCEPT ![self] = Tail(stack[self])]
               /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, mtx, 
                               cs, gate, latched, long, cap, acked, start, 
                               finish, finished, badWrite, badRead, from, to, 
                               stop, at, who, todoR, eR, pos, seen >>

f_long(self) == /\ pc[self] = "f_long"
                /\ IF pg[self] < PageOf(c[self])
                      THEN /\ disk' = [x \in Pos |-> IF PageOf(x) = pg[self] THEN buf[SlotOf(pg[self])][x % U] ELSE disk[x]]
                           /\ badWrite' = (badWrite \/ tag[SlotOf(pg[self])] # pg[self])
                           /\ pg' = [pg EXCEPT ![self] = pg[self] + 1]
                           /\ pc' = [pc EXCEPT ![self] = "f_long"]
                           /\ UNCHANGED << space, stack, e, b, c, todo, top >>
                      ELSE /\ space' = c[self]
                           /\ pc' = [pc EXCEPT ![self] = Head(stack[self]).pc]
                           /\ e' = [e EXCEPT ![self] = Head(stack[self]).e]
                           /\ b' = [b EXCEPT ![self] = Head(stack[self]).b]
                           /\ c' = [c EXCEPT ![self] = Head(stack[self]).c]
                           /\ todo' = [todo EXCEPT ![self] = Head(stack[self]).todo]
                           /\ pg' = [pg EXCEPT ![self] = Head(stack[self]).pg]
                           /\ top' = [top EXCEPT ![self] = Head(stack[self]).top]
                           /\ stack' = [stack EXCEPT ![self] = Tail(stack[self])]
                           /\ UNCHANGED << disk, badWrite >>
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, nxio, 
                                kept, mtx, cs, gate, latched, long, cap, acked, 
                                start, finish, finished, badRead, from, to, 
                                stop, at, who, todoR, eR, pos, seen >>

flush(self) == f_sample(self) \/ f_scan(self) \/ f_plan(self) \/ f_go(self)
                  \/ f_rest(self) \/ f_first(self) \/ f_end(self)
                  \/ f_long(self)

a_reserve(self) == /\ pc[self] = "a_reserve"
                   /\ mtx = None /\ (CanReserve(self) \/ (self = CK /\ Mutant # "cs_holder_waits"))
                   /\ IF ~CanReserve(self)
                         THEN /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "flush",
                                                                       pc        |->  "a_reserve",
                                                                       e         |->  e[self],
                                                                       b         |->  b[self],
                                                                       c         |->  c[self],
                                                                       todo      |->  todo[self],
                                                                       pg        |->  pg[self],
                                                                       top       |->  top[self] ] >>
                                                                   \o stack[self]]
                              /\ e' = [e EXCEPT ![self] = 0]
                              /\ b' = [b EXCEPT ![self] = None]
                              /\ c' = [c EXCEPT ![self] = 0]
                              /\ todo' = [todo EXCEPT ![self] = {}]
                              /\ pg' = [pg EXCEPT ![self] = 0]
                              /\ top' = [top EXCEPT ![self] = 0]
                              /\ pc' = [pc EXCEPT ![self] = "f_sample"]
                              /\ UNCHANGED << owner, starts, mtx, gate, long, 
                                              cap, start, finish, from, to, 
                                              stop >>
                         ELSE /\ from' = [from EXCEPT ![self] = prior]
                              /\ stop' = [stop EXCEPT ![self] = prior + RecLen(self)]
                              /\ /\ finish' = [finish EXCEPT ![self] = prior + RecLen(self)]
                                 /\ start' = [start EXCEPT ![self] = prior]
                              /\ starts' = (starts \cup {prior + RecLen(self)})
                              /\ owner' = [x \in Pos |-> IF x >= prior /\ x < prior + RecLen(self) THEN self ELSE owner[x]]
                              /\ IF IsBig(self)
                                    THEN /\ gate' = self
                                         /\ long' = prior
                                         /\ cap' = prior
                                         /\ to' = [to EXCEPT ![self] = PieceEnd(prior, prior + RecLen(self))]
                                         /\ pc' = [pc EXCEPT ![self] = "a_piece"]
                                         /\ mtx' = mtx
                                    ELSE /\ mtx' = self
                                         /\ to' = [to EXCEPT ![self] = prior + RecLen(self)]
                                         /\ pc' = [pc EXCEPT ![self] = "a_slot"]
                                         /\ UNCHANGED << gate, long, cap >>
                              /\ UNCHANGED << stack, e, b, c, todo, pg, top >>
                   /\ UNCHANGED << prior, slot, buf, tag, disk, nxio, space, 
                                   kept, cs, latched, acked, finished, 
                                   badWrite, badRead, at, who, todoR, eR, pos, 
                                   seen >>

a_piece(self) == /\ pc[self] = "a_piece"
                 /\ mtx = None /\ HasSpace(to[self], space)
                 /\ mtx' = self
                 /\ pc' = [pc EXCEPT ![self] = "a_slot"]
                 /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                 nxio, space, kept, cs, gate, latched, long, 
                                 cap, acked, start, finish, finished, badWrite, 
                                 badRead, stack, e, b, c, todo, pg, top, from, 
                                 to, stop, at, who, todoR, eR, pos, seen >>

a_slot(self) == /\ pc[self] = "a_slot"
                /\ IF Mutant # "publish_first"
                      THEN /\ slot' = [slot EXCEPT ![self] = from[self]]
                      ELSE /\ TRUE
                           /\ slot' = slot
                /\ IF Mutant # "tag_after_copy"
                      THEN /\ tag' = [s \in Slots |-> IF \E p \in PageOf(from[self]) .. PageOf(to[self] - 1) : SlotOf(p) = s /\ p * U >= from[self]
                                                      THEN CHOOSE p \in PageOf(from[self]) .. PageOf(to[self] - 1) : SlotOf(p) = s /\ p * U >= from[self] ELSE tag[s]]
                      ELSE /\ TRUE
                           /\ tag' = tag
                /\ pc' = [pc EXCEPT ![self] = "a_publish"]
                /\ UNCHANGED << prior, buf, owner, starts, disk, nxio, space, 
                                kept, mtx, cs, gate, latched, long, cap, acked, 
                                start, finish, finished, badWrite, badRead, 
                                stack, e, b, c, todo, pg, top, from, to, stop, 
                                at, who, todoR, eR, pos, seen >>

a_publish(self) == /\ pc[self] = "a_publish"
                   /\ prior' = to[self]
                   /\ IF Mutant = "clear_long_early" /\ to[self] = stop[self]
                         THEN /\ long' = None
                         ELSE /\ TRUE
                              /\ long' = long
                   /\ IF Mutant # "publish_first"
                         THEN /\ mtx' = None
                         ELSE /\ TRUE
                              /\ mtx' = mtx
                   /\ pc' = [pc EXCEPT ![self] = "a_publish2"]
                   /\ UNCHANGED << slot, buf, tag, owner, starts, disk, nxio, 
                                   space, kept, cs, gate, latched, cap, acked, 
                                   start, finish, finished, badWrite, badRead, 
                                   stack, e, b, c, todo, pg, top, from, to, 
                                   stop, at, who, todoR, eR, pos, seen >>

a_publish2(self) == /\ pc[self] = "a_publish2"
                    /\ IF Mutant = "publish_first"
                          THEN /\ slot' = [slot EXCEPT ![self] = from[self]]
                               /\ mtx' = None
                          ELSE /\ TRUE
                               /\ UNCHANGED << slot, mtx >>
                    /\ at' = [at EXCEPT ![self] = from[self]]
                    /\ pc' = [pc EXCEPT ![self] = "a_wait"]
                    /\ UNCHANGED << prior, buf, tag, owner, starts, disk, nxio, 
                                    space, kept, cs, gate, latched, long, cap, 
                                    acked, start, finish, finished, badWrite, 
                                    badRead, stack, e, b, c, todo, pg, top, 
                                    from, to, stop, who, todoR, eR, pos, seen >>

a_wait(self) == /\ pc[self] = "a_wait"
                /\ Mutant # "wait_after_reserve" \/ HasSpace(to[self], space)
                /\ IF Mutant = "clear_before_copy"
                      THEN /\ slot' = [slot EXCEPT ![self] = None]
                      ELSE /\ TRUE
                           /\ slot' = slot
                /\ pc' = [pc EXCEPT ![self] = "a_unit"]
                /\ UNCHANGED << prior, buf, tag, owner, starts, disk, nxio, 
                                space, kept, mtx, cs, gate, latched, long, cap, 
                                acked, start, finish, finished, badWrite, 
                                badRead, stack, e, b, c, todo, pg, top, from, 
                                to, stop, at, who, todoR, eR, pos, seen >>

a_unit(self) == /\ pc[self] = "a_unit"
                /\ IF at[self] < to[self]
                      THEN /\ buf' = [buf EXCEPT ![SlotOf(PageOf(at[self]))][at[self] % U] = self]
                           /\ at' = [at EXCEPT ![self] = at[self] + 1]
                           /\ pc' = [pc EXCEPT ![self] = "a_unit"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "a_done"]
                           /\ UNCHANGED << buf, at >>
                /\ UNCHANGED << prior, slot, tag, owner, starts, disk, nxio, 
                                space, kept, mtx, cs, gate, latched, long, cap, 
                                acked, start, finish, finished, badWrite, 
                                badRead, stack, e, b, c, todo, pg, top, from, 
                                to, stop, who, todoR, eR, pos, seen >>

a_done(self) == /\ pc[self] = "a_done"
                /\ IF Mutant = "tag_after_copy"
                      THEN /\ tag' = [s \in Slots |-> IF \E p \in PageOf(from[self]) .. PageOf(to[self] - 1) : SlotOf(p) = s /\ p * U >= from[self]
                                                      THEN CHOOSE p \in PageOf(from[self]) .. PageOf(to[self] - 1) : SlotOf(p) = s /\ p * U >= from[self] ELSE tag[s]]
                      ELSE /\ TRUE
                           /\ tag' = tag
                /\ slot' = [slot EXCEPT ![self] = None]
                /\ IF to[self] < stop[self]
                      THEN /\ /\ from' = [from EXCEPT ![self] = to[self]]
                              /\ to' = [to EXCEPT ![self] = PieceEnd(to[self], stop[self])]
                           /\ pc' = [pc EXCEPT ![self] = "a_piece"]
                      ELSE /\ IF ~IsBig(self)
                                 THEN /\ pc' = [pc EXCEPT ![self] = "a_ret"]
                                 ELSE /\ pc' = [pc EXCEPT ![self] = "a_whole"]
                           /\ UNCHANGED << from, to >>
                /\ UNCHANGED << prior, buf, owner, starts, disk, nxio, space, 
                                kept, mtx, cs, gate, latched, long, cap, acked, 
                                start, finish, finished, badWrite, badRead, 
                                stack, e, b, c, todo, pg, top, stop, at, who, 
                                todoR, eR, pos, seen >>

a_whole(self) == /\ pc[self] = "a_whole"
                 /\ mtx = None
                 /\ long' = None
                 /\ IF Mutant = "open_before_flush"
                       THEN /\ cap' = None
                            /\ gate' = None
                            /\ pc' = [pc EXCEPT ![self] = "a_ret"]
                       ELSE /\ pc' = [pc EXCEPT ![self] = "a_open"]
                            /\ UNCHANGED << gate, cap >>
                 /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                 nxio, space, kept, mtx, cs, latched, acked, 
                                 start, finish, finished, badWrite, badRead, 
                                 stack, e, b, c, todo, pg, top, from, to, stop, 
                                 at, who, todoR, eR, pos, seen >>

a_open(self) == /\ pc[self] = "a_open"
                /\ mtx = None /\ nxio >= stop[self]
                /\ cap' = None
                /\ gate' = None
                /\ pc' = [pc EXCEPT ![self] = "a_ret"]
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                nxio, space, kept, mtx, cs, latched, long, 
                                acked, start, finish, finished, badWrite, 
                                badRead, stack, e, b, c, todo, pg, top, from, 
                                to, stop, at, who, todoR, eR, pos, seen >>

a_ret(self) == /\ pc[self] = "a_ret"
               /\ finished' = (finished \cup {self})
               /\ pc' = [pc EXCEPT ![self] = Head(stack[self]).pc]
               /\ from' = [from EXCEPT ![self] = Head(stack[self]).from]
               /\ to' = [to EXCEPT ![self] = Head(stack[self]).to]
               /\ stop' = [stop EXCEPT ![self] = Head(stack[self]).stop]
               /\ at' = [at EXCEPT ![self] = Head(stack[self]).at]
               /\ stack' = [stack EXCEPT ![self] = Tail(stack[self])]
               /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                               nxio, space, kept, mtx, cs, gate, latched, long, 
                               cap, acked, start, finish, badWrite, badRead, e, 
                               b, c, todo, pg, top, who, todoR, eR, pos, seen >>

append(self) == a_reserve(self) \/ a_piece(self) \/ a_slot(self)
                   \/ a_publish(self) \/ a_publish2(self) \/ a_wait(self)
                   \/ a_unit(self) \/ a_done(self) \/ a_whole(self)
                   \/ a_open(self) \/ a_ret(self)

w_latch(self) == /\ pc[self] = "w_latch"
                 /\ latched' = (latched \cup {self})
                 /\ pc' = [pc EXCEPT ![self] = "w_append"]
                 /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                 nxio, space, kept, mtx, cs, gate, long, cap, 
                                 acked, start, finish, finished, badWrite, 
                                 badRead, stack, e, b, c, todo, pg, top, from, 
                                 to, stop, at, who, todoR, eR, pos, seen >>

w_append(self) == /\ pc[self] = "w_append"
                  /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "append",
                                                           pc        |->  "w_unlatch",
                                                           from      |->  from[self],
                                                           to        |->  to[self],
                                                           stop      |->  stop[self],
                                                           at        |->  at[self] ] >>
                                                       \o stack[self]]
                  /\ from' = [from EXCEPT ![self] = 0]
                  /\ to' = [to EXCEPT ![self] = 0]
                  /\ stop' = [stop EXCEPT ![self] = 0]
                  /\ at' = [at EXCEPT ![self] = 0]
                  /\ pc' = [pc EXCEPT ![self] = "a_reserve"]
                  /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                  nxio, space, kept, mtx, cs, gate, latched, 
                                  long, cap, acked, start, finish, finished, 
                                  badWrite, badRead, e, b, c, todo, pg, top, 
                                  who, todoR, eR, pos, seen >>

w_unlatch(self) == /\ pc[self] = "w_unlatch"
                   /\ latched' = latched \ {self}
                   /\ pc' = [pc EXCEPT ![self] = "w_commit"]
                   /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                   nxio, space, kept, mtx, cs, gate, long, cap, 
                                   acked, start, finish, finished, badWrite, 
                                   badRead, stack, e, b, c, todo, pg, top, 
                                   from, to, stop, at, who, todoR, eR, pos, 
                                   seen >>

w_commit(self) == /\ pc[self] = "w_commit"
                  /\ nxio >= finish[self] \/ Mutant = "ack_at_copy"
                  /\ acked' = (acked \cup {self})
                  /\ pc' = [pc EXCEPT ![self] = "Done"]
                  /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                  nxio, space, kept, mtx, cs, gate, latched, 
                                  long, cap, start, finish, finished, badWrite, 
                                  badRead, stack, e, b, c, todo, pg, top, from, 
                                  to, stop, at, who, todoR, eR, pos, seen >>

w(self) == w_latch(self) \/ w_append(self) \/ w_unlatch(self)
              \/ w_commit(self)

k_cs(self) == /\ pc[self] = "k_cs"
              /\ cs = None
              /\ cs' = self
              /\ pc' = [pc EXCEPT ![self] = "k_append"]
              /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, nxio, 
                              space, kept, mtx, gate, latched, long, cap, 
                              acked, start, finish, finished, badWrite, 
                              badRead, stack, e, b, c, todo, pg, top, from, to, 
                              stop, at, who, todoR, eR, pos, seen >>

k_append(self) == /\ pc[self] = "k_append"
                  /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "append",
                                                           pc        |->  "k_flush",
                                                           from      |->  from[self],
                                                           to        |->  to[self],
                                                           stop      |->  stop[self],
                                                           at        |->  at[self] ] >>
                                                       \o stack[self]]
                  /\ from' = [from EXCEPT ![self] = 0]
                  /\ to' = [to EXCEPT ![self] = 0]
                  /\ stop' = [stop EXCEPT ![self] = 0]
                  /\ at' = [at EXCEPT ![self] = 0]
                  /\ pc' = [pc EXCEPT ![self] = "a_reserve"]
                  /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                  nxio, space, kept, mtx, cs, gate, latched, 
                                  long, cap, acked, start, finish, finished, 
                                  badWrite, badRead, e, b, c, todo, pg, top, 
                                  who, todoR, eR, pos, seen >>

k_flush(self) == /\ pc[self] = "k_flush"
                 /\ stack' = [stack EXCEPT ![self] = << [ procedure |->  "flush",
                                                          pc        |->  "k_out",
                                                          e         |->  e[self],
                                                          b         |->  b[self],
                                                          c         |->  c[self],
                                                          todo      |->  todo[self],
                                                          pg        |->  pg[self],
                                                          top       |->  top[self] ] >>
                                                      \o stack[self]]
                 /\ e' = [e EXCEPT ![self] = 0]
                 /\ b' = [b EXCEPT ![self] = None]
                 /\ c' = [c EXCEPT ![self] = 0]
                 /\ todo' = [todo EXCEPT ![self] = {}]
                 /\ pg' = [pg EXCEPT ![self] = 0]
                 /\ top' = [top EXCEPT ![self] = 0]
                 /\ pc' = [pc EXCEPT ![self] = "f_sample"]
                 /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                 nxio, space, kept, mtx, cs, gate, latched, 
                                 long, cap, acked, start, finish, finished, 
                                 badWrite, badRead, from, to, stop, at, who, 
                                 todoR, eR, pos, seen >>

k_out(self) == /\ pc[self] = "k_out"
               /\ IF nxio < finish[self]
                     THEN /\ pc' = [pc EXCEPT ![self] = "k_flush"]
                     ELSE /\ pc' = [pc EXCEPT ![self] = "k_exit"]
               /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                               nxio, space, kept, mtx, cs, gate, latched, long, 
                               cap, acked, start, finish, finished, badWrite, 
                               badRead, stack, e, b, c, todo, pg, top, from, 
                               to, stop, at, who, todoR, eR, pos, seen >>

k_exit(self) == /\ pc[self] = "k_exit"
                /\ cs' = None
                /\ pc' = [pc EXCEPT ![self] = "Done"]
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                nxio, space, kept, mtx, gate, latched, long, 
                                cap, acked, start, finish, finished, badWrite, 
                                badRead, stack, e, b, c, todo, pg, top, from, 
                                to, stop, at, who, todoR, eR, pos, seen >>

k(self) == k_cs(self) \/ k_append(self) \/ k_flush(self) \/ k_out(self)
              \/ k_exit(self)

d_loop == /\ pc[FD] = "d_loop"
          /\ IF ~(finished = Threads /\ nxio = prior)
                THEN /\ pc' = [pc EXCEPT ![FD] = "d_cs"]
                ELSE /\ pc' = [pc EXCEPT ![FD] = "Done"]
          /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, nxio, 
                          space, kept, mtx, cs, gate, latched, long, cap, 
                          acked, start, finish, finished, badWrite, badRead, 
                          stack, e, b, c, todo, pg, top, from, to, stop, at, 
                          who, todoR, eR, pos, seen >>

d_cs == /\ pc[FD] = "d_cs"
        /\ cs = None /\ (Mutant # "flush_needs_latch" \/ latched = {})
        /\ cs' = FD
        /\ pc' = [pc EXCEPT ![FD] = "d_flush"]
        /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, nxio, 
                        space, kept, mtx, gate, latched, long, cap, acked, 
                        start, finish, finished, badWrite, badRead, stack, e, 
                        b, c, todo, pg, top, from, to, stop, at, who, todoR, 
                        eR, pos, seen >>

d_flush == /\ pc[FD] = "d_flush"
           /\ stack' = [stack EXCEPT ![FD] = << [ procedure |->  "flush",
                                                  pc        |->  "d_out",
                                                  e         |->  e[FD],
                                                  b         |->  b[FD],
                                                  c         |->  c[FD],
                                                  todo      |->  todo[FD],
                                                  pg        |->  pg[FD],
                                                  top       |->  top[FD] ] >>
                                              \o stack[FD]]
           /\ e' = [e EXCEPT ![FD] = 0]
           /\ b' = [b EXCEPT ![FD] = None]
           /\ c' = [c EXCEPT ![FD] = 0]
           /\ todo' = [todo EXCEPT ![FD] = {}]
           /\ pg' = [pg EXCEPT ![FD] = 0]
           /\ top' = [top EXCEPT ![FD] = 0]
           /\ pc' = [pc EXCEPT ![FD] = "f_sample"]
           /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, nxio, 
                           space, kept, mtx, cs, gate, latched, long, cap, 
                           acked, start, finish, finished, badWrite, badRead, 
                           from, to, stop, at, who, todoR, eR, pos, seen >>

d_out == /\ pc[FD] = "d_out"
         /\ cs' = None
         /\ pc' = [pc EXCEPT ![FD] = "d_loop"]
         /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, nxio, 
                         space, kept, mtx, gate, latched, long, cap, acked, 
                         start, finish, finished, badWrite, badRead, stack, e, 
                         b, c, todo, pg, top, from, to, stop, at, who, todoR, 
                         eR, pos, seen >>

d == d_loop \/ d_cs \/ d_flush \/ d_out

r_pick(self) == /\ pc[self] = "r_pick"
                /\ \/ /\ \E t \in {x \in Threads : start[x] # None /\ start[x] < prior}:
                           who' = [who EXCEPT ![self] = t]
                      /\ pc' = [pc EXCEPT ![self] = "r_prior"]
                   \/ /\ pc' = [pc EXCEPT ![self] = "r_end"]
                      /\ who' = who
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                nxio, space, kept, mtx, cs, gate, latched, 
                                long, cap, acked, start, finish, finished, 
                                badWrite, badRead, stack, e, b, c, todo, pg, 
                                top, from, to, stop, at, todoR, eR, pos, seen >>

r_prior(self) == /\ pc[self] = "r_prior"
                 /\ eR' = [eR EXCEPT ![self] = prior]
                 /\ todoR' = [todoR EXCEPT ![self] = Threads]
                 /\ pc' = [pc EXCEPT ![self] = "r_cap"]
                 /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                 nxio, space, kept, mtx, cs, gate, latched, 
                                 long, cap, acked, start, finish, finished, 
                                 badWrite, badRead, stack, e, b, c, todo, pg, 
                                 top, from, to, stop, at, who, pos, seen >>

r_cap(self) == /\ pc[self] = "r_cap"
               /\ IF cap # None
                     THEN /\ eR' = [eR EXCEPT ![self] = Min2(eR[self], cap)]
                     ELSE /\ TRUE
                          /\ eR' = eR
               /\ pc' = [pc EXCEPT ![self] = "r_scan"]
               /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                               nxio, space, kept, mtx, cs, gate, latched, long, 
                               cap, acked, start, finish, finished, badWrite, 
                               badRead, stack, e, b, c, todo, pg, top, from, 
                               to, stop, at, who, todoR, pos, seen >>

r_scan(self) == /\ pc[self] = "r_scan"
                /\ IF todoR[self] # {}
                      THEN /\ \E t \in todoR[self]:
                                /\ IF slot[t] # None
                                      THEN /\ eR' = [eR EXCEPT ![self] = Min2(eR[self], slot[t])]
                                      ELSE /\ TRUE
                                           /\ eR' = eR
                                /\ todoR' = [todoR EXCEPT ![self] = todoR[self] \ {t}]
                           /\ pc' = [pc EXCEPT ![self] = "r_scan"]
                      ELSE /\ IF eR[self] <= start[who[self]] /\ Mutant # "reader_no_wait"
                                 THEN /\ pc' = [pc EXCEPT ![self] = "r_prior"]
                                 ELSE /\ pc' = [pc EXCEPT ![self] = "r_found"]
                           /\ UNCHANGED << todoR, eR >>
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                nxio, space, kept, mtx, cs, gate, latched, 
                                long, cap, acked, start, finish, finished, 
                                badWrite, badRead, stack, e, b, c, todo, pg, 
                                top, from, to, stop, at, who, pos, seen >>

r_found(self) == /\ pc[self] = "r_found"
                 /\ pos' = [pos EXCEPT ![self] = start[who[self]]]
                 /\ pc' = [pc EXCEPT ![self] = "r_tag"]
                 /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                 nxio, space, kept, mtx, cs, gate, latched, 
                                 long, cap, acked, start, finish, finished, 
                                 badWrite, badRead, stack, e, b, c, todo, pg, 
                                 top, from, to, stop, at, who, todoR, eR, seen >>

r_tag(self) == /\ pc[self] = "r_tag"
               /\ IF tag[SlotOf(PageOf(pos[self]))] # PageOf(pos[self])
                     THEN /\ pc' = [pc EXCEPT ![self] = "r_disk"]
                     ELSE /\ pc' = [pc EXCEPT ![self] = "r_read"]
               /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                               nxio, space, kept, mtx, cs, gate, latched, long, 
                               cap, acked, start, finish, finished, badWrite, 
                               badRead, stack, e, b, c, todo, pg, top, from, 
                               to, stop, at, who, todoR, eR, pos, seen >>

r_read(self) == /\ pc[self] = "r_read"
                /\ seen' = [seen EXCEPT ![self] = buf[SlotOf(PageOf(pos[self]))][pos[self] % U]]
                /\ pc' = [pc EXCEPT ![self] = "r_again"]
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                nxio, space, kept, mtx, cs, gate, latched, 
                                long, cap, acked, start, finish, finished, 
                                badWrite, badRead, stack, e, b, c, todo, pg, 
                                top, from, to, stop, at, who, todoR, eR, pos >>

r_again(self) == /\ pc[self] = "r_again"
                 /\ IF Mutant # "reader_no_recheck" /\ tag[SlotOf(PageOf(pos[self]))] # PageOf(pos[self])
                       THEN /\ pc' = [pc EXCEPT ![self] = "r_disk"]
                            /\ UNCHANGED badRead
                       ELSE /\ badRead' = (badRead \/ seen[self] # who[self])
                            /\ pc' = [pc EXCEPT ![self] = "r_end"]
                 /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                 nxio, space, kept, mtx, cs, gate, latched, 
                                 long, cap, acked, start, finish, finished, 
                                 badWrite, stack, e, b, c, todo, pg, top, from, 
                                 to, stop, at, who, todoR, eR, pos, seen >>

r_disk(self) == /\ pc[self] = "r_disk"
                /\ badRead' = (badRead \/ disk[pos[self]] # who[self])
                /\ pc' = [pc EXCEPT ![self] = "r_end"]
                /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                                nxio, space, kept, mtx, cs, gate, latched, 
                                long, cap, acked, start, finish, finished, 
                                badWrite, stack, e, b, c, todo, pg, top, from, 
                                to, stop, at, who, todoR, eR, pos, seen >>

r_end(self) == /\ pc[self] = "r_end"
               /\ TRUE
               /\ pc' = [pc EXCEPT ![self] = "Done"]
               /\ UNCHANGED << prior, slot, buf, tag, owner, starts, disk, 
                               nxio, space, kept, mtx, cs, gate, latched, long, 
                               cap, acked, start, finish, finished, badWrite, 
                               badRead, stack, e, b, c, todo, pg, top, from, 
                               to, stop, at, who, todoR, eR, pos, seen >>

r(self) == r_pick(self) \/ r_prior(self) \/ r_cap(self) \/ r_scan(self)
              \/ r_found(self) \/ r_tag(self) \/ r_read(self)
              \/ r_again(self) \/ r_disk(self) \/ r_end(self)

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
        /\ \A self \in Ckpts : WF_vars(k(self)) /\ WF_vars(append(self)) /\ WF_vars(flush(self))
        /\ WF_vars(d) /\ WF_vars(flush(FD))

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION

LenSmall(t) == CASE t = 1 -> 1 [] t = 2 -> 3 [] t = 3 -> 2 [] OTHER -> 1
LenTwo(t) == 2
LenLong(t) == CASE t = 1 -> 1 [] t = 2 -> 7 [] t = 3 -> 2 [] OTHER -> 1

Finishes == <>(acked = Writers /\ finished = Threads)
NotLongReused == ~(kept.page # None /\ tag[SlotOf(kept.page)] # kept.page)
\* the flush ended at a hole although a record behind it is whole
NotHoleSkipped == ~(\E t, o \in Threads : slot[t] # None /\ nxio = slot[t] /\ nxio > 0 /\ o \in finished /\ start[o] > start[t])
NotParallel == ~(\E t, o \in Threads : t # o /\ pc[t] = "a_unit" /\ pc[o] = "a_unit")
NotWaitedForSpace == ~(\E t \in Writers : pc[t] = "a_reserve" /\ gate = None /\ ~HasSpace(prior + RecLen(t), space))
NotReadDisk == Reader => pc[RD] # "r_disk"
=============================================================================
