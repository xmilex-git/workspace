----------------------------- MODULE StatusRows -----------------------------
(* CBRD-27430, map ticket 679: what 'cubrid broker status' reads of the sessions of a DIRECT_HANDOFF broker.

   A session's thread publishes into its registry binding, under the binding's control_mutex: a first row
   after its login, the state BUSY with the request's number and its function name as a request starts to
   run, the request's SQL text once the request knows it, and the waiting state with its counters as the
   request ends. The broker asks a server for the rows a page at a time (SESSION_STATUS with the last token
   it got); the server's channel thread copies every published row (registry_mutex for the scan,
   control_mutex per row), keeps those of larger tokens, sorts them and answers with the smallest Page of
   them. A session's token is its number here.

   Roles: NS session threads, one channel thread of the server (the reader), one broker listing.

   Constants:
     NS, MaxReq  sessions, requests per session
     Page        rows of one reply
     Mutant      "none" | "keep_text" | "page_ge" | "no_sort" *)
EXTENDS Naturals, FiniteSets

CONSTANTS NS, MaxReq, Page, Mutant

\* apalache-type: NS Int
\* apalache-type: MaxReq Int
\* apalache-type: Page Int
\* apalache-type: Mutant Str
\* apalache-type: ph Int -> Str
\* apalache-type: q Int -> Int
\* apalache-type: rst Int -> Str
\* apalache-type: rstart Int -> Int
\* apalache-type: rtext Int -> Int
\* apalache-type: rkind Int -> Str
\* apalache-type: rlock Str
\* apalache-type: rpc Str
\* apalache-type: todo Set(Int)
\* apalache-type: seen Set(Int)
\* apalache-type: cst Int -> Str
\* apalache-type: cstart Int -> Int
\* apalache-type: ctext Int -> Int
\* apalache-type: lpc Str
\* apalache-type: req Bool
\* apalache-type: after Int
\* apalache-type: pg Set(Int)
\* apalache-type: more Bool
\* apalache-type: listed Set(Int)
\* apalache-type: since Set(Int)
\* apalache-type: dup Bool
\* apalache-type: bad Bool
\* apalache-type: missed Bool
\* apalache-type: incomplete Bool

\* ph: per session: "none" | "new" (registered, no row yet) | "wait" | "named" | "texted" | "gone"
\* q: per session: the number of the request it runs or ran last
\* rst, rstart, rtext, rkind: per session: the row in its binding: the state, the request whose start time it
\*   has, the request whose text it has, and the kind of that text ("none" | "name" | "sql")
\* rlock: registry_mutex: "free" | "reader"
\* rpc, todo, seen: the reader: "idle" | "scan" | "cut" (registry_mutex released, the page not sent yet),
\*   the entries its scan has not reached, the rows it copied
\* cst, cstart, ctext: the reader's copy of each row
\* lpc, after, pg, more: the listing: "idle" | "ask" | "got" | "done", the last token it has, the reply
\* req: a SESSION_STATUS request is on the channel, not read by the server yet
\* listed: the sessions of the listing so far
\* since: the sessions that had a row when the listing began and have not ended
\* dup, bad, missed, incomplete: ghosts: a session listed twice; a BUSY row listed with the text of another
\*   request; a session of since not listed by a listing that ended complete; a server that did not answer
VARIABLES ph, q, rst, rstart, rtext, rkind, rlock, rpc, todo, seen, cst, cstart, ctext, lpc, req, after, pg, more,
          listed, since, dup, bad, missed, incomplete

vars == <<ph, q, rst, rstart, rtext, rkind, rlock, rpc, todo, seen, cst, cstart, ctext, lpc, req, after, pg, more,
          listed, since, dup, bad, missed, incomplete>>

S == 1..NS

rowVars == <<rst, rstart, rtext, rkind>>
readerVars == <<rpc, todo, seen, cst, cstart, ctext>>
listVars == <<lpc, req, after, pg, more, listed, dup, bad, missed, incomplete>>

Published(s) == ph[s] \in {"wait", "named", "texted"}
Registered(s) == ph[s] \in {"new", "wait", "named", "texted"}

Init ==
  /\ ph = [s \in S |-> "none"]
  /\ q = [s \in S |-> 0]
  /\ rst = [s \in S |-> "wait"] /\ rstart = [s \in S |-> 0] /\ rtext = [s \in S |-> 0]
  /\ rkind = [s \in S |-> "none"]
  /\ rlock = "free"
  /\ rpc = "idle" /\ todo = {} /\ seen = {}
  /\ cst = [s \in S |-> "wait"] /\ cstart = [s \in S |-> 0] /\ ctext = [s \in S |-> 0]
  /\ lpc = "idle" /\ req = FALSE /\ after = 0 /\ pg = {} /\ more = FALSE
  /\ listed = {} /\ since = {}
  /\ dup = FALSE /\ bad = FALSE /\ missed = FALSE /\ incomplete = FALSE

(* ---- a session ---- *)

\* handle_handoff registers the binding under registry_mutex
SNew(s) ==
  /\ ph[s] = "none" /\ rlock = "free"
  /\ ph' = [ph EXCEPT ![s] = "new"]
  /\ UNCHANGED <<q, rowVars, rlock, readerVars, listVars, since>>

\* registry_publish_stats after the connect reply: the first row, under control_mutex
SFirst(s) ==
  /\ ph[s] = "new"
  /\ ph' = [ph EXCEPT ![s] = "wait"]
  /\ rst' = [rst EXCEPT ![s] = "wait"]
  /\ UNCHANGED <<q, rstart, rtext, rkind, rlock, readerVars, listVars, since>>

\* registry_publish_request as cas_process_request is about to run the request's function: the state, the
\* request's start and its function name, in one hold of control_mutex
SBegin(s) ==
  /\ ph[s] = "wait" /\ q[s] < MaxReq
  /\ q' = [q EXCEPT ![s] = q[s] + 1]
  /\ ph' = [ph EXCEPT ![s] = "named"]
  /\ rst' = [rst EXCEPT ![s] = "busy"]
  /\ rstart' = [rstart EXCEPT ![s] = q[s] + 1]
  /\ IF Mutant = "keep_text"
       \* dead-ok: the `keep_text` mutant's branch of `SBegin`
       THEN UNCHANGED <<rtext, rkind>>
       ELSE rtext' = [rtext EXCEPT ![s] = q[s] + 1] /\ rkind' = [rkind EXCEPT ![s] = "name"]
  /\ UNCHANGED <<rlock, readerVars, listVars, since>>

\* registry_publish_sql from fn_prepare, fn_execute or the csql request: the text of the request that runs
\* (a request that prepares and executes publishes its text twice)
SSql(s) ==
  /\ ph[s] \in {"named", "texted"}
  /\ ph' = [ph EXCEPT ![s] = "texted"]
  /\ rtext' = [rtext EXCEPT ![s] = q[s]] /\ rkind' = [rkind EXCEPT ![s] = "sql"]
  /\ UNCHANGED <<q, rst, rstart, rlock, readerVars, listVars, since>>

\* registry_publish_stats after the request returned: the waiting state and no text; the start stays as the
\* last access
SEnd(s) ==
  /\ ph[s] \in {"named", "texted"}
  /\ ph' = [ph EXCEPT ![s] = "wait"]
  /\ rst' = [rst EXCEPT ![s] = "wait"]
  /\ rtext' = [rtext EXCEPT ![s] = 0] /\ rkind' = [rkind EXCEPT ![s] = "none"]
  /\ UNCHANGED <<q, rstart, rlock, readerVars, listVars, since>>

\* registry_publish_stats after cas_process_request returned without running a request (the client left, the
\* read failed): the waiting row again
SAgain(s) ==
  /\ ph[s] = "wait"
  /\ UNCHANGED vars

\* the connection ends at a request boundary: registry_session_finished erases the entry under registry_mutex
SGone(s) ==
  /\ ph[s] \in {"new", "wait"} /\ rlock = "free"
  /\ ph' = [ph EXCEPT ![s] = "gone"]
  /\ since' = since \ {s}
  /\ UNCHANGED <<q, rowVars, rlock, readerVars, listVars>>

(* ---- the reader: handle_session_status on the channel thread ---- *)

\* registry_stats_snapshot takes registry_mutex: the entries of the registry are fixed until it is released
\* (the channel thread reads the request, also one the broker has given up waiting for)
RBegin ==
  /\ req /\ rpc = "idle" /\ rlock = "free"
  /\ req' = FALSE
  /\ rlock' = "reader" /\ rpc' = "scan" /\ todo' = {s \in S : Registered(s)} /\ seen' = {}
  /\ UNCHANGED <<ph, q, rowVars, cst, cstart, ctext, lpc, after, pg, more, listed, dup, bad, missed, incomplete,
                 since>>

\* one binding of the scan, in the registry's order: its row under control_mutex when it has one
RRow(s) ==
  /\ rpc = "scan" /\ s \in todo
  /\ todo' = todo \ {s}
  /\ seen' = IF Published(s) THEN seen \cup {s} ELSE seen
  /\ cst' = IF Published(s) THEN [cst EXCEPT ![s] = rst[s]] ELSE cst
  /\ cstart' = IF Published(s) THEN [cstart EXCEPT ![s] = rstart[s]] ELSE cstart
  /\ ctext' = IF Published(s) THEN [ctext EXCEPT ![s] = rtext[s]] ELSE ctext
  /\ UNCHANGED <<ph, q, rowVars, rlock, rpc, listVars, since>>

\* registry_stats_snapshot returns: registry_mutex is released
RUnlock ==
  /\ rpc = "scan" /\ todo = {}
  /\ rlock' = "free" /\ rpc' = "cut"
  /\ UNCHANGED <<ph, q, rowVars, todo, seen, cst, cstart, ctext, listVars, since>>

\* the rows of larger tokens
Cand == IF Mutant = "page_ge" THEN {s \in seen : s >= after} ELSE {s \in seen : s > after}

\* the mutant's page of a set: any Page of its tokens
IsPage(p, c) ==
  /\ p \subseteq c
  /\ IF Cardinality(c) <= Page THEN p = c ELSE Cardinality(p) = Page

SmallestPage(c) == {x \in c : Cardinality({y \in c : y < x}) < Page}

\* the page is cut from the copies and sent.  A reply to a request the broker gave up is read by nobody: its
\* channel is dead.
RReply ==
  /\ rpc = "cut"
  /\ rpc' = "idle"
  /\ IF lpc = "ask"
       THEN /\ IF Mutant = "no_sort"
                 \* dead-ok: the `no_sort` mutant's branch of `RReply`
                 THEN \E p \in SUBSET Cand : IsPage(p, Cand) /\ pg' = p
                 ELSE pg' = SmallestPage(Cand)
            /\ more' = (Cardinality(Cand) > Page) /\ lpc' = "got"
       ELSE UNCHANGED <<pg, more, lpc>>
  /\ UNCHANGED <<ph, q, rowVars, rlock, todo, seen, cst, cstart, ctext, req, after, listed, dup, bad, missed,
                 incomplete, since>>

(* ---- the broker's listing: control_status ---- *)

Max(c) == CHOOSE x \in c : \A y \in c : y <= x

LBegin ==
  /\ lpc = "idle"
  /\ lpc' = "ask" /\ req' = TRUE /\ after' = 0 /\ listed' = {}
  /\ since' = {s \in S : Published(s)}
  /\ UNCHANGED <<ph, q, rowVars, rlock, readerVars, pg, more, dup, bad, missed, incomplete>>

\* a reply: its rows join the listing, and the next request names the last token
LTake ==
  /\ lpc = "got"
  /\ dup' = (dup \/ pg \cap listed # {})
  /\ bad' = (bad \/ \E s \in pg : cst[s] = "busy" /\ ctext[s] # cstart[s])
  /\ listed' = listed \cup pg
  /\ after' = IF pg = {} THEN after ELSE Max(pg)
  /\ IF more /\ pg # {}
       THEN lpc' = "ask" /\ req' = TRUE /\ UNCHANGED missed
       ELSE lpc' = "done" /\ UNCHANGED req /\ missed' = (\E s \in since : s \notin listed \cup pg)
  /\ UNCHANGED <<ph, q, rowVars, rlock, readerVars, pg, more, incomplete, since>>

\* channel_request times out: the listing ends without that server's remaining sessions
LTimeout ==
  /\ lpc = "ask"
  /\ lpc' = "done" /\ incomplete' = TRUE
  /\ UNCHANGED <<ph, q, rowVars, rlock, readerVars, req, after, pg, more, listed, dup, bad, missed, since>>

Next ==
  \/ \E s \in S : SNew(s) \/ SFirst(s) \/ SBegin(s) \/ SSql(s) \/ SEnd(s) \/ SAgain(s) \/ SGone(s)
  \/ RBegin \/ RUnlock \/ RReply \/ \E s \in S : RRow(s)
  \/ LBegin \/ LTake \/ LTimeout

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ ph \in [S -> {"none", "new", "wait", "named", "texted", "gone"}]
  /\ q \in [S -> 0..MaxReq]
  /\ rst \in [S -> {"wait", "busy"}] /\ rstart \in [S -> 0..MaxReq] /\ rtext \in [S -> 0..MaxReq]
  /\ rkind \in [S -> {"none", "name", "sql"}]
  /\ rlock \in {"free", "reader"}
  /\ rpc \in {"idle", "scan", "cut"} /\ todo \in SUBSET S /\ seen \in SUBSET S
  /\ cst \in [S -> {"wait", "busy"}] /\ cstart \in [S -> 0..MaxReq] /\ ctext \in [S -> 0..MaxReq]
  /\ lpc \in {"idle", "ask", "got", "done"} /\ req \in BOOLEAN /\ after \in 0..NS /\ pg \in SUBSET S /\ more \in BOOLEAN
  /\ listed \in SUBSET S /\ since \in SUBSET S
  /\ dup \in BOOLEAN /\ bad \in BOOLEAN /\ missed \in BOOLEAN /\ incomplete \in BOOLEAN

\* C1: a BUSY row the listing shows has the text of the request whose start it has
BusyOneRequest == ~bad

\* C2: no session is in a listing twice
NoDuplicate == ~dup

\* C3: a session that had a row from the start of a listing to its end is in it, unless a server did not answer
NoneMissed == ~missed

(* ---- the inductive invariant ---- *)

\* the row of a session at each place of its request
RowWf ==
  \A s \in S :
    /\ ph[s] \in {"none", "new"} => rst[s] = "wait" /\ q[s] = 0
    /\ ph[s] = "wait" => rst[s] = "wait"
    /\ ph[s] \in {"named", "texted"} => rst[s] = "busy" /\ rstart[s] = q[s] /\ rtext[s] = q[s]
    /\ rst[s] = "busy" => rtext[s] = rstart[s]

\* a copy is one row
CopyWf == \A s \in S : cst[s] = "busy" => ctext[s] = cstart[s]

\* registry_mutex is the reader's while it scans, and the scan has every row it passed that the listing waits for
ScanWf ==
  /\ rlock = "reader" <=> rpc = "scan"
  /\ rpc # "idle" => lpc \in {"ask", "done"} /\ ~req
  /\ req => lpc \in {"ask", "done"}
  /\ req /\ lpc = "done" => incomplete
  /\ rpc # "idle" /\ lpc = "done" => incomplete
  /\ rpc = "scan" => todo \subseteq {s \in S : Registered(s)} /\ seen \cap todo = {}
  /\ rpc = "cut" => todo = {}
  /\ rpc # "idle" /\ lpc = "ask" => \A s \in since : s \in todo \/ s \in seen

\* since holds sessions that have a row
SinceWf == \A s \in since : Published(s)

\* the listing: what it has is behind its last token, what it waits for is ahead
ListWf ==
  /\ lpc = "idle" => listed = {} /\ since = {} /\ after = 0
  /\ listed \subseteq {s \in S : s <= after}
  /\ lpc \in {"ask", "got"} => \A s \in since : s \in listed \/ s > after
  /\ lpc = "got" => /\ pg \subseteq {s \in S : s > after}
                    /\ \A s \in since : s > after /\ s \notin pg => more /\ pg # {} /\ \A p \in pg : p < s
  /\ lpc = "done" /\ ~incomplete => since \subseteq listed

IndInv ==
  /\ TypeOK
  /\ RowWf
  /\ CopyWf
  /\ ScanWf
  /\ SinceWf
  /\ ListWf
  /\ BusyOneRequest
  /\ NoDuplicate
  /\ NoneMissed

CInit == NS = 3 /\ MaxReq = 2 /\ Page = 1 /\ Mutant = "none"

\* witnesses
NotTwoPages == ~(lpc = "done" /\ ~incomplete /\ Cardinality(listed) = 2 /\ Page = 1)
NotBusyListed == ~(\E s \in listed : cst[s] = "busy" /\ ctext[s] = cstart[s] /\ cstart[s] > 0)
NotEndedBetweenPages == ~(lpc = "ask" /\ after > 0 /\ \E s \in S : ph[s] = "gone" /\ s > after)
NotTimedOut == ~incomplete
NotLateReply == ~(lpc = "done" /\ incomplete /\ rpc = "cut")

=============================================================================
