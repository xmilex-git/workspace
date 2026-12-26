--------------------------- MODULE LogChunkWait ---------------------------
(* A thread that must write a log record while the system gives no memory: it drains the prior list itself and takes a chunk
   that comes back, or a spare one for a single record. The mapping of a new chunk is always refused here: the NC chunks are
   all there is. A thread for which one more drain would change nothing has no step, so threads that wait for each other for
   ever are a deadlock of the model. MAP.md names the code of every action. *)
EXTENDS Integers, Sequences, FiniteSets

CONSTANTS Mods,         \* threads that change a page and log it
          Leader,       \* one of Mods: it also appends the records of the mailbox
          NC,           \* chunks
          NSpare,       \* free chunks that only a thread that waits takes
          Cap,          \* records that fit into one chunk
          NRec,         \* records of each modifier
          NMail,        \* records of the index worker
          Mutant

VARIABLES cst,          \* chunk -> "free" | "open" | "closed" | "limbo"
          cut, out,     \* chunk -> records cut in this life; records not given back yet
          open,         \* thread -> its open chunk, 0 = none
          hand,         \* thread -> chunk of the record in its hand, 0 = none
          list,         \* the prior list: the chunk of each record
          dl,           \* thread -> what its drain has still to give back
          mail,         \* records of the worker that the leader has not appended
          cs, prior,    \* holders of LOG_CS and prior_lsa_mutex
          latch,        \* page -> holder of its latch; the leader and the page flush share page 1
          pc, left,
          pinned, npin, \* a reader of the in-flight window
          unlogged,     \* a page was changed without its record
          usedSpare     \* witness

vars == <<cst, cut, out, open, hand, list, dl, mail, cs, prior, latch, pc, left, pinned, npin, unlogged, usedSpare>>

Chunks == 1 .. NC
Threads == Mods \cup {"F", "C", "W"}    \* F flushes a data page, C is the checkpoint, W the worker of an index build
Free == {c \in Chunks : cst[c] = "free"}
None == "none"

Init ==
  /\ cst = [c \in Chunks |-> "free"] /\ cut = [c \in Chunks |-> 0] /\ out = [c \in Chunks |-> 0]
  /\ open = [t \in Threads |-> 0] /\ hand = [t \in Threads |-> 0] /\ dl = [t \in Threads |-> <<>>]
  /\ list = <<>> /\ mail = <<>>
  /\ cs = None /\ prior = None /\ latch = [p \in 1 .. 2 |-> None]
  /\ pc = [t \in Threads |-> "idle"]
  /\ left = [t \in Threads |-> IF t \in Mods THEN NRec ELSE IF t = "W" THEN NMail ELSE 1]
  /\ pinned = FALSE /\ npin = 0
  /\ unlogged = FALSE /\ usedSpare = FALSE

Page(t) == IF t \in {Leader, "F"} THEN 1 ELSE 2
\* dead-ok: TLC reports the operator, not its uses
Goto(t, l) == pc' = [pc EXCEPT ![t] = l]
\* dead-ok: 0 only in a mutant
SpareKept == IF Mutant = "no-spare" THEN 0 ELSE NSpare
\* dead-ok: the branch of a mutant
CanWait(t) == t \in Mods \cup {"W"} \/ (t = "C" /\ Mutant = "checkpoint-waits")
\* dead-ok: the branch of a mutant
TakesSpare(t) == t # "W" \/ Mutant = "worker-waits"

\* what a chunk is after the owner closed it, or a record of it came back
After(c, st, n) == IF st = "closed" /\ (n = 0 \/ Mutant = "early-reuse") THEN "limbo" ELSE st

(* ------------------------------------------------ the modifier *)
Latch(t) ==
  /\ t \in Mods \cup {"F"} /\ pc[t] = "idle" /\ left[t] > 0 /\ latch[Page(t)] = None
  /\ latch' = [latch EXCEPT ![Page(t)] = t]
  /\ Goto(t, IF t = "F" THEN "wcs" ELSE "alloc")
  /\ UNCHANGED <<cst, cut, out, open, hand, list, dl, mail, cs, prior, left, pinned, npin, unlogged, usedSpare>>

\* log_prior_node_alloc (): from the open chunk, else that one is closed and a free chunk beyond the spare ones is opened
Alloc(t) ==
  /\ pc[t] = "alloc"
  /\ LET o == open[t]
         room == o # 0 /\ cut[o] < Cap
         closed == IF o # 0 /\ ~room THEN [cst EXCEPT ![o] = After(o, "closed", out[o])] ELSE cst
     IN IF room
            \* dead-ok: Cap = 1 in the main cfg; scale-1 and scale-2 reach it
          THEN /\ cut' = [cut EXCEPT ![o] = @ + 1] /\ out' = [out EXCEPT ![o] = @ + 1]
               /\ hand' = [hand EXCEPT ![t] = o] /\ Goto(t, "made")
               /\ UNCHANGED <<cst, open, unlogged>>
          ELSE IF Cardinality(Free) > SpareKept
            THEN \E c \in Free :
                   /\ cst' = [closed EXCEPT ![c] = "open"]
                   /\ cut' = [cut EXCEPT ![c] = 1] /\ out' = [out EXCEPT ![c] = 1]
                   /\ open' = [open EXCEPT ![t] = c] /\ hand' = [hand EXCEPT ![t] = c]
                   /\ Goto(t, "made") /\ UNCHANGED unlogged
            ELSE /\ cst' = closed /\ open' = [open EXCEPT ![t] = 0]
                 /\ IF CanWait(t) /\ Mutant # "silent-null"
                      THEN Goto(t, "wcs") /\ UNCHANGED unlogged
                      ELSE Goto(t, "failed") /\ unlogged' = (unlogged \/ t \in Mods)
                 /\ UNCHANGED <<cut, out, hand>>
  /\ UNCHANGED <<list, dl, mail, cs, prior, latch, left, pinned, npin, usedSpare>>

\* log_prior_chunk_wait (): after its own drain a regular chunk stays open, a spare one is closed with its single record
Retry(t) ==
  /\ pc[t] = "try"
  \* dead-ok: a regular chunk after a drain: the main cfg reaches it, the scale cfgs have fewer chunks
  /\ IF Cardinality(Free) > SpareKept
       THEN \E c \in Free :
              /\ cst' = [cst EXCEPT ![c] = "open"]
              /\ cut' = [cut EXCEPT ![c] = 1] /\ out' = [out EXCEPT ![c] = 1]
              /\ open' = [open EXCEPT ![t] = c] /\ hand' = [hand EXCEPT ![t] = c]
              /\ Goto(t, "made") /\ UNCHANGED usedSpare
       ELSE IF Free # {} /\ TakesSpare(t)
         THEN \E c \in Free :
                /\ cst' = [cst EXCEPT ![c] = IF Mutant = "keep-spare" THEN "open" ELSE "closed"]
                /\ open' = [open EXCEPT ![t] = IF Mutant = "keep-spare" THEN c ELSE 0]
                /\ cut' = [cut EXCEPT ![c] = 1] /\ out' = [out EXCEPT ![c] = 1]
                /\ hand' = [hand EXCEPT ![t] = c]
                /\ Goto(t, "made") /\ usedSpare' = TRUE
         ELSE Goto(t, "wcs") /\ UNCHANGED <<cst, cut, out, open, hand, usedSpare>>
  /\ UNCHANGED <<list, dl, mail, cs, prior, latch, left, pinned, npin, unlogged>>

\* LOG_PRIOR_WAIT_OR_FAIL: the worker stops after some drains, at any time in the model
GiveUp ==
  /\ pc["W"] = "wcs" /\ Mutant # "worker-waits" /\ Goto("W", "failed")
  /\ UNCHANGED <<cst, cut, out, open, hand, list, dl, mail, cs, prior, latch, left, pinned, npin, unlogged, usedSpare>>

Append1(t) ==           \* prior_lsa_next_record ()
  /\ t \in Mods /\ pc[t] = "made" /\ prior = None
  /\ list' = Append(list, hand[t]) /\ hand' = [hand EXCEPT ![t] = 0]
  /\ Goto(t, "unlatch")
  /\ UNCHANGED <<cst, cut, out, open, dl, mail, cs, prior, latch, left, pinned, npin, unlogged, usedSpare>>

Unlatch(t) ==
  /\ pc[t] \in {"unlatch", "failed"} /\ t \in Mods \cup {"F"}
  /\ latch' = [latch EXCEPT ![Page(t)] = None] /\ left' = [left EXCEPT ![t] = @ - 1] /\ Goto(t, "idle")
  /\ UNCHANGED <<cst, cut, out, open, hand, list, dl, mail, cs, prior, pinned, npin, unlogged, usedSpare>>

(* ------------------------------------------------ the drain, by any thread *)
CanGain == list # <<>> \/ Free # {} \/ (~pinned /\ Mutant # "no-reclaim" /\ \E c \in Chunks : cst[c] = "limbo")

EnterCS(t) ==
  /\ pc[t] = "wcs" /\ cs \in {None, t} /\ (t = "F" \/ CanGain)
  /\ cs' = t /\ Goto(t, "take")
  /\ UNCHANGED <<cst, cut, out, open, hand, list, dl, mail, prior, latch, left, pinned, npin, unlogged, usedSpare>>

Take(t) ==
  /\ pc[t] = "take" /\ prior = None
  /\ dl' = [dl EXCEPT ![t] = list] /\ list' = <<>> /\ Goto(t, "give")
  /\ UNCHANGED <<cst, cut, out, open, hand, mail, cs, prior, latch, left, pinned, npin, unlogged, usedSpare>>

Give(t) ==
  /\ pc[t] = "give"
  /\ IF dl[t] # <<>>
       THEN LET c == Head(dl[t]) IN
              /\ (Mutant = "drain-needs-latch") => \A p \in 1 .. 2 : latch[p] \in {None, t}
              /\ out' = [out EXCEPT ![c] = @ - 1]
              /\ cst' = [cst EXCEPT ![c] = After(c, cst[c], out[c] - 1)]
              /\ dl' = [dl EXCEPT ![t] = Tail(@)]
              /\ UNCHANGED <<cs, pc>>
       ELSE /\ cs' = None /\ Goto(t, IF t = "F" THEN "unlatch" ELSE "reclaim")
            /\ UNCHANGED <<out, cst, dl>>
  /\ UNCHANGED <<cut, open, hand, list, mail, prior, latch, left, pinned, npin, unlogged, usedSpare>>

\* a pinned reader keeps every chunk that waits: coarser than the ids of the code, so it can only hold more
Reclaim(t) ==
  /\ pc[t] = "reclaim"
  /\ cst' = [c \in Chunks |-> IF cst[c] = "limbo" /\ ~pinned /\ Mutant # "no-reclaim" THEN "free" ELSE cst[c]]
  /\ Goto(t, "try")
  /\ UNCHANGED <<cut, out, open, hand, list, dl, mail, cs, prior, latch, left, pinned, npin, unlogged, usedSpare>>

(* ------------------------------------------------ the checkpoint: LOG_CS, then prior_lsa_mutex, then its record *)
CkptEnter ==
  /\ pc["C"] = "idle" /\ left["C"] > 0 /\ cs = None
  /\ cs' = "C" /\ Goto("C", "mutex")
  /\ UNCHANGED <<cst, cut, out, open, hand, list, dl, mail, prior, latch, left, pinned, npin, unlogged, usedSpare>>
CkptMutex ==
  /\ pc["C"] = "mutex" /\ prior = None
  /\ prior' = "C" /\ Goto("C", "alloc")
  /\ UNCHANGED <<cst, cut, out, open, hand, list, dl, mail, cs, latch, left, pinned, npin, unlogged, usedSpare>>
CkptEnd ==              \* appended with the mutex held, or given up: the next checkpoint tries again
  /\ pc["C"] \in {"made", "failed"}
  /\ list' = IF pc["C"] = "made" THEN Append(list, hand["C"]) ELSE list
  /\ hand' = [hand EXCEPT !["C"] = 0]
  /\ prior' = None /\ cs' = None
  /\ left' = [left EXCEPT !["C"] = @ - 1] /\ Goto("C", "idle")
  /\ UNCHANGED <<cst, cut, out, open, dl, mail, latch, pinned, npin, unlogged, usedSpare>>

(* ------------------------------------------------ the index build: the worker makes records, the leader appends them *)
WorkStart ==
  /\ pc["W"] = "idle" /\ left["W"] > 0
  /\ Goto("W", "alloc")
  /\ UNCHANGED <<cst, cut, out, open, hand, list, dl, mail, cs, prior, latch, left, pinned, npin, unlogged, usedSpare>>
Post ==                 \* bt_load_provider_post_mail (), or the build ends with an error
  /\ pc["W"] \in {"made", "failed"}
  /\ IF pc["W"] = "made"
       THEN mail' = Append(mail, hand["W"]) /\ left' = [left EXCEPT !["W"] = @ - 1]
       ELSE mail' = mail /\ left' = [left EXCEPT !["W"] = 0]
  /\ hand' = [hand EXCEPT !["W"] = 0] /\ Goto("W", "idle")
  /\ UNCHANGED <<cst, cut, out, open, list, dl, cs, prior, latch, pinned, npin, unlogged, usedSpare>>
MailAppend ==           \* bt_load_provider_drain_mail (): only between two records of its own
  /\ pc[Leader] = "idle" /\ mail # <<>> /\ prior = None
  /\ list' = Append(list, Head(mail)) /\ mail' = Tail(mail)
  /\ UNCHANGED <<cst, cut, out, open, hand, dl, cs, prior, latch, pc, left, pinned, npin, unlogged, usedSpare>>

(* ------------------------------------------------ the reader of the window *)
Pin == /\ ~pinned /\ npin < 1 /\ pinned' = TRUE /\ npin' = npin + 1
       /\ UNCHANGED <<cst, cut, out, open, hand, list, dl, mail, cs, prior, latch, pc, left, unlogged, usedSpare>>
Unpin == /\ pinned /\ pinned' = FALSE
         /\ UNCHANGED <<cst, cut, out, open, hand, list, dl, mail, cs, prior, latch, pc, left, npin, unlogged, usedSpare>>

Step(t) == Alloc(t) \/ Retry(t) \/ Append1(t) \/ Unlatch(t) \/ EnterCS(t) \/ Take(t) \/ Give(t) \/ Reclaim(t)
Next == \/ \E t \in Threads : Step(t) \/ Latch(t)
        \/ CkptEnter \/ CkptMutex \/ CkptEnd \/ WorkStart \/ GiveUp \/ Post \/ MailAppend \/ Pin \/ Unpin

Done == /\ \A t \in Threads : left[t] = 0 /\ pc[t] = "idle"
        /\ mail = <<>> /\ ~pinned
        /\ UNCHANGED vars

Spec == Init /\ [][Next \/ Done]_vars

(* ------------------------------------------------ properties *)
TypeOK == /\ cst \in [Chunks -> {"free", "open", "closed", "limbo"}]
          /\ \A c \in Chunks : out[c] \in 0 .. Cap /\ cut[c] \in 0 .. Cap
Logged == ~unlogged                                             \* C1
InUse == \A c \in Chunks : out[c] > 0 => cst[c] \in {"open", "closed"}
CountsMatch == \A c \in Chunks : out[c] =
  Cardinality({i \in DOMAIN list : list[i] = c}) + Cardinality({i \in DOMAIN mail : mail[i] = c})
  + Cardinality({t \in Threads : hand[t] = c})
  + Cardinality({<<t, i>> \in Threads \X (1 .. NC * Cap) : i \in DOMAIN dl[t] /\ dl[t][i] = c})
\* C2, no thread waits for ever: the deadlock check. Only Done is a state without another step.
NotSpareUsed == ~usedSpare
NotCkptFailed == pc["C"] # "failed"
NotWorkerFailed == pc["W"] # "failed"
=============================================================================
