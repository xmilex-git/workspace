---------------------------- MODULE SubListCache ----------------------------
(* PR 8985 (CBRD-28638), head 257f19e567.
   A main query records the list cache entries of its QUERY_CACHE subqueries whose lookup put the
   transaction index on the entry (qfile_lookup_list_cache_entry registered = true), and ends those uses
   when its query entry is freed (qmgr_free_query_entry); a commit that invalidates the cache ends them
   first (qmgr_clear_trans_wakeup).

   The client shape is the one the q6 probe of the CI head build showed: the subqueries a statement
   carries run first as queries of their own that hold the entry as list_ent; the client ends them in
   batches carried by a later request (Flush before the main query, EndSubs after it), and the main
   query entry ends after the statement or stays open until the commit (KeepOpen). *)
EXTENDS Naturals, FiniteSets

CONSTANTS Trans, Keys, Ents, Thr, MaxRuns, Mutant, OpenInval, OOM, Fix

\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: Trans Set(Str)
\* apalache-type: Keys Set(Str)
\* apalache-type: Ents Set(Str)
\* apalache-type: Thr Set(Str)
\* apalache-type: MaxRuns Int
\* apalache-type: Mutant Str
\* apalache-type: OpenInval Bool
\* apalache-type: OOM Bool
\* apalache-type: Fix Str
\* apalache-type: st Str -> Str
\* apalache-type: kOf Str -> Str
\* apalache-type: users Str -> Set(Str)
\* apalache-type: delm Str -> Bool
\* apalache-type: ph Str -> Str
\* apalache-type: subk Str -> Set(Str)
\* apalache-type: subp Str -> Str
\* apalache-type: lent Str -> Set(Str)
\* apalache-type: lk Str -> Set(Str)
\* apalache-type: rec Str -> Set(Str)
\* apalache-type: pend <<Str, Str>> -> Str
\* apalache-type: sflag <<Str, Str>> -> Bool
\* apalache-type: snap <<Str, Str>> -> Set(Str)
\* apalache-type: reading Str -> Set(Str)
\* apalache-type: mopen Str -> Bool
\* apalache-type: fail Str -> Bool
\* apalache-type: mod Str -> Set(Str)
\* apalache-type: runs Str -> Int
\* apalache-type: uafRec Bool
\* apalache-type: uafLent Bool
\* apalache-type: freedByRec Bool
\* apalache-type: oomed Bool
\* apalache-type: pxBoth Bool
\* apalache-type: preWork Bool

None == "none"
NoKey == "nokey"

VARIABLES st,      \* entry: "fresh" (slot never used), "live" (in the list cache), "freed"
          kOf,     \* the subquery (XASL + parameters) the entry caches
          users,   \* lent->tran_index_array: transactions that use the entry
          delm,    \* lent->deletion_marker
          ph,      \* client and commit phase of each transaction
          subk,    \* subqueries the statement ran as queries of their own
          subp,    \* a subquery whose lookup missed and that is running before its update
          lent,    \* entries held by those subquery query entries as list_ent
          lk,      \* subqueries the main query still has to look up
          rec,     \* query_p->sub_list_ents of the main query entry
          pend,    \* a thread whose lookup registered the transaction and has not recorded it yet
          sflag,   \* Mutant "unlocked": the thread copied the array and has not written it back
          snap,    \* Mutant "unlocked": the copy
          reading, \* entries whose list the main query reads while it executes
          mopen,   \* the main query entry exists
          fail,    \* the main query raised an error (cache miss, OOM, interrupt)
          mod,     \* subquery tables the transaction modified (modified_classes_p)
          runs,
          uafRec,     \* a recorded use ended on a freed entry (the PR's own pointer)
          uafLent,    \* a list_ent use ended on a freed entry (CBRD-28701, develop)
          freedByRec, \* witness: ending a recorded use freed an entry another transaction marked
          oomed,      \* witness: the recording failed for memory
          pxBoth,     \* witness: two threads of one query had a recording pending at once
          preWork     \* witness: the commit's pre loop ended a recorded use

vars == <<st, kOf, users, delm, ph, subk, subp, lent, lk, rec, pend, sflag, snap, reading, mopen, fail, mod,
          runs, uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

TT == Trans \X Thr

Init ==
  /\ st = [e \in Ents |-> "fresh"]
  /\ kOf = [e \in Ents |-> NoKey]
  /\ users = [e \in Ents |-> {}]
  /\ delm = [e \in Ents |-> FALSE]
  /\ ph = [t \in Trans |-> "idle"]
  /\ subk = [t \in Trans |-> {}]
  /\ subp = [t \in Trans |-> NoKey]
  /\ lent = [t \in Trans |-> {}]
  /\ lk = [t \in Trans |-> {}]
  /\ rec = [t \in Trans |-> {}]
  /\ pend = [x \in TT |-> None]
  /\ sflag = [x \in TT |-> FALSE]
  /\ snap = [x \in TT |-> {}]
  /\ reading = [t \in Trans |-> {}]
  /\ mopen = [t \in Trans |-> FALSE]
  /\ fail = [t \in Trans |-> FALSE]
  /\ mod = [t \in Trans |-> {}]
  /\ runs = [t \in Trans |-> 0]
  /\ uafRec = FALSE
  /\ uafLent = FALSE
  /\ freedByRec = FALSE
  /\ oomed = FALSE
  /\ pxBoth = FALSE
  /\ preWork = FALSE

(* qfile_end_use_of_list_cache_entry (t, e, marker), one CSECT_QPROC_LIST_CACHE section: removes t from
   the array; with no user left it deletes the entry when marker or deletion_marker holds, otherwise it
   sets deletion_marker to marker unless it is set already. The caller checks liveness for its ghost. *)
EndUse(t, e, marker) ==
  LET u2 == users[e] \ {t} IN
  /\ users' = [users EXCEPT ![e] = u2]
  /\ st' = [st EXCEPT ![e] = IF u2 = {} /\ (marker \/ delm[e]) THEN "freed" ELSE @]
  /\ delm' = [delm EXCEPT ![e] = IF u2 # {} /\ ~delm[e] THEN marker ELSE @]

(* The same for a set S of entries t ends one after another, each in its own list cache section. Every
   entry of S that a holder of t detached still carries t's index, so no other transaction can delete it
   between those sections (HeldLive); one step therefore loses no interleaving the claims depend on. *)
EndAll(t, S, marker) ==
  /\ users' = [e \in Ents |-> IF e \in S THEN users[e] \ {t} ELSE users[e]]
  /\ st' = [e \in Ents |-> IF e \in S /\ st[e] = "live" /\ users[e] \ {t} = {} /\ (marker \/ delm[e])
                           THEN "freed" ELSE st[e]]
  /\ delm' = [e \in Ents |-> IF e \in S /\ st[e] = "live" /\ users[e] \ {t} # {} /\ ~delm[e]
                             THEN marker ELSE delm[e]]

Gone(S) == \E e \in S : st[e] # "live"
FreesMarked(t, S) == \E e \in S : st[e] = "live" /\ delm[e] /\ users[e] = {t}

LiveFor(k) == {e \in Ents : st[e] = "live" /\ kOf[e] = k /\ ~delm[e]}

---------------------------------------------------------------------------
\* Client: one statement per transaction.

Begin(t) ==
  /\ ph[t] = "idle" /\ runs[t] < MaxRuns
  /\ ph' = [ph EXCEPT ![t] = "subs"]
  /\ runs' = [runs EXCEPT ![t] = @ + 1]
  /\ subk' = [subk EXCEPT ![t] = {}]
  /\ fail' = [fail EXCEPT ![t] = FALSE]
  /\ UNCHANGED <<subp, st, kOf, users, delm, lent, lk, rec, pend, sflag, snap, reading, mopen, mod,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

(* do_execute_subquery -> xqmgr_execute_query with RESULT_CACHE_REQUIRED, lookup half
   (qfile_lookup_list_cache_entry): a hit puts t on the entry and sets list_ent whether or not t was on it
   already; a marked entry with no user is deleted by the lookup; a miss runs the subquery (SubUpdate). *)
SubLookup(t, k) ==
  /\ ph[t] = "subs" /\ k \notin subk[t] /\ subp[t] = NoKey
  /\ LET L == LiveFor(k)
         M == {e \in Ents : st[e] = "live" /\ kOf[e] = k /\ delm[e] /\ users[e] = {}}
     IN IF L # {}
        THEN \E e \in L :
               /\ users' = [users EXCEPT ![e] = @ \cup {t}]
               /\ lent' = [lent EXCEPT ![t] = @ \cup {e}]
               /\ subk' = [subk EXCEPT ![t] = @ \cup {k}]
               /\ UNCHANGED <<st, subp>>
        ELSE /\ st' = [e \in Ents |-> IF e \in M THEN "freed" ELSE st[e]]
             /\ subp' = [subp EXCEPT ![t] = k]
             /\ UNCHANGED <<users, lent, subk>>
  /\ UNCHANGED <<kOf, delm, ph, lk, rec, pend, sflag, snap, reading, mopen, fail, mod, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

(* The update half (qfile_update_list_cache_entry, one list cache section) after the subquery ran: an
   entry of the key still in the hash and used by some transaction is returned as it is, without t's index,
   and xqmgr_execute_query still sets it as list_ent; one with no user gets t; with none a fresh entry holds
   t. The marked entries are in the hash until deleted. *)
SubUpdate(t) ==
  /\ subp[t] # NoKey
  /\ LET k == subp[t]
         H == {e \in Ents : st[e] = "live" /\ kOf[e] = k}
         F == {e \in Ents : st[e] = "fresh"}
     IN /\ subk' = [subk EXCEPT ![t] = @ \cup {k}]
        /\ IF H # {}
           THEN \E e \in H :
                  /\ users' = IF users[e] = {} \/ Fix = "register" THEN [users EXCEPT ![e] = @ \cup {t}]
                              ELSE users
                  /\ lent' = [lent EXCEPT ![t] = @ \cup {e}]
                  /\ UNCHANGED <<st, kOf>>
           ELSE IF F # {}
           THEN \E f \in F :
                  /\ st' = [st EXCEPT ![f] = "live"]
                  /\ kOf' = [kOf EXCEPT ![f] = k]
                  /\ users' = [users EXCEPT ![f] = {t}]
                  /\ lent' = [lent EXCEPT ![t] = @ \cup {f}]
           ELSE UNCHANGED <<st, kOf, users, lent>>
  /\ subp' = [subp EXCEPT ![t] = NoKey]
  /\ UNCHANGED <<delm, ph, lk, rec, pend, sflag, snap, reading, mopen, fail, mod, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

\* A transaction whose statement carries no QUERY_CACHE subquery (the INSERT of a third session).
DmlOnly(t) ==
  /\ ph[t] = "subs" /\ subk[t] = {} /\ subp[t] = NoKey
  /\ ph' = [ph EXCEPT ![t] = "done"]
  /\ UNCHANGED <<st, kOf, users, delm, subk, subp, lent, lk, rec, pend, sflag, snap, reading, mopen, fail, mod,
                 runs, uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

(* The client ends the subquery queries it ran so far with a later request (xqmgr_end_query, list_ent). *)
EndLents(t) ==
  /\ uafLent' = (uafLent \/ \E e \in lent[t] : st[e] # "live")
  /\ users' = [e \in Ents |-> IF e \in lent[t] THEN users[e] \ {t} ELSE users[e]]
  /\ st' = [e \in Ents |-> IF e \in lent[t] /\ st[e] = "live" /\ users[e] \ {t} = {} /\ delm[e]
                           THEN "freed" ELSE st[e]]
  /\ lent' = [lent EXCEPT ![t] = {}]
  /\ UNCHANGED delm

Flush(t) ==
  /\ ph[t] = "subs" /\ lent[t] # {}
  /\ EndLents(t)
  /\ UNCHANGED <<kOf, ph, subk, subp, lk, rec, pend, sflag, snap, reading, mopen, fail, mod, runs,
                 uafRec, freedByRec, oomed, pxBoth, preWork>>

MainStart(t) ==
  /\ ph[t] = "subs" /\ subk[t] # {} /\ subp[t] = NoKey
  /\ ph' = [ph EXCEPT ![t] = "exec"]
  /\ lk' = [lk EXCEPT ![t] = subk[t]]
  /\ mopen' = [mopen EXCEPT ![t] = TRUE]
  /\ UNCHANGED <<st, kOf, users, delm, subk, subp, lent, rec, pend, sflag, snap, reading, fail, mod,
                 runs, uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

(* qexec_execute_subquery_for_result_cache: qfile_lookup_list_cache_entry under CSECT_QPROC_LIST_CACHE.
   registered = t was not on the entry and the lookup put it there. A miss fails the statement
   (ER_QPROC_RESULT_CACHE_INVALID). The thread is the leader or a px worker with the parent's tran index. *)
MainLookup(t, w, k) ==
  /\ ph[t] = "exec" /\ ~fail[t] /\ k \in lk[t] /\ pend[<<t, w>>] = None /\ ~sflag[<<t, w>>]
  /\ lk' = [lk EXCEPT ![t] = @ \ {k}]
  /\ IF LiveFor(k) = {}
     THEN /\ fail' = [fail EXCEPT ![t] = TRUE]
          /\ UNCHANGED <<users, pend, reading>>
     ELSE \E e \in LiveFor(k) :
            LET reg == t \notin users[e] IN
            /\ users' = IF Mutant = "release" /\ reg THEN users ELSE [users EXCEPT ![e] = @ \cup {t}]
            /\ reading' = [reading EXCEPT ![t] = @ \cup {e}]
            /\ pend' = [pend EXCEPT ![<<t, w>>] =
                          IF Mutant \in {"base", "release"} THEN None
                          ELSE IF Mutant = "always" THEN e
                          ELSE IF reg THEN e ELSE None]
            /\ UNCHANGED fail
  /\ UNCHANGED <<st, kOf, delm, ph, subk, subp, lent, rec, sflag, snap, mopen, mod, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

(* qmgr_add_sub_list_cache_entry: find the query entry and append under tran_entry_p->mutex. *)
MainAdd(t, w) ==
  /\ Mutant # "unlocked"
  /\ pend[<<t, w>>] # None
  /\ rec' = [rec EXCEPT ![t] = @ \cup {pend[<<t, w>>]}]
  /\ pend' = [pend EXCEPT ![<<t, w>>] = None]
  /\ pxBoth' = (pxBoth \/ \E x \in TT : x[1] = t /\ x[2] # w /\ pend[x] # None)
  /\ UNCHANGED <<st, kOf, users, delm, ph, subk, subp, lent, lk, sflag, snap, reading, mopen, fail, mod,
                 runs, uafRec, uafLent, freedByRec, oomed, preWork>>

\* Mutant "unlocked": the append read and wrote outside the mutex, two steps.
AddRead(t, w) ==
  /\ Mutant = "unlocked"
  /\ pend[<<t, w>>] # None /\ ~sflag[<<t, w>>]
  /\ sflag' = [sflag EXCEPT ![<<t, w>>] = TRUE]
  /\ snap' = [snap EXCEPT ![<<t, w>>] = rec[t]]
  /\ UNCHANGED <<st, kOf, users, delm, ph, subk, subp, lent, lk, rec, pend, reading, mopen, fail, mod,
                 runs, uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

AddWrite(t, w) ==
  /\ Mutant = "unlocked"
  /\ sflag[<<t, w>>]
  /\ rec' = [rec EXCEPT ![t] = snap[<<t, w>>] \cup {pend[<<t, w>>]}]
  /\ pend' = [pend EXCEPT ![<<t, w>>] = None]
  /\ sflag' = [sflag EXCEPT ![<<t, w>>] = FALSE]
  /\ snap' = [snap EXCEPT ![<<t, w>>] = {}]
  /\ UNCHANGED <<st, kOf, users, delm, ph, subk, subp, lent, lk, reading, mopen, fail, mod, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

(* The append fails for memory: the caller ends the use at once and the statement fails. *)
AddOOM(t, w) ==
  /\ OOM
  /\ pend[<<t, w>>] # None /\ ~sflag[<<t, w>>]
  /\ LET e == pend[<<t, w>>] IN
     /\ IF Mutant = "oomleak"
        THEN UNCHANGED <<users, st, delm, uafRec>>
        ELSE /\ EndUse(t, e, FALSE)
             /\ uafRec' = (uafRec \/ st[e] # "live")
     /\ reading' = [reading EXCEPT ![t] = @ \ {e}]
  /\ pend' = [pend EXCEPT ![<<t, w>>] = None]
  /\ fail' = [fail EXCEPT ![t] = TRUE]
  /\ oomed' = TRUE
  /\ UNCHANGED <<kOf, ph, subk, subp, lent, lk, rec, sflag, snap, mopen, mod, runs, uafLent,
                 freedByRec, pxBoth, preWork>>

\* The main query has read the subquery lists; its result is fetched from its own list file.
MainDone(t) ==
  /\ ph[t] = "exec" /\ (lk[t] = {} \/ fail[t])
  /\ \A w \in Thr : pend[<<t, w>>] = None /\ ~sflag[<<t, w>>]
  /\ ph' = [ph EXCEPT ![t] = "fetch"]
  /\ reading' = [reading EXCEPT ![t] = {}]
  /\ lk' = [lk EXCEPT ![t] = {}]
  /\ UNCHANGED <<st, kOf, users, delm, subk, subp, lent, rec, pend, sflag, snap, mopen, fail, mod, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

EndSubs(t) ==
  /\ ph[t] = "fetch"
  /\ EndLents(t)
  /\ ph' = [ph EXCEPT ![t] = "endq"]
  /\ UNCHANGED <<kOf, subk, subp, lk, rec, pend, sflag, snap, reading, mopen, fail, mod, runs,
                 uafRec, freedByRec, oomed, pxBoth, preWork>>

(* xqmgr_end_query -> qmgr_free_query_entry -> qmgr_end_use_of_sub_list_cache_entries: the array is
   detached under the mutex, then each recorded use ends (EndAll). *)
EndQ(t) ==
  /\ ph[t] = "endq"
  /\ EndAll(t, rec[t], FALSE)
  /\ uafRec' = (uafRec \/ Gone(rec[t]))
  /\ freedByRec' = (freedByRec \/ FreesMarked(t, rec[t]))
  /\ rec' = [rec EXCEPT ![t] = {}]
  /\ mopen' = [mopen EXCEPT ![t] = FALSE]
  /\ ph' = [ph EXCEPT ![t] = "done"]
  /\ UNCHANGED <<kOf, subk, subp, lent, lk, pend, sflag, snap, reading, fail, mod, runs, uafLent, oomed, pxBoth,
                 preWork>>

\* A holdable or unclosed result keeps the main query entry until the commit.
KeepOpen(t) ==
  /\ ph[t] = "endq"
  /\ ph' = [ph EXCEPT ![t] = "done"]
  /\ UNCHANGED <<st, kOf, users, delm, subk, subp, lent, lk, rec, pend, sflag, snap, reading, mopen, fail, mod, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

\* A DML statement of the same transaction on a subquery table (qmgr_add_modified_class).
Write(t, k) ==
  /\ ph[t] = "done" /\ k \notin mod[t]
  /\ mod' = [mod EXCEPT ![t] = @ \cup {k}]
  /\ UNCHANGED <<st, kOf, users, delm, ph, subk, subp, lent, lk, rec, pend, sflag, snap, reading, mopen, fail, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

(* xcache_invalidate_entries / xcache_cleanup -> qfile_clear_list_cache by a thread of t (DDL, plan cache
   cleanup): marker = true with t's index. With no query entry of t open it is a statement of its own;
   OpenInval also lets it run while the main query entry is open (the case the client shapes measured on
   the head build never produce: csql ends the main query within its statement, CAS and PL record nothing,
   a statement calling a stored function runs without the subquery cache). *)
SameInv(t, e) ==
  /\ st[e] = "live"
  /\ \/ ph[t] = "done" /\ ~mopen[t]
     \/ OpenInval /\ mopen[t] /\ ph[t] \in {"fetch", "endq", "done"}
  /\ EndUse(t, e, TRUE)
  /\ UNCHANGED <<kOf, ph, subk, subp, lent, lk, rec, pend, sflag, snap, reading, mopen, fail, mod, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

---------------------------------------------------------------------------
\* qmgr_clear_trans_wakeup (commit, abort, client death).

Rel(t) == {e \in Ents : st[e] = "live" /\ kOf[e] \in mod[t]}

(* With modified classes the head ends every query entry's recorded uses first (the pre loop). *)
CommitStart(t) ==
  /\ ph[t] = "done"
  /\ IF mod[t] # {} /\ Mutant # "nopre"
     THEN /\ EndAll(t, rec[t], FALSE)
          /\ uafRec' = (uafRec \/ Gone(rec[t]))
          /\ freedByRec' = (freedByRec \/ FreesMarked(t, rec[t]))
          /\ preWork' = (preWork \/ rec[t] # {})
          /\ rec' = [rec EXCEPT ![t] = {}]
     ELSE UNCHANGED <<users, st, delm, uafRec, freedByRec, preWork, rec>>
  /\ ph' = [ph EXCEPT ![t] = IF mod[t] # {} THEN "cinv" ELSE "cpost"]
  /\ UNCHANGED <<kOf, subk, subp, lent, lk, pend, sflag, snap, reading, mopen, fail, mod, runs, uafLent, oomed,
                 pxBoth>>

(* qmgr_clear_relative_cache_entries -> xcache_invalidate_qcaches -> qfile_clear_list_cache: every entry of
   a related XASL ends t's use with marker = true. *)
CommitInv(t) ==
  /\ ph[t] = "cinv"
  /\ EndAll(t, Rel(t), TRUE)
  /\ ph' = [ph EXCEPT ![t] = "cpost"]
  /\ UNCHANGED <<kOf, subk, subp, lent, lk, rec, pend, sflag, snap, reading, mopen, fail, mod, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

Abort(t) ==
  /\ ph[t] = "done"
  /\ ph' = [ph EXCEPT ![t] = "cpost"]
  /\ UNCHANGED <<st, kOf, users, delm, subk, subp, lent, lk, rec, pend, sflag, snap, reading, mopen, fail, mod, runs,
                 uafRec, uafLent, freedByRec, oomed, pxBoth, preWork>>

\* The post loop frees the query entries (qmgr_free_query_entry); the transaction ends.
CommitPost(t) ==
  /\ ph[t] = "cpost"
  /\ EndAll(t, rec[t], FALSE)
  /\ uafRec' = (uafRec \/ Gone(rec[t]))
  /\ freedByRec' = (freedByRec \/ FreesMarked(t, rec[t]))
  /\ rec' = [rec EXCEPT ![t] = {}]
  /\ mopen' = [mopen EXCEPT ![t] = FALSE]
  /\ mod' = [mod EXCEPT ![t] = {}]
  /\ ph' = [ph EXCEPT ![t] = "idle"]
  /\ UNCHANGED <<kOf, subk, subp, lent, lk, pend, sflag, snap, reading, fail, runs, uafLent, oomed, pxBoth, preWork>>

Done ==
  /\ \A t \in Trans : ph[t] = "idle" /\ runs[t] = MaxRuns
  /\ UNCHANGED vars

Next ==
  \/ \E t \in Trans :
       \/ Begin(t) \/ DmlOnly(t) \/ Flush(t) \/ MainStart(t) \/ MainDone(t) \/ EndSubs(t) \/ EndQ(t) \/ KeepOpen(t)
       \/ CommitStart(t) \/ CommitInv(t) \/ Abort(t) \/ CommitPost(t)
       \/ SubUpdate(t)
       \/ \E k \in Keys : SubLookup(t, k) \/ Write(t, k)
       \/ \E w \in Thr : MainAdd(t, w) \/ AddRead(t, w) \/ AddWrite(t, w) \/ AddOOM(t, w)
       \/ \E w \in Thr, k \in Keys : MainLookup(t, w, k)
       \/ \E e \in Ents : SameInv(t, e)
  \/ Done

Spec == Init /\ [][Next]_vars

---------------------------------------------------------------------------
\* Claims (MAP.md).

TypeOK ==
  /\ \A e \in Ents : st[e] \in {"fresh", "live", "freed"} /\ kOf[e] \in Keys \cup {NoKey}
                    /\ users[e] \subseteq Trans /\ delm[e] \in BOOLEAN
  /\ \A t \in Trans : ph[t] \in {"idle", "subs", "exec", "fetch", "endq", "done", "cinv", "cpost"}
                     /\ subk[t] \subseteq Keys /\ subp[t] \in Keys \cup {NoKey} /\ lent[t] \subseteq Ents /\ lk[t] \subseteq Keys
                     /\ rec[t] \subseteq Ents /\ reading[t] \subseteq Ents /\ mopen[t] \in BOOLEAN
                     /\ fail[t] \in BOOLEAN /\ mod[t] \subseteq Keys /\ runs[t] >= 0 /\ runs[t] <= MaxRuns
  /\ \A x \in TT : pend[x] \in Ents \cup {None} /\ sflag[x] \in BOOLEAN /\ snap[x] \subseteq Ents

\* C1: a transaction that ended leaves its index on no entry.
NoLeak == \A t \in Trans : ph[t] = "idle" => \A e \in Ents : st[e] = "live" => t \notin users[e]
\* C2: no recorded use ends on a freed entry.
NoUafRec == ~uafRec
\* C6: an entry whose list the main query reads stays in the cache until the main query has read it.
Protect == \A t \in Trans : \A e \in reading[t] : st[e] = "live"
\* Not a claim: a list_ent use of develop ended on a freed entry (CBRD-28701 and the update's in-use branch).
NoUafLent == ~uafLent

\* Who ends t's use of e: exactly one holder of t.
Holders(t, e) ==
  (IF e \in lent[t] THEN 1 ELSE 0) + (IF e \in rec[t] THEN 1 ELSE 0)
  + Cardinality({w \in Thr : pend[<<t, w>>] = e})

\* Every index of t on a live entry has a holder of t that will end it (no leak).
Own == \A t \in Trans : \A e \in Ents : st[e] = "live" /\ t \in users[e] => Holders(t, e) >= 1
\* A use the main query recorded or is about to record keeps t's index on a live entry, and no other holder
\* of t can end that index first.
RecLive == \A t \in Trans : \A e \in Ents :
             (e \in rec[t] \/ \E w \in Thr : pend[<<t, w>>] = e)
               => st[e] = "live" /\ t \in users[e] /\ Holders(t, e) = 1
ReadOwned == \A t \in Trans : \A e \in reading[t] : t \in users[e]
\* With the candidate fix every list_ent holder carries t's index.
LentLive == Fix = "register" => \A t \in Trans : \A e \in lent[t] : st[e] = "live" /\ t \in users[e]
NoPendIdle == \A x \in TT : ph[x[1]] # "exec" => pend[x] = None /\ ~sflag[x]
PhaseWF ==
  \A t \in Trans :
    /\ ph[t] = "idle" => lent[t] = {} /\ rec[t] = {} /\ ~mopen[t] /\ mod[t] = {}
    /\ ph[t] \in {"idle", "subs"} => rec[t] = {} /\ ~mopen[t] /\ lk[t] = {}
    /\ ph[t] # "exec" => reading[t] = {}
    /\ ph[t] \in {"endq", "done", "cinv", "cpost"} => lent[t] = {}
    /\ ph[t] \in {"exec", "fetch", "endq"} => mopen[t]
    /\ rec[t] # {} => mopen[t]
    /\ ph[t] = "cinv" /\ Mutant # "nopre" => rec[t] = {}
    /\ ph[t] \notin {"exec", "fetch"} => lk[t] = {}
    /\ ph[t] = "fetch" => lk[t] = {}
    /\ lk[t] \subseteq subk[t]
    /\ subp[t] # NoKey => ph[t] = "subs" /\ subp[t] \notin subk[t]
    /\ ph[t] \in {"subs", "exec", "fetch"} => lent[t] \subseteq {e \in Ents : kOf[e] \in subk[t]}

IndInv ==
  /\ TypeOK
  /\ PhaseWF
  /\ NoPendIdle
  /\ Own
  /\ RecLive
  /\ ReadOwned
  /\ LentLive
  /\ NoLeak
  /\ NoUafRec
  /\ Protect

\* Witnesses (expected violated).
NotRecorded == \A t \in Trans : rec[t] = {}
NotFreedByRec == ~freedByRec
NotOOM == ~oomed
NotPxBoth == ~pxBoth
NotKeptOpenAtCommit == ~preWork

CInit ==
  /\ Trans = {"t1", "t2"} /\ Keys = {"k1", "k2"} /\ Ents = {"e1", "e2", "e3"} /\ Thr = {"L", "W"}
  /\ MaxRuns = 2 /\ Mutant = "none" /\ OpenInval = FALSE /\ OOM = TRUE /\ Fix = "register"
=============================================================================
