------------------------------ MODULE MailWait ------------------------------
(* A log record that is made and not appended (reason D3): the shard workers of an index build make records, only the
   leader appends them. The log is a row of places: FALSE is reserved and not copied, TRUE is whole. The flush gives
   places back up to the first FALSE. The question: can a made record keep the space that somebody waits for? *)
EXTENDS Integers, Sequences, FiniteSets, TLC

CONSTANTS Workers,       \* shard workers
          Mails,         \* records that each worker makes
          Box,           \* mails that the mailbox holds
          Cap,           \* places of the log page buffer
          Allocs,        \* records that the leader logs for itself: the allocation of pages
          Rows,          \* records of a transaction beside the build
          Mutant

LD == 100                \* the leader
WR == 101                \* another transaction
FL == 102                \* the flush
Free == 0

(* --algorithm MailWait {
variables
  log = << >>;                                \* the places from the start of the log
  durable = 0;                                \* places that the flush gave back
  box = << >>;                                \* mails: the worker, and the place when the mutant took one
  page = [w \in Workers |-> Free];            \* latch of the leaf page that the worker fills
  finished = {};
  taken = 0;

define {
  HasSpace == Len(log) - durable < Cap
  AllMails == Cardinality(Workers) * Mails
  BoundedBox == Len(box) <= Box
  BoundedLog == Len(log) - durable <= Cap
}

fair process (w \in Workers)
  variables made = 0; place = 0;
{
 w_page: page[self] := self;
 \* dead-ok: the branch of a mutant
 w_make:                                      \* a copy in the memory of the worker; it has no address yet
  while (made < Mails) {
    if (Mutant = "place_when_made") { await HasSpace; log := Append(log, FALSE); place := Len(log) };
   w_post:                                    \* waits for the mailbox with the latch of its page
    await Len(box) < Box;
    box := Append(box, [from |-> self, at |-> place]);
    made := made + 1 };
 w_end: page[self] := Free; finished := finished \cup {self}
}

fair process (l = LD)
  variables mail = [from |-> 0, at |-> 0]; own = 0; at = 0;
{
 l_loop:
  while (taken < AllMails \/ own < Allocs) {
    either {
      await box # << >>;
      mail := Head(box); box := Tail(box); taken := taken + 1;
     l_fix:                                   \* the mailed page is a finished one: its worker let it go before the mail
      await Mutant # "page_of_worker" \/ page[mail.from] = Free;
     \* dead-ok: the branch of a mutant
     l_place:
      if (Mutant = "place_when_made") { log[mail.at] := TRUE; goto l_loop }
      else { await HasSpace; log := Append(log, FALSE); at := Len(log) };
     l_copy: log[at] := TRUE
    } or {
      await own < Allocs; own := own + 1;
     l_own: await HasSpace; log := Append(log, FALSE); at := Len(log);
     l_ownc: log[at] := TRUE } };
 l_end: finished := finished \cup {LD}
}

fair process (x = WR)
  variables rows = 0; atx = 0;
{
 x_loop:
  while (rows < Rows) {
    await HasSpace; log := Append(log, FALSE); atx := Len(log); rows := rows + 1;
   x_copy: log[atx] := TRUE };
 x_end: finished := finished \cup {WR}
}

fair process (f = FL)
{
 f_loop:
  while (~(finished = Workers \cup {LD, WR} /\ durable = Len(log))) {
    await durable < Len(log) /\ log[durable + 1];
    durable := durable + 1 }
}
} *)
\* BEGIN TRANSLATION
VARIABLES log, durable, box, page, finished, taken, pc

(* define statement *)
HasSpace == Len(log) - durable < Cap
AllMails == Cardinality(Workers) * Mails
BoundedBox == Len(box) <= Box
BoundedLog == Len(log) - durable <= Cap

VARIABLES made, place, mail, own, at, rows, atx

vars == << log, durable, box, page, finished, taken, pc, made, place, mail, 
           own, at, rows, atx >>

ProcSet == (Workers) \cup {LD} \cup {WR} \cup {FL}

Init == (* Global variables *)
        /\ log = << >>
        /\ durable = 0
        /\ box = << >>
        /\ page = [w \in Workers |-> Free]
        /\ finished = {}
        /\ taken = 0
        (* Process w *)
        /\ made = [self \in Workers |-> 0]
        /\ place = [self \in Workers |-> 0]
        (* Process l *)
        /\ mail = [from |-> 0, at |-> 0]
        /\ own = 0
        /\ at = 0
        (* Process x *)
        /\ rows = 0
        /\ atx = 0
        /\ pc = [self \in ProcSet |-> CASE self \in Workers -> "w_page"
                                        [] self = LD -> "l_loop"
                                        [] self = WR -> "x_loop"
                                        [] self = FL -> "f_loop"]

w_page(self) == /\ pc[self] = "w_page"
                /\ page' = [page EXCEPT ![self] = self]
                /\ pc' = [pc EXCEPT ![self] = "w_make"]
                /\ UNCHANGED << log, durable, box, finished, taken, made, 
                                place, mail, own, at, rows, atx >>

w_make(self) == /\ pc[self] = "w_make"
                /\ IF made[self] < Mails
                      THEN /\ IF Mutant = "place_when_made"
                                 THEN /\ HasSpace
                                      /\ log' = Append(log, FALSE)
                                      /\ place' = [place EXCEPT ![self] = Len(log')]
                                 ELSE /\ TRUE
                                      /\ UNCHANGED << log, place >>
                           /\ pc' = [pc EXCEPT ![self] = "w_post"]
                      ELSE /\ pc' = [pc EXCEPT ![self] = "w_end"]
                           /\ UNCHANGED << log, place >>
                /\ UNCHANGED << durable, box, page, finished, taken, made, 
                                mail, own, at, rows, atx >>

w_post(self) == /\ pc[self] = "w_post"
                /\ Len(box) < Box
                /\ box' = Append(box, [from |-> self, at |-> place[self]])
                /\ made' = [made EXCEPT ![self] = made[self] + 1]
                /\ pc' = [pc EXCEPT ![self] = "w_make"]
                /\ UNCHANGED << log, durable, page, finished, taken, place, 
                                mail, own, at, rows, atx >>

w_end(self) == /\ pc[self] = "w_end"
               /\ page' = [page EXCEPT ![self] = Free]
               /\ finished' = (finished \cup {self})
               /\ pc' = [pc EXCEPT ![self] = "Done"]
               /\ UNCHANGED << log, durable, box, taken, made, place, mail, 
                               own, at, rows, atx >>

w(self) == w_page(self) \/ w_make(self) \/ w_post(self) \/ w_end(self)

l_loop == /\ pc[LD] = "l_loop"
          /\ IF taken < AllMails \/ own < Allocs
                THEN /\ \/ /\ box # << >>
                           /\ mail' = Head(box)
                           /\ box' = Tail(box)
                           /\ taken' = taken + 1
                           /\ pc' = [pc EXCEPT ![LD] = "l_fix"]
                           /\ own' = own
                        \/ /\ own < Allocs
                           /\ own' = own + 1
                           /\ pc' = [pc EXCEPT ![LD] = "l_own"]
                           /\ UNCHANGED <<box, taken, mail>>
                ELSE /\ pc' = [pc EXCEPT ![LD] = "l_end"]
                     /\ UNCHANGED << box, taken, mail, own >>
          /\ UNCHANGED << log, durable, page, finished, made, place, at, rows, 
                          atx >>

l_fix == /\ pc[LD] = "l_fix"
         /\ Mutant # "page_of_worker" \/ page[mail.from] = Free
         /\ pc' = [pc EXCEPT ![LD] = "l_place"]
         /\ UNCHANGED << log, durable, box, page, finished, taken, made, place, 
                         mail, own, at, rows, atx >>

l_place == /\ pc[LD] = "l_place"
           /\ IF Mutant = "place_when_made"
                 THEN /\ log' = [log EXCEPT ![mail.at] = TRUE]
                      /\ pc' = [pc EXCEPT ![LD] = "l_loop"]
                      /\ at' = at
                 ELSE /\ HasSpace
                      /\ log' = Append(log, FALSE)
                      /\ at' = Len(log')
                      /\ pc' = [pc EXCEPT ![LD] = "l_copy"]
           /\ UNCHANGED << durable, box, page, finished, taken, made, place, 
                           mail, own, rows, atx >>

l_copy == /\ pc[LD] = "l_copy"
          /\ log' = [log EXCEPT ![at] = TRUE]
          /\ pc' = [pc EXCEPT ![LD] = "l_loop"]
          /\ UNCHANGED << durable, box, page, finished, taken, made, place, 
                          mail, own, at, rows, atx >>

l_own == /\ pc[LD] = "l_own"
         /\ HasSpace
         /\ log' = Append(log, FALSE)
         /\ at' = Len(log')
         /\ pc' = [pc EXCEPT ![LD] = "l_ownc"]
         /\ UNCHANGED << durable, box, page, finished, taken, made, place, 
                         mail, own, rows, atx >>

l_ownc == /\ pc[LD] = "l_ownc"
          /\ log' = [log EXCEPT ![at] = TRUE]
          /\ pc' = [pc EXCEPT ![LD] = "l_loop"]
          /\ UNCHANGED << durable, box, page, finished, taken, made, place, 
                          mail, own, at, rows, atx >>

l_end == /\ pc[LD] = "l_end"
         /\ finished' = (finished \cup {LD})
         /\ pc' = [pc EXCEPT ![LD] = "Done"]
         /\ UNCHANGED << log, durable, box, page, taken, made, place, mail, 
                         own, at, rows, atx >>

l == l_loop \/ l_fix \/ l_place \/ l_copy \/ l_own \/ l_ownc \/ l_end

x_loop == /\ pc[WR] = "x_loop"
          /\ IF rows < Rows
                THEN /\ HasSpace
                     /\ log' = Append(log, FALSE)
                     /\ atx' = Len(log')
                     /\ rows' = rows + 1
                     /\ pc' = [pc EXCEPT ![WR] = "x_copy"]
                ELSE /\ pc' = [pc EXCEPT ![WR] = "x_end"]
                     /\ UNCHANGED << log, rows, atx >>
          /\ UNCHANGED << durable, box, page, finished, taken, made, place, 
                          mail, own, at >>

x_copy == /\ pc[WR] = "x_copy"
          /\ log' = [log EXCEPT ![atx] = TRUE]
          /\ pc' = [pc EXCEPT ![WR] = "x_loop"]
          /\ UNCHANGED << durable, box, page, finished, taken, made, place, 
                          mail, own, at, rows, atx >>

x_end == /\ pc[WR] = "x_end"
         /\ finished' = (finished \cup {WR})
         /\ pc' = [pc EXCEPT ![WR] = "Done"]
         /\ UNCHANGED << log, durable, box, page, taken, made, place, mail, 
                         own, at, rows, atx >>

x == x_loop \/ x_copy \/ x_end

f_loop == /\ pc[FL] = "f_loop"
          /\ IF ~(finished = Workers \cup {LD, WR} /\ durable = Len(log))
                THEN /\ durable < Len(log) /\ log[durable + 1]
                     /\ durable' = durable + 1
                     /\ pc' = [pc EXCEPT ![FL] = "f_loop"]
                ELSE /\ pc' = [pc EXCEPT ![FL] = "Done"]
                     /\ UNCHANGED durable
          /\ UNCHANGED << log, box, page, finished, taken, made, place, mail, 
                          own, at, rows, atx >>

f == f_loop

(* Allow infinite stuttering to prevent deadlock on termination. *)
Terminating == /\ \A self \in ProcSet: pc[self] = "Done"
               /\ UNCHANGED vars

Next == l \/ x \/ f
           \/ (\E self \in Workers: w(self))
           \/ Terminating

Spec == /\ Init /\ [][Next]_vars
        /\ \A self \in Workers : WF_vars(w(self))
        /\ WF_vars(l)
        /\ WF_vars(x)
        /\ WF_vars(f)

Termination == <>(\A self \in ProcSet: pc[self] = "Done")

\* END TRANSLATION
Done == <>(finished = Workers \cup {LD, WR} /\ durable = Len(log))
NotBoxFull == ~(Len(box) = Box /\ \E i \in Workers : pc[i] = "w_post")
NotLeaderWaits == ~(pc[LD] \in {"l_place", "l_own"} /\ ~HasSpace /\ Len(box) = Box)
=============================================================================
