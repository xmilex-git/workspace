------------------------------ MODULE CrashSql ------------------------------
(* CBRD-27430 I9: the SQL the sessions were executing, written by the crash handler of the server.

   A session's thread owns a slot: a node of a list that only grows and whose nodes are never freed.  At the
   start of an execution it publishes the statement it executes as a pointer and a length (the request's bind
   values the same way), and it withdraws them before the memory they point to is freed.  The crash handler
   (any thread: the one that faulted, or one a signal was sent to) walks the list and, for every slot in use
   with a length, copies the bytes with a system call that fails on memory that is gone instead of faulting,
   and writes them.  The other threads keep running while it does.

   A buffer is a number; a pointer is the number of the buffer, a length the number of the buffer whose
   length it is: the copy is the statement only when both are of one buffer that is still valid.

   Constants:
     NS, NN    sessions, nodes        MaxReq   executions of a session
     PwdBufs   the buffers whose statement carries a password
     Mutant    "none" | "direct_read" | "free_nodes" | "len_before_ptr" | "acquire_no_cas"
               | "free_before_clear" | "publish_pwd" *)
EXTENDS Naturals, FiniteSets

CONSTANTS NS, NN, MaxReq, PwdBufs, Mutant

\* apalache-type: NS Int
\* apalache-type: NN Int
\* apalache-type: MaxReq Int
\* apalache-type: PwdBufs Set(Int)
\* apalache-type: Mutant Str
\* apalache-type: spc Int -> Str
\* apalache-type: snode Int -> Int
\* apalache-type: sreq Int -> Int
\* apalache-type: sbuf Int -> Int
\* apalache-type: valid Set(Int)
\* apalache-type: listed Set(Int)
\* apalache-type: taken Set(Int)
\* apalache-type: nfree Set(Int)
\* apalache-type: inuse Int -> Bool
\* apalache-type: ident Int -> Int
\* apalache-type: nlen Int -> Int
\* apalache-type: nptr Int -> Int
\* apalache-type: crashed Bool
\* apalache-type: stopped Int
\* apalache-type: hpc Str
\* apalache-type: hset Set(Int)
\* apalache-type: hcur Int
\* apalache-type: hid Int
\* apalache-type: hl Int
\* apalache-type: hp Int
\* apalache-type: otext Int -> Int
\* apalache-type: owho Int -> Int
\* apalache-type: fault Bool

\* spc: per session thread: "none" | "aload" (mutant: saw a free node) | "alloc" (a new node, not in the list)
\*      | "have" (owns a node) | "ready" (its identity is in the node) | "pub1" | "pub2" (publishing) | "exec"
\*      | "clr" (withdrawn) | "gone"
\* snode, sreq, sbuf: per session: its node, its executions so far, the buffer of its statement (0: none)
\* valid: buffers that are allocated
\* listed, taken, nfree: nodes in the list, nodes allocated, nodes freed (mutant)
\* inuse, ident, nlen, nptr: per node: owned, the owner's identity, the published length and pointer (0: none)
\* crashed, stopped: the handler runs; the session whose thread runs it (0: another thread)
\* hpc, hset, hcur, hid, hl, hp: the handler: "off" | "pick" | "inuse" | "len" | "ptr" | "copy" | "done", the
\*      nodes left, the node, and what it loaded from it
\* otext, owho: per node: what the handler wrote: 0 nothing, a buffer's number its text, NoText + 1 other bytes,
\*      NoText + 2 "unreadable"; and the identity beside it
\* fault: ghost: the handler read memory that is gone
VARIABLES spc, snode, sreq, sbuf, valid, listed, taken, nfree, inuse, ident, nlen, nptr, crashed, stopped, hpc,
          hset, hcur, hid, hl, hp, otext, owho, fault

vars == <<spc, snode, sreq, sbuf, valid, listed, taken, nfree, inuse, ident, nlen, nptr, crashed, stopped, hpc,
          hset, hcur, hid, hl, hp, otext, owho, fault>>

S == 1..NS
N == 1..NN
NoText == NS * MaxReq
B == 1..NoText
Garbage == NoText + 1
Unreadable == NoText + 2

\* the buffer of execution r of session s
BufOf(s, r) == (s - 1) * MaxReq + r
IsPwd(b) == b \in PwdBufs

Runs(s) == stopped # s

KeepSess == /\ spc' = spc /\ snode' = snode /\ sreq' = sreq /\ sbuf' = sbuf
\* dead-ok: the frame operators (`KeepNode`, `KeepHand`), as expanded in `AcquireLoad`, `AcquireStore` and `Forget`
KeepNode == /\ listed' = listed /\ taken' = taken /\ nfree' = nfree /\ inuse' = inuse /\ ident' = ident
            /\ nlen' = nlen /\ nptr' = nptr
KeepHand == /\ crashed' = crashed /\ stopped' = stopped /\ hpc' = hpc /\ hset' = hset /\ hcur' = hcur
            /\ hid' = hid /\ hl' = hl /\ hp' = hp /\ otext' = otext /\ owho' = owho /\ fault' = fault

Init ==
  /\ spc = [s \in S |-> "none"] /\ snode = [s \in S |-> 0] /\ sreq = [s \in S |-> 0] /\ sbuf = [s \in S |-> 0]
  /\ valid = {} /\ listed = {} /\ taken = {} /\ nfree = {}
  /\ inuse = [n \in N |-> FALSE] /\ ident = [n \in N |-> 0] /\ nlen = [n \in N |-> 0] /\ nptr = [n \in N |-> 0]
  /\ crashed = FALSE /\ stopped = 0
  /\ hpc = "off" /\ hset = {} /\ hcur = 0 /\ hid = 0 /\ hl = 0 /\ hp = 0
  /\ otext = [n \in N |-> 0] /\ owho = [n \in N |-> 0]
  /\ fault = FALSE

(* ---- a session's thread ---- *)

\* a free node of the list is taken with one compare-and-swap
AcquireCas(s, n) ==
  /\ Runs(s) /\ spc[s] = "none" /\ Mutant # "acquire_no_cas"
  /\ n \in listed /\ n \notin nfree /\ ~inuse[n]
  /\ inuse' = [inuse EXCEPT ![n] = TRUE]
  /\ spc' = [spc EXCEPT ![s] = "have"] /\ snode' = [snode EXCEPT ![s] = n]
  /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid
  /\ listed' = listed /\ taken' = taken /\ nfree' = nfree /\ ident' = ident /\ nlen' = nlen /\ nptr' = nptr
  /\ KeepHand

\* mutant: the load and the store are two steps
AcquireLoad(s, n) ==
  /\ Runs(s) /\ spc[s] = "none" /\ Mutant = "acquire_no_cas"
  /\ n \in listed /\ ~inuse[n]
  \* dead-ok: the two steps of the mutant `acquire_no_cas` (`CrashSql.mutant-acquire-no-cas.cfg` fires them)
  /\ spc' = [spc EXCEPT ![s] = "aload"] /\ snode' = [snode EXCEPT ![s] = n]
  /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid /\ KeepNode /\ KeepHand
AcquireStore(s) ==
  /\ Runs(s) /\ spc[s] = "aload"
  \* dead-ok: the two steps of the mutant `acquire_no_cas` (`CrashSql.mutant-acquire-no-cas.cfg` fires them)
  /\ inuse' = [inuse EXCEPT ![snode[s]] = TRUE]
  /\ spc' = [spc EXCEPT ![s] = "have"]
  /\ snode' = snode /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid
  /\ listed' = listed /\ taken' = taken /\ nfree' = nfree /\ ident' = ident /\ nlen' = nlen /\ nptr' = nptr
  /\ KeepHand

\* no free node: a new one, owned before any thread can see it
AllocNew(s, n) ==
  /\ Runs(s) /\ spc[s] = "none" /\ n \notin taken
  /\ \A x \in listed : inuse[x] \/ x \in nfree
  /\ taken' = taken \union {n}
  /\ inuse' = [inuse EXCEPT ![n] = TRUE]
  /\ spc' = [spc EXCEPT ![s] = "alloc"] /\ snode' = [snode EXCEPT ![s] = n]
  /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid
  /\ listed' = listed /\ nfree' = nfree /\ ident' = ident /\ nlen' = nlen /\ nptr' = nptr
  /\ KeepHand

\* the compare-and-swap that makes it the list's head
Push(s) ==
  /\ Runs(s) /\ spc[s] = "alloc"
  /\ listed' = listed \union {snode[s]}
  /\ spc' = [spc EXCEPT ![s] = "have"]
  /\ snode' = snode /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid
  /\ taken' = taken /\ nfree' = nfree /\ inuse' = inuse /\ ident' = ident /\ nlen' = nlen /\ nptr' = nptr
  /\ KeepHand

\* the session's identity goes into its node, after the length is taken away (cas_server_crash_slot_begin stores
\* sql_size 0 on the node it took: a node a correct acquire takes shows none anyway)
Identify(s) ==
  /\ Runs(s) /\ spc[s] = "have"
  /\ ident' = [ident EXCEPT ![snode[s]] = s]
  /\ nlen' = [nlen EXCEPT ![snode[s]] = 0]
  /\ spc' = [spc EXCEPT ![s] = "ready"]
  /\ snode' = snode /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid
  /\ listed' = listed /\ taken' = taken /\ nfree' = nfree /\ inuse' = inuse /\ nptr' = nptr
  /\ KeepHand

\* a request brings a statement; the length is taken away first.  A statement with a password is executed
\* without being published.
Begin(s) ==
  /\ Runs(s) /\ spc[s] = "ready" /\ sreq[s] < MaxReq
  /\ LET b == BufOf(s, sreq[s] + 1) IN
       /\ sreq' = [sreq EXCEPT ![s] = sreq[s] + 1]
       /\ sbuf' = [sbuf EXCEPT ![s] = b]
       /\ valid' = valid \union {b}
       /\ IF IsPwd(b) /\ Mutant # "publish_pwd"
            THEN /\ spc' = [spc EXCEPT ![s] = "clr"] /\ nlen' = nlen
            ELSE /\ spc' = [spc EXCEPT ![s] = "pub1"]
                 /\ nlen' = [nlen EXCEPT ![snode[s]] = IF Mutant = "len_before_ptr" THEN b ELSE 0]
  /\ snode' = snode
  /\ listed' = listed /\ taken' = taken /\ nfree' = nfree /\ inuse' = inuse /\ ident' = ident /\ nptr' = nptr
  /\ KeepHand

PubPtr(s) ==
  /\ Runs(s) /\ spc[s] = "pub1"
  /\ nptr' = [nptr EXCEPT ![snode[s]] = sbuf[s]]
  /\ spc' = [spc EXCEPT ![s] = IF Mutant = "len_before_ptr" THEN "exec" ELSE "pub2"]
  /\ snode' = snode /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid
  /\ listed' = listed /\ taken' = taken /\ nfree' = nfree /\ inuse' = inuse /\ ident' = ident /\ nlen' = nlen
  /\ KeepHand

PubLen(s) ==
  /\ Runs(s) /\ spc[s] = "pub2"
  /\ nlen' = [nlen EXCEPT ![snode[s]] = sbuf[s]]
  /\ spc' = [spc EXCEPT ![s] = "exec"]
  /\ snode' = snode /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid
  /\ listed' = listed /\ taken' = taken /\ nfree' = nfree /\ inuse' = inuse /\ ident' = ident /\ nptr' = nptr
  /\ KeepHand

\* the execution returned: the length is taken away
Clear(s) ==
  /\ Runs(s) /\ spc[s] = "exec"
  /\ Mutant = "free_before_clear" => sbuf[s] \notin valid
  /\ nlen' = [nlen EXCEPT ![snode[s]] = 0]
  /\ spc' = [spc EXCEPT ![s] = "clr"]
  /\ snode' = snode /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid
  /\ listed' = listed /\ taken' = taken /\ nfree' = nfree /\ inuse' = inuse /\ ident' = ident /\ nptr' = nptr
  /\ KeepHand

\* the statement's memory is freed: after the withdrawal (mutant: before it)
Free(s) ==
  /\ Runs(s) /\ sbuf[s] \in valid
  /\ IF Mutant = "free_before_clear" THEN spc[s] = "exec" ELSE spc[s] = "clr"
  /\ valid' = valid \ {sbuf[s]}
  /\ spc' = [spc EXCEPT ![s] = IF spc[s] = "clr" THEN "ready" ELSE spc[s]]
  /\ sbuf' = [sbuf EXCEPT ![s] = IF spc[s] = "clr" THEN 0 ELSE sbuf[s]]
  /\ snode' = snode /\ sreq' = sreq /\ KeepNode /\ KeepHand

\* mutant free_before_clear: after its Clear the freed statement is forgotten
Forget(s) ==
  /\ Runs(s) /\ spc[s] = "clr" /\ sbuf[s] # 0 /\ sbuf[s] \notin valid
  \* dead-ok: the step after the mutant `free_before_clear`'s `Clear`
  /\ spc' = [spc EXCEPT ![s] = "ready"] /\ sbuf' = [sbuf EXCEPT ![s] = 0]
  /\ snode' = snode /\ sreq' = sreq /\ valid' = valid /\ KeepNode /\ KeepHand

\* the session ends: its node is free for the next one (mutant: the node's memory is freed)
Release(s) ==
  /\ Runs(s) /\ spc[s] = "ready"
  /\ inuse' = [inuse EXCEPT ![snode[s]] = FALSE]
  /\ nfree' = IF Mutant = "free_nodes" THEN nfree \union {snode[s]} ELSE nfree
  /\ spc' = [spc EXCEPT ![s] = "gone"]
  /\ snode' = snode /\ sreq' = sreq /\ sbuf' = sbuf /\ valid' = valid
  /\ listed' = listed /\ taken' = taken /\ ident' = ident /\ nlen' = nlen /\ nptr' = nptr
  /\ KeepHand

(* ---- the crash handler ---- *)

\* a thread faults or is signaled: session c's, or another thread (c = 0).  The handler loads the list's head.
Crash(c) ==
  /\ ~crashed
  /\ IF c = 0 THEN TRUE ELSE spc[c] # "gone"
  /\ crashed' = TRUE /\ stopped' = c
  /\ hpc' = "pick" /\ hset' = listed
  /\ hcur' = hcur /\ hid' = hid /\ hl' = hl /\ hp' = hp /\ otext' = otext /\ owho' = owho /\ fault' = fault
  /\ KeepSess /\ valid' = valid /\ KeepNode

HPick ==
  /\ hpc = "pick"
  /\ IF hset = {}
       THEN hpc' = "done" /\ hcur' = hcur /\ hset' = hset
       ELSE \E n \in hset : hcur' = n /\ hset' = hset \ {n} /\ hpc' = "inuse"
  /\ crashed' = crashed /\ stopped' = stopped /\ hid' = hid /\ hl' = hl /\ hp' = hp
  /\ otext' = otext /\ owho' = owho /\ fault' = fault
  /\ KeepSess /\ valid' = valid /\ KeepNode

\* the node's in-use word and the identity in it
HInUse ==
  /\ hpc = "inuse"
  /\ IF hcur \in nfree
       \* dead-ok: `nfree` is empty but under the mutant `free_nodes` (`CrashSql.mutant-free-nodes.cfg` reaches it)
       THEN fault' = TRUE /\ hpc' = "done" /\ hid' = hid
       ELSE /\ fault' = fault
            /\ hid' = ident[hcur]
            /\ hpc' = IF inuse[hcur] THEN "len" ELSE "pick"
  /\ crashed' = crashed /\ stopped' = stopped /\ hset' = hset /\ hcur' = hcur /\ hl' = hl /\ hp' = hp
  /\ otext' = otext /\ owho' = owho
  /\ KeepSess /\ valid' = valid /\ KeepNode

HLen ==
  /\ hpc = "len"
  /\ hl' = nlen[hcur]
  /\ hpc' = IF nlen[hcur] = 0 THEN "pick" ELSE "ptr"
  /\ crashed' = crashed /\ stopped' = stopped /\ hset' = hset /\ hcur' = hcur /\ hid' = hid /\ hp' = hp
  /\ otext' = otext /\ owho' = owho /\ fault' = fault
  /\ KeepSess /\ valid' = valid /\ KeepNode

HPtr ==
  /\ hpc = "ptr"
  /\ hp' = nptr[hcur]
  /\ hpc' = "copy"
  /\ crashed' = crashed /\ stopped' = stopped /\ hset' = hset /\ hcur' = hcur /\ hid' = hid /\ hl' = hl
  /\ otext' = otext /\ owho' = owho /\ fault' = fault
  /\ KeepSess /\ valid' = valid /\ KeepNode

\* the copy and the write.  The system call copies the statement when the pointer and the length are of one
\* valid buffer, fails or copies other bytes otherwise; a read through the pointer faults on memory that is gone.
HCopy ==
  /\ hpc = "copy"
  /\ IF hp \in valid /\ hp = hl
       THEN otext' = [otext EXCEPT ![hcur] = hp] /\ fault' = fault
       ELSE /\ \E t \in {Garbage, Unreadable} : otext' = [otext EXCEPT ![hcur] = t]
            /\ fault' = (fault \/ (Mutant = "direct_read" /\ hp \notin valid))
  /\ owho' = [owho EXCEPT ![hcur] = hid]
  /\ hpc' = "pick"
  /\ crashed' = crashed /\ stopped' = stopped /\ hset' = hset /\ hcur' = hcur /\ hid' = hid /\ hl' = hl
  /\ hp' = hp
  /\ KeepSess /\ valid' = valid /\ KeepNode

\* the handler is done (the process ends) or no thread has a step
Finished ==
  /\ hpc = "done" \/ (\A s \in S : spc[s] = "gone")
  /\ UNCHANGED vars

Next ==
  \/ Finished
  \/ \E s \in S, n \in N : AcquireCas(s, n) \/ AcquireLoad(s, n) \/ AllocNew(s, n)
  \/ \E s \in S : AcquireStore(s) \/ Push(s) \/ Identify(s) \/ Begin(s) \/ PubPtr(s) \/ PubLen(s) \/ Clear(s)
                  \/ Free(s) \/ Forget(s) \/ Release(s)
  \/ \E c \in 0..NS : Crash(c)
  \/ HPick \/ HInUse \/ HLen \/ HPtr \/ HCopy

Spec == Init /\ [][Next]_vars

(* ---- properties ---- *)

TypeOK ==
  /\ spc \in [S -> {"none", "aload", "alloc", "have", "ready", "pub1", "pub2", "exec", "clr", "gone"}]
  /\ snode \in [S -> 0..NN] /\ sreq \in [S -> 0..MaxReq] /\ sbuf \in [S -> 0..NoText]
  /\ valid \in SUBSET B /\ listed \in SUBSET N /\ taken \in SUBSET N /\ nfree \in SUBSET N
  /\ inuse \in [N -> BOOLEAN] /\ ident \in [N -> 0..NS] /\ nlen \in [N -> 0..NoText]
  /\ nptr \in [N -> 0..NoText]
  /\ crashed \in BOOLEAN /\ stopped \in 0..NS
  /\ hpc \in {"off", "pick", "inuse", "len", "ptr", "copy", "done"}
  /\ hset \in SUBSET N /\ hcur \in 0..NN /\ hid \in 0..NS /\ hl \in 0..NoText /\ hp \in 0..NoText
  /\ otext \in [N -> 0..Unreadable] /\ owho \in [N -> 0..NS]
  /\ fault \in BOOLEAN

\* K1: the handler reads no memory that is gone
NoFault == ~fault

\* the session whose thread runs the handler, and its node when it has one in the list
Stopped(c) == c # 0 /\ stopped = c
HasNode(c) == spc[c] \in {"have", "ready", "pub1", "pub2", "exec", "clr"}

\* K2: the statement the handler's own thread was executing is written, whole and under its identity
OwnStatement ==
  \A c \in S : (Stopped(c) /\ hpc = "done" /\ spc[c] = "exec") =>
    otext[snode[c]] = sbuf[c] /\ owho[snode[c]] = c

\* K3: nothing is written for the handler's own thread when it was not executing a published statement
NothingElse ==
  \A c \in S : (Stopped(c) /\ HasNode(c) /\ spc[c] # "exec") => otext[snode[c]] = 0

\* K4: a statement with a password is never written
NoPassword == \A n \in N : otext[n] \in B => ~IsPwd(otext[n])

(* ---- the inductive invariant ---- *)

Owns(s, n) == snode[s] = n /\ spc[s] \in {"alloc", "have", "ready", "pub1", "pub2", "exec", "clr"}

NodeWf ==
  /\ nfree = {} /\ listed \subseteq taken
  /\ \A s \in S : spc[s] # "aload"
  /\ \A s \in S : spc[s] = "none" => snode[s] = 0 /\ sbuf[s] = 0 /\ sreq[s] = 0
  /\ \A s \in S : HasNode(s) \/ spc[s] = "alloc" => snode[s] \in taken /\ inuse[snode[s]]
  /\ \A s \in S : HasNode(s) => snode[s] \in listed
  /\ \A s \in S : spc[s] = "alloc" => snode[s] \notin listed
  /\ \A s \in S, u \in S : s # u /\ Owns(s, snode[s]) /\ Owns(u, snode[u]) => snode[s] # snode[u]
  /\ \A n \in N : inuse[n] => \E s \in S : Owns(s, n)
  /\ \A n \in N : n \notin taken => ~inuse[n] /\ nlen[n] = 0 /\ nptr[n] = 0 /\ ident[n] = 0

\* a session's buffer and what its node shows of it
SessWf ==
  \A s \in S :
    /\ spc[s] \in {"pub1", "pub2", "exec", "clr"} => sbuf[s] = BufOf(s, sreq[s]) /\ sreq[s] >= 1
    /\ spc[s] \in {"pub1", "pub2", "exec", "clr"} => sbuf[s] \in valid
    /\ spc[s] \in {"alloc", "have", "ready", "gone"} => sbuf[s] = 0
    /\ spc[s] \in {"ready", "pub1", "pub2", "exec", "clr"} => ident[snode[s]] = s
    /\ spc[s] \in {"alloc", "have", "ready", "pub1", "pub2", "clr"} => nlen[snode[s]] = 0
    /\ spc[s] = "exec" => nlen[snode[s]] = sbuf[s] /\ nptr[snode[s]] = sbuf[s] /\ ~IsPwd(sbuf[s])
    /\ spc[s] = "pub2" => nptr[snode[s]] = sbuf[s] /\ ~IsPwd(sbuf[s])
    /\ spc[s] = "pub1" => ~IsPwd(sbuf[s])

\* buffers: a valid one is a session's current one; a node never shows the length of a password statement
BufWf ==
  /\ \A b \in valid : \E s \in S : sbuf[s] = b
  /\ \A n \in N : nlen[n] # 0 => ~IsPwd(nlen[n]) /\ \E s \in S : Owns(s, n) /\ spc[s] = "exec" /\ sbuf[s] = nlen[n]
  /\ \A n \in N : ~inuse[n] => nlen[n] = 0
  /\ \A s \in S, u \in S : s # u /\ sbuf[s] # 0 => sbuf[s] # sbuf[u]
  /\ \A s \in S : sbuf[s] # 0 => \E r \in 1..MaxReq : sbuf[s] = BufOf(s, r)
  /\ \A s \in S : spc[s] = "none" => sreq[s] = 0

\* the handler: what it holds of the node it is at
HandWf ==
  /\ ~fault
  /\ crashed <=> hpc # "off"
  /\ ~crashed => stopped = 0 /\ hset = {} /\ \A n \in N : otext[n] = 0 /\ owho[n] = 0
  /\ hset \subseteq listed
  /\ hpc \in {"inuse", "len", "ptr", "copy"} => hcur \in listed /\ hcur \notin hset
  /\ \A c \in S : Stopped(c) => spc[c] # "gone"
  /\ hpc \in {"ptr", "copy"} => hl # 0 /\ ~IsPwd(hl)
  /\ \A n \in N : otext[n] # 0 => n \in listed /\ n \notin hset /\ (hpc \in {"inuse", "len", "ptr", "copy"} => n # hcur)
  /\ \A n \in N : otext[n] \in B => ~IsPwd(otext[n])

\* the handler at the node of its own thread: what it loaded is what the stopped session published
OwnWf ==
  \A c \in S : (Stopped(c) /\ HasNode(c)) =>
    LET n == snode[c] IN
      /\ hpc = "done" => n \notin hset
      /\ (hpc \in {"len", "ptr", "copy"} /\ hcur = n) => hid = c \/ spc[c] = "have"
      /\ (hpc \in {"ptr", "copy"} /\ hcur = n) => spc[c] = "exec" /\ hl = sbuf[c]
      /\ (hpc = "copy" /\ hcur = n) => hp = sbuf[c]
      /\ spc[c] # "exec" => otext[n] = 0
      /\ (spc[c] = "exec" /\ n \notin hset /\ ~(hpc \in {"inuse", "len", "ptr", "copy"} /\ hcur = n)) =>
           otext[n] = sbuf[c] /\ owho[n] = c
      /\ (hpc = "pick" \/ hpc = "done") /\ n \in hset => otext[n] = 0

IndInv ==
  /\ TypeOK
  /\ NodeWf
  /\ SessWf
  /\ BufWf
  /\ HandWf
  /\ OwnWf
  /\ NoFault
  /\ OwnStatement
  /\ NothingElse
  /\ NoPassword

CInit == NS = 2 /\ NN = 2 /\ MaxReq = 2 /\ PwdBufs = {1} /\ Mutant = "none"

\* witnesses
NotWritten == ~(hpc = "done" /\ \E c \in S : Stopped(c) /\ spc[c] = "exec" /\ otext[snode[c]] = sbuf[c])
NotOtherWritten == ~(hpc = "done" /\ \E s \in S : ~Stopped(s) /\ spc[s] = "exec" /\ otext[snode[s]] = sbuf[s])
NotTorn == ~(\E n \in N : otext[n] > NoText)
NotReused == ~(\E s \in S, u \in S : s # u /\ spc[s] = "gone" /\ HasNode(u) /\ snode[u] = snode[s])
NotOutsider == ~(hpc = "done" /\ stopped = 0 /\ \E n \in N : otext[n] \in B)
NotPwdSkipped == ~(hpc = "done" /\ Stopped(1) /\ spc[1] = "clr" /\ sbuf[1] = 1 /\ otext[snode[1]] = 0)

=============================================================================
