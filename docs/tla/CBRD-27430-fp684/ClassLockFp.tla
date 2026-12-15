---------------------------- MODULE ClassLockFp ----------------------------
(* The fastpath of weak class locks (workspace #684, CBRD-27430): locks of one class, one hash partition of the
   close counter. A weak lock (IS, IX) the transaction asks for while the counter reads 0 is kept only in the
   transaction's own hold list (fp), under its hold_mutex. A strong request (S, X) raises the counter, takes the
   resource mutex and moves every transaction's fastpath entry into the resource's holder list (shg) before it is
   judged. MAP.md has the claims and the refinement map.

   The resource mutex and the hold mutexes are not variables: the resource mutex is held by the process whose pc
   is a ResHeld label, hold_mutex of t by t while pc[t] is "f_read" or "f_dec". A scan of another transaction's
   hold list is one step that waits for that transaction to be outside those two labels. *)
EXTENDS Integers, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    Trans,
    \* @type: Set(Str);
    Heavy,        \* the transactions that may make MaxOps requests, early releases and demotions; the others make 1
    \* @type: Int;
    MaxOps,
    \* @type: Int;
    EnvOps,       \* raises and drops of the counter by another class of the same hash partition
    \* @type: Int;
    RdRuns,       \* runs of a reader of the holder list (lockdb, lock_class_has_other_writer)
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Str -> Str;
    pc,
    \* @type: Str -> Str;
    req,          \* the mode asked for
    \* @type: Str -> Str;
    obs,          \* what the request found under hold_mutex: "none", "fp", "sh"
    \* @type: Str -> Bool;
    sawZero,      \* the counter read 0
    \* @type: Str -> Bool;
    counted,      \* the request raised the counter and has not given it to the entry or dropped it
    \* @type: Str -> Bool;
    flag,         \* the transaction's entry holds one count (a strong grant)
    \* @type: Str -> Str;
    fp,           \* granted mode of the fastpath entry, or "none"
    \* @type: Str -> Str;
    shg,          \* granted mode of the entry in the resource's holder list, or "none"
    \* @type: Str -> Str;
    shb,          \* mode a holder waits to convert to, or "none"
    \* @type: Str -> Str;
    wm,           \* mode a waiter (not a holder) waits for, or "none"
    \* @type: Str -> Int;
    wt,           \* the waiter's place in the queue: smaller is earlier, 0 when not waiting
    \* @type: Int;
    nextTicket,
    \* @type: Str -> Str;
    n2,           \* the non2pl entry: "none", a mode, or "incon"
    \* @type: Int;
    cnt,          \* the close counter of the partition
    \* @type: Int;
    pdec,         \* counts the resource mutex holder still has to drop (non2pl entries it freed)
    \* @type: Str -> Set(Str);
    scan,         \* hold lists a transfer still has to visit
    \* @type: Str -> Str;
    ret,          \* how the request ended
    \* @type: Str -> Str;
    nxt,          \* where the process goes after it leaves the resource mutex
    \* @type: Str -> Int;
    ops,
    \* @type: Str -> Bool;
    rf,           \* the release read is_fastpath as set, with no mutex
    \* @type: Str -> Str;
    kind,         \* the release: "commit", "non2pl", "plain"
    \* @type: Str -> Bool;
    retried,
    \* @type: Int;
    envCnt,
    \* @type: Int;
    envLeft,
    \* @type: Str;
    rpc,          \* the reader
    \* @type: Set(Str);
    rscan,
    \* @type: Int;
    rdLeft,
    \* @type: Bool;
    missed,       \* ghost: the reader read the holder list while a fastpath entry existed
    \* @type: Bool;
    slowWeak,     \* ghost: a weak request that read 0 and had no shared entry took the resource mutex
    \* @type: Bool;
    leak,         \* ghost: a commit ended with a lock of the transaction left
    \* @type: Bool;
    moved,        \* ghost, for witnesses: a transfer moved an entry
    \* @type: Bool;
    reopened      \* ghost, for witnesses: a fastpath grant after a count was dropped

vars == <<pc, req, obs, sawZero, counted, flag, fp, shg, shb, wm, wt, nextTicket, n2, cnt, pdec, scan, ret, nxt,
          ops, rf, kind, retried, envCnt, envLeft, rpc, rscan, rdLeft, missed, slowWeak, leak, moved, reopened>>

Modes == {"IS", "IX", "S", "X"}
Weak(m) == m \in {"IS", "IX"}
Strong(m) == m \in {"S", "X"}

\* lock_Comp, with "none" compatible with everything
Compat(a, b) ==
    \/ a = "none" \/ b = "none"
    \/ (a = "IS" /\ b \in {"IS", "IX", "S"})
    \/ (a = "IX" /\ b \in {"IS", "IX"})
    \/ (a = "S" /\ b \in {"IS", "S"})

\* lock_Conv; SIX is taken as X
Sup(a, b) ==
    IF a = "none" THEN b
    ELSE IF b = "none" THEN a
    ELSE IF a = b THEN a
    ELSE IF a = "IS" THEN b
    ELSE IF b = "IS" THEN a
    ELSE "X"

Lower(m) == IF m = "X" THEN "IX" ELSE "IS"

\* the count a class non2pl entry holds
N2W == IF Mutant = "non2pl_not_counted" THEN 0 ELSE 1

ResHeldT == {"r_scan", "decide", "g_unl", "ut_move", "ur_inc", "ur_dec", "ur_set", "d_dec"}
ResHeldR == {"k_scan", "k_read"}
ResFree == (\A t \in Trans : pc[t] \notin ResHeldT) /\ rpc \notin ResHeldR
HoldFree(t) == pc[t] \notin (IF Mutant = "read_outside_mutex" THEN {"f_dec"}
                              ELSE IF Mutant = "res_inside_hold" THEN {"f_read", "f_dec", "s_cnt", "r_lock", "x_lock"}
                              ELSE {"f_read", "f_dec"})

\* the granted mode of t, wherever its entry is
G(t) == IF fp[t] # "none" THEN fp[t] ELSE shg[t]

OthersCompat(g, t, m) == \A u \in Trans : u = t \/ Compat(m, g[u])
\* total_holders_mode: granted and blocked modes of every holder
TotalCompat(g, b, m) == \A u \in Trans : Compat(m, g[u]) /\ Compat(m, b[u])
WaitersCompat(w, m) == \A u \in Trans : Compat(m, w[u])

Asleep(t) == pc[t] = "sleep"

\* lock_update_non2pl_list for a grant of m to t: other transactions' incompatible non2pl entries become "incon"
\* @type: (Str -> Str, Str, Str) => (Str -> Str);
MarkIncon(n, t, m) ==
    [u \in Trans |-> IF u = t THEN "none"
                     ELSE IF n[u] \in Modes /\ ~Compat(m, n[u]) THEN "incon" ELSE n[u]]

\* one grant of lock_grant_blocked_holder / lock_grant_blocked_waiter, or the state unchanged.
\* A record: g, b, w, k (tickets), n (non2pl), d (non2pl entries of the granted freed: counts to drop).
\* @typeAlias: tab = { g: Str -> Str, b: Str -> Str, w: Str -> Str, k: Str -> Int, n: Str -> Str, d: Int };
\* @type: ($tab, Str) => Bool;
HolderGrantable(s, t) == Asleep(t) /\ s.b[t] # "none" /\ OthersCompat(s.g, t, s.b[t])
\* @type: ($tab, Str) => Bool;
QHead(s, t) == s.w[t] # "none" /\ \A u \in Trans : s.w[u] = "none" \/ s.k[t] <= s.k[u]
\* @type: ($tab, Str) => Bool;
WaiterGrantable(s, t) == QHead(s, t) /\ Asleep(t) /\ TotalCompat(s.g, s.b, s.w[t])

\* @type: ($tab) => $tab;
SettleOne(s) ==
    IF \E t \in Trans : HolderGrantable(s, t)
    THEN LET t == CHOOSE x \in Trans : HolderGrantable(s, x)
             m == s.b[t]
         IN [s EXCEPT !.g[t] = m, !.b[t] = "none", !.n = MarkIncon(s.n, t, m),
                      !.d = s.d + (IF s.n[t] # "none" THEN N2W ELSE 0)]
    ELSE IF \E t \in Trans : WaiterGrantable(s, t)
    THEN LET t == CHOOSE x \in Trans : WaiterGrantable(s, x)
             m == s.w[t]
         IN [s EXCEPT !.g[t] = m, !.w[t] = "none", !.k[t] = 0, !.n = MarkIncon(s.n, t, m),
                      !.d = s.d + (IF s.n[t] # "none" THEN N2W ELSE 0)]
    ELSE s

\* every transaction is granted at most once in a settle, so |Trans| <= 3 rounds reach the fixpoint
\* @type: ($tab) => $tab;
Settle(s) ==
    LET s1 == SettleOne(s) IN
    LET s2 == SettleOne(s1) IN
    SettleOne(s2)

ASSUME Assm ==
    /\ Cardinality(Trans) <= 3 /\ Heavy \subseteq Trans
    /\ MaxOps \in Nat /\ EnvOps \in Nat /\ RdRuns \in Nat
    /\ Mutant \in {"none", "h1_no_transfer_existing_holder", "h2_double_count_retry", "h3_reader_no_transfer",
                   "no_counter_check", "read_outside_mutex", "scan_no_hold_mutex", "non2pl_not_counted",
                   "free_before_non2pl", "demote_dec_first", "reader_no_count", "always_slow",
                   "release_no_recheck", "no_drop_on_failure", "demote_no_settle", "res_inside_hold"}

Init ==
    /\ pc = [t \in Trans |-> "idle"]
    /\ req = [t \in Trans |-> "none"]
    /\ obs = [t \in Trans |-> "none"]
    /\ sawZero = [t \in Trans |-> FALSE]
    /\ counted = [t \in Trans |-> FALSE]
    /\ flag = [t \in Trans |-> FALSE]
    /\ fp = [t \in Trans |-> "none"]
    /\ shg = [t \in Trans |-> "none"]
    /\ shb = [t \in Trans |-> "none"]
    /\ wm = [t \in Trans |-> "none"]
    /\ wt = [t \in Trans |-> 0]
    /\ nextTicket = 1
    /\ n2 = [t \in Trans |-> "none"]
    /\ cnt = 0
    /\ pdec = 0
    /\ scan = [t \in Trans |-> {}]
    /\ ret = [t \in Trans |-> "none"]
    /\ nxt = [t \in Trans |-> "idle"]
    /\ ops = [t \in Trans |-> IF t \in Heavy THEN MaxOps ELSE 1]
    /\ rf = [t \in Trans |-> FALSE]
    /\ kind = [t \in Trans |-> "none"]
    /\ retried = [t \in Trans |-> FALSE]
    /\ envCnt = 0
    /\ envLeft = EnvOps
    /\ rpc = "k_idle"
    /\ rscan = {}
    /\ rdLeft = RdRuns
    /\ missed = FALSE
    /\ slowWeak = FALSE
    /\ leak = FALSE
    /\ moved = FALSE
    /\ reopened = FALSE

ReqVars == <<req, obs, sawZero, retried>>
TabVars == <<shg, shb, wm, wt, nextTicket>>
\* @type: <<Int, Int>>;
EnvVars == <<envCnt, envLeft>>
RdVars == <<rpc, rscan, rdLeft, missed>>
\* @type: <<Bool, Bool, Bool, Bool>>;
Ghosts == <<slowWeak, leak, moved, reopened>>

Holds(t) == fp[t] # "none" \/ shg[t] # "none"

\* a scan visits the hold lists in transaction order (lock_fp_transfer_all's loop over the transaction indexes): "t<k>" is
\* the transaction of index k, as the recorded runs name them; the transactions are symmetric, so naming them in index
\* order loses no interleaving
\* @type: Seq(Str);
TranNames == <<"t1", "t2", "t3", "t4", "t5", "t6", "t7", "t8", "t9">>
Idx(t) == CHOOSE i \in 1..9 : TranNames[i] = t
FirstOf(S, x) == \A y \in S : Idx(x) <= Idx(y)

\* where a request that is over goes: only one that raised the counter has something left to do
EndPc(t) == IF counted[t] THEN "end" ELSE "idle"
\* a strong request by a transaction whose entry holds no count raises the counter (once)
Raises(t, m) == Strong(m) /\ ~flag[t] /\ (~counted[t] \/ Mutant = "h2_double_count_retry")
\* the pre-existing path: the transaction's shared entry, with no transfer
OldPath(t, m, o) == o = "sh" /\ (Weak(m) \/ flag[t] \/ Mutant = "h1_no_transfer_existing_holder")

\* ---------------------------------------------------------------- a lock request
Request(t, m) ==
    /\ pc[t] = "idle" /\ ops[t] > 0
    /\ req' = [req EXCEPT ![t] = m]
    /\ retried' = [retried EXCEPT ![t] = FALSE]
    /\ ret' = [ret EXCEPT ![t] = "none"]
    /\ ops' = [ops EXCEPT ![t] = ops[t] - 1]
    \* with pthread_mutex_lock (hold_mutex): only t takes its own hold_mutex for more than one step
    /\ pc' = [pc EXCEPT ![t] = "f_read"]
    /\ kind' = [kind EXCEPT ![t] = "none"]
    /\ UNCHANGED <<obs, sawZero, counted, flag, fp, TabVars, n2, cnt, pdec, scan, nxt, rf, EnvVars, RdVars,
                   Ghosts>>

\* pthread_mutex_lock (hold_mutex) of a request that starts over
FLock(t) ==
    /\ pc[t] = "f_lock"
    /\ pc' = [pc EXCEPT ![t] = IF Mutant = "read_outside_mutex" THEN "f_dec" ELSE "f_read"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, n2, cnt, pdec, scan, ret, nxt, ops, rf, kind, EnvVars,
                   RdVars, Ghosts>>

\* the atomic load of the counter
FRead(t) ==
    /\ pc[t] = "f_read"
    /\ sawZero' = [sawZero EXCEPT ![t] = (cnt = 0)]
    /\ pc' = [pc EXCEPT ![t] = IF Mutant = "read_outside_mutex" THEN "f_lock" ELSE "f_dec"]
    /\ UNCHANGED <<req, obs, retried, counted, flag, fp, TabVars, n2, cnt, pdec, scan, ret, nxt, ops, rf, kind,
                   EnvVars, RdVars, Ghosts>>

\* what FDecide finds, and whether the fastpath may grant the request
Found(t) == IF fp[t] # "none" THEN "fp" ELSE IF shg[t] # "none" THEN "sh" ELSE "none"
FastOK(t) ==
    LET zero == sawZero[t] \/ Mutant = "no_counter_check"
    IN /\ Mutant # "always_slow"
       /\ Weak(req[t])
       /\ \/ Found(t) = "none" /\ zero
          \/ Found(t) = "fp" /\ (Sup(req[t], fp[t]) = fp[t] \/ zero)

\* the find and the fastpath grant, then pthread_mutex_unlock (hold_mutex)
FDecide(t) ==
    /\ pc[t] = "f_dec"
    /\ LET m == req[t]
           zero == sawZero[t] \/ Mutant = "no_counter_check"
           o == Found(t)
           nm == Sup(m, fp[t])
           fast == FastOK(t)
       IN /\ obs' = [obs EXCEPT ![t] = o]
          /\ \/ /\ fast
                /\ fp' = [fp EXCEPT ![t] = nm]
                /\ ret' = [ret EXCEPT ![t] = "granted"]
                /\ pc' = [pc EXCEPT ![t] = EndPc(t)]
                /\ reopened' = (reopened \/ (o = "none" /\ \E u \in Trans : ret[u] = "dropped"))
                /\ UNCHANGED slowWeak
             \/ \* not on the fastpath, or the entry could not be allocated
                /\ IF Raises(t, m)
                   THEN pc' = [pc EXCEPT ![t] = "s_cnt"] /\ UNCHANGED ret
                   ELSE IF OldPath(t, m, o) /\ Sup(m, shg[t]) = shg[t]
                   \* dead-ok: a request covered by, or converting, the transaction's shared entry (`XLock`, the holder branches of `Decide`): needs...
                   THEN pc' = [pc EXCEPT ![t] = EndPc(t)] /\ ret' = [ret EXCEPT ![t] = "granted"]
                   ELSE pc' = [pc EXCEPT ![t] = IF OldPath(t, m, o) THEN "x_lock" ELSE "r_lock"] /\ UNCHANGED ret
                /\ slowWeak' = (slowWeak \/ (Mutant = "always_slow" /\ Weak(m) /\ zero /\ o # "sh"))
                /\ UNCHANGED <<fp, reopened>>
    /\ UNCHANGED <<req, sawZero, retried, counted, flag, TabVars, n2, cnt, pdec, scan, nxt, ops, rf, kind, EnvVars,
                   RdVars, leak, moved>>

\* a strong request raises the counter once; a request the transaction's shared entry covers ends here
SCount(t) ==
    /\ pc[t] = "s_cnt"
    /\ LET m == req[t]
           oldpath == OldPath(t, m, obs[t])
       IN /\ cnt' = cnt + 1
          /\ counted' = [counted EXCEPT ![t] = TRUE]
          /\ IF oldpath /\ Sup(m, shg[t]) = shg[t]
             \* dead-ok: `SCount`'s branch for a request on the old path. A request reaches `SCount` only when it raises the counter, and one...
             THEN /\ ret' = [ret EXCEPT ![t] = "granted"]
                  /\ pc' = [pc EXCEPT ![t] = "end"]
                  /\ UNCHANGED scan
             ELSE /\ pc' = [pc EXCEPT ![t] = IF oldpath THEN "x_lock" ELSE "r_lock"]
                  /\ UNCHANGED <<ret, scan>>
    /\ UNCHANGED <<ReqVars, flag, fp, TabVars, n2, pdec, nxt, ops, rf, kind, EnvVars, RdVars, Ghosts>>

\* LK_S_EXISTING_HOLDER takes res_mutex for a conversion of the transaction's shared entry
XLock(t) ==
    /\ pc[t] = "x_lock" /\ ResFree
    \* dead-ok: a request covered by, or converting, the transaction's shared entry (`XLock`, the holder branches of `Decide`): needs...
    /\ scan' = [scan EXCEPT ![t] = {}]
    /\ pc' = [pc EXCEPT ![t] = "decide"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, n2, cnt, pdec, ret, nxt, ops, rf, kind, EnvVars, RdVars,
                   Ghosts>>

\* find_or_insert: a strong request will visit every hold list, a weak one its own if it had a fastpath entry
RLock(t) ==
    /\ pc[t] = "r_lock" /\ ResFree
    /\ scan' = [scan EXCEPT ![t] = IF Strong(req[t]) THEN Trans ELSE IF obs[t] = "fp" THEN {t} ELSE {}]
    /\ pc' = [pc EXCEPT ![t] = "r_scan"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, n2, cnt, pdec, ret, nxt, ops, rf, kind, EnvVars, RdVars,
                   Ghosts>>

\* lock_fp_transfer_all: one hold list under its hold_mutex
RScan(t) ==
    /\ pc[t] = "r_scan"
    /\ IF scan[t] = {}
       THEN /\ pc' = [pc EXCEPT ![t] = "decide"]
            /\ UNCHANGED <<scan, fp, shg, moved>>
       ELSE \E u \in scan[t] :
            /\ FirstOf(scan[t], u)
            /\ HoldFree(u) \/ Mutant = "scan_no_hold_mutex"
            /\ scan' = [scan EXCEPT ![t] = scan[t] \ {u}]
            /\ IF fp[u] # "none"
               THEN /\ shg' = [shg EXCEPT ![u] = fp[u]]
                    /\ fp' = [fp EXCEPT ![u] = "none"]
                    /\ moved' = TRUE
               ELSE UNCHANGED <<fp, shg, moved>>
            /\ UNCHANGED pc
    /\ UNCHANGED <<ReqVars, counted, flag, shb, wm, wt, nextTicket, n2, cnt, pdec, ret, nxt, ops, rf, kind, EnvVars,
                   RdVars, slowWeak, leak, reopened>>

\* LK_S_NEW_REQUESTER and LK_S_EXISTING_HOLDER with res_mutex held
Decide(t) ==
    /\ pc[t] = "decide"
    /\ LET m == req[t]
           nm == Sup(m, shg[t])
           holder == shg[t] # "none"
           can == IF holder THEN OthersCompat(shg, t, nm)
                  ELSE TotalCompat(shg, shb, m) /\ WaitersCompat(wm, m)
       IN \/ \* granted
             /\ holder /\ nm = shg[t]
             \* dead-ok: a request covered by, or converting, the transaction's shared entry (`XLock`, the holder branches of `Decide`): needs...
             /\ ret' = [ret EXCEPT ![t] = "granted"]
             /\ nxt' = [nxt EXCEPT ![t] = EndPc(t)]
             /\ UNCHANGED <<TabVars, n2, pdec, retried>>
          \/ /\ ~(holder /\ nm = shg[t]) /\ can
             /\ shg' = [shg EXCEPT ![t] = nm]
             /\ n2' = MarkIncon(n2, t, IF holder THEN m ELSE nm)
             /\ pdec' = pdec + (IF n2[t] # "none" THEN N2W ELSE 0)
             /\ ret' = [ret EXCEPT ![t] = "granted"]
             /\ nxt' = [nxt EXCEPT ![t] = EndPc(t)]
             /\ UNCHANGED <<shb, wm, wt, nextTicket, retried>>
          \/ \* a conditional request that cannot be granted
             /\ ~(holder /\ nm = shg[t]) /\ ~can
             /\ ret' = [ret EXCEPT ![t] = "timeout"]
             /\ nxt' = [nxt EXCEPT ![t] = EndPc(t)]
             /\ UNCHANGED <<TabVars, n2, pdec, retried>>
          \/ \* it joins the wait
             /\ ~(holder /\ nm = shg[t]) /\ ~can
             /\ IF holder
                \* dead-ok: a request covered by, or converting, the transaction's shared entry (`XLock`, the holder branches of `Decide`): needs...
                THEN /\ shb' = [shb EXCEPT ![t] = nm]
                     /\ UNCHANGED <<wm, wt, nextTicket>>
                ELSE /\ wm' = [wm EXCEPT ![t] = m]
                     /\ wt' = [wt EXCEPT ![t] = nextTicket]
                     /\ nextTicket' = nextTicket + 1
                     /\ UNCHANGED shb
             /\ nxt' = [nxt EXCEPT ![t] = "sleep"]
             /\ UNCHANGED <<shg, n2, pdec, ret, retried>>
          \/ \* no lock entry could be allocated
             /\ ret' = [ret EXCEPT ![t] = "error"]
             /\ nxt' = [nxt EXCEPT ![t] = EndPc(t)]
             /\ UNCHANGED <<TabVars, n2, pdec, retried>>
          \/ \* another thread of the transaction waits on the entry: the request starts over when it wakes
             /\ ~(holder /\ nm = shg[t]) /\ ~can /\ ~retried[t]
             /\ retried' = [retried EXCEPT ![t] = TRUE]
             /\ nxt' = [nxt EXCEPT ![t] = "f_lock"]
             /\ UNCHANGED <<TabVars, n2, pdec, ret>>
    /\ pc' = [pc EXCEPT ![t] = IF pdec' = 0 THEN nxt'[t] ELSE "g_unl"]
    /\ UNCHANGED <<req, obs, sawZero, counted, flag, fp, cnt, scan, ops, rf, kind, EnvVars, RdVars, Ghosts>>

\* the counts of the non2pl entries freed in the section are dropped, then pthread_mutex_unlock (res_mutex)
GUnlock(t) ==
    /\ pc[t] = "g_unl"
    \* dead-ok: a non2pl entry and the drop of its count (`GUnlock`, `URLock`, `UFin`): needs a grant and an early release, fired by...
    /\ cnt' = cnt - pdec
    /\ pdec' = 0
    /\ pc' = [pc EXCEPT ![t] = nxt[t]]
    /\ leak' = (leak \/ (nxt[t] = "idle" /\ kind[t] = "commit" /\ (Holds(t) \/ n2[t] # "none")))
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, n2, scan, ret, nxt, ops, rf, kind, EnvVars, RdVars,
                   slowWeak, moved, reopened>>

\* lock_suspend returns LOCK_RESUMED
Wake(t) ==
    /\ pc[t] = "sleep" /\ shb[t] = "none" /\ wm[t] = "none"
    /\ ret' = [ret EXCEPT ![t] = "granted"]
    /\ pc' = [pc EXCEPT ![t] = EndPc(t)]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, n2, cnt, pdec, scan, nxt, ops, rf, kind, EnvVars, RdVars,
                   Ghosts>>

\* timeout, deadlock victim or interrupt: decided under the thread entry mutex, so no grant comes after it
GiveUp(t) ==
    /\ pc[t] = "sleep" /\ (shb[t] # "none" \/ wm[t] # "none")
    /\ pc' = [pc EXCEPT ![t] = "tmo"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, n2, cnt, pdec, scan, ret, nxt, ops, rf, kind, EnvVars,
                   RdVars, Ghosts>>

\* lock_internal_perform_unlock_object (entry, false, false) of the waiting entry
GiveUpClean(t) ==
    /\ pc[t] = "tmo" /\ ResFree
    /\ LET s == Settle([g |-> shg, b |-> [shb EXCEPT ![t] = "none"], w |-> [wm EXCEPT ![t] = "none"],
                        k |-> [wt EXCEPT ![t] = 0], n |-> n2, d |-> 0])
       IN /\ shg' = s.g /\ shb' = s.b /\ wm' = s.w /\ wt' = s.k /\ n2' = s.n /\ pdec' = s.d
    /\ ret' = [ret EXCEPT ![t] = "timeout"]
    /\ nxt' = [nxt EXCEPT ![t] = EndPc(t)]
    /\ pc' = [pc EXCEPT ![t] = IF pdec' = 0 THEN EndPc(t) ELSE "g_unl"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, nextTicket, cnt, scan, ops, rf, kind, EnvVars, RdVars, Ghosts>>

\* the end of lock_internal_perform_lock_object: the count goes to the granted entry, or is dropped
End(t) ==
    /\ pc[t] = "end"
    /\ IF counted[t]
       THEN IF ret[t] = "granted" /\ ~flag[t]
            THEN /\ flag' = [flag EXCEPT ![t] = TRUE]
                 /\ UNCHANGED <<cnt, ret>>
            ELSE /\ cnt' = IF Mutant = "no_drop_on_failure" THEN cnt ELSE cnt - 1
                 /\ ret' = [ret EXCEPT ![t] = "dropped"]
                 /\ UNCHANGED flag
       \* dead-ok: `End` for a request that raised nothing: such a request goes straight to `idle` (`EndPc`), a reduction of the model.
       ELSE UNCHANGED <<flag, cnt, ret>>
    /\ counted' = [counted EXCEPT ![t] = FALSE]
    /\ pc' = [pc EXCEPT ![t] = "idle"]
    /\ UNCHANGED <<ReqVars, fp, TabVars, n2, pdec, scan, nxt, ops, rf, kind, EnvVars, RdVars, Ghosts>>

\* ---------------------------------------------------------------- releases
\* the read of is_fastpath with no mutex (lock_internal_unlock_entry)
URead(t, k) ==
    /\ pc[t] = "idle"
    /\ \/ k = "commit" /\ (Holds(t) \/ n2[t] # "none")
       \/ k \in {"non2pl", "plain"} /\ Holds(t) /\ ops[t] > 0
    /\ ops' = [ops EXCEPT ![t] = IF k = "commit" THEN ops[t] ELSE ops[t] - 1]
    /\ kind' = [kind EXCEPT ![t] = k]
    /\ rf' = [rf EXCEPT ![t] = fp[t] # "none"]
    /\ pc' = [pc EXCEPT ![t] = IF ~Holds(t) THEN "u_fin" ELSE IF fp[t] # "none" THEN "u_go" ELSE "ur_lock"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, n2, cnt, pdec, scan, ret, nxt, EnvVars, RdVars, Ghosts>>

\* lock_fp_release_entry under hold_mutex, or the way to the shared table
UGo(t) ==
    /\ pc[t] = "u_go"
    /\ IF rf[t] /\ kind[t] = "non2pl"
       \* dead-ok: the early release of a fastpath entry (`UTLock`, `UTMove`): fired by `ClassLockFp.two`.
       THEN /\ pc' = [pc EXCEPT ![t] = "ut_lock"]
            /\ UNCHANGED fp
       ELSE IF rf[t]
       THEN /\ HoldFree(t)
            /\ IF fp[t] # "none" \/ Mutant = "release_no_recheck"
               THEN /\ fp' = [fp EXCEPT ![t] = "none"]
                    /\ pc' = [pc EXCEPT ![t] = "u_fin"]
               ELSE /\ pc' = [pc EXCEPT ![t] = "ur_lock"]
                    /\ UNCHANGED fp
       \* dead-ok: `UGo` when the unlocked read saw no fastpath entry: `URead` sends that release straight to `ur_lock` (IndInv `FpWhere...
       ELSE /\ pc' = [pc EXCEPT ![t] = "ur_lock"]
            /\ UNCHANGED fp
    /\ UNCHANGED <<ReqVars, counted, flag, TabVars, n2, cnt, pdec, scan, ret, nxt, ops, rf, kind, EnvVars, RdVars,
                   Ghosts>>

\* lock_fp_self_transfer_slow: find_or_insert
UTLock(t) ==
    /\ pc[t] = "ut_lock" /\ ResFree
    \* dead-ok: the early release of a fastpath entry (`UTLock`, `UTMove`): fired by `ClassLockFp.two`.
    /\ pc' = [pc EXCEPT ![t] = "ut_move"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, n2, cnt, pdec, scan, ret, nxt, ops, rf, kind, EnvVars,
                   RdVars, Ghosts>>

\* lock_fp_transfer_own, then res_mutex is released
UTMove(t) ==
    /\ pc[t] = "ut_move"
    /\ IF fp[t] # "none"
       \* dead-ok: the early release of a fastpath entry (`UTLock`, `UTMove`): fired by `ClassLockFp.two`.
       THEN /\ shg' = [shg EXCEPT ![t] = fp[t]]
            /\ fp' = [fp EXCEPT ![t] = "none"]
       ELSE UNCHANGED fp /\ UNCHANGED shg
    /\ pc' = [pc EXCEPT ![t] = "ur_lock"]
    /\ UNCHANGED <<ReqVars, counted, flag, shb, wm, wt, nextTicket, n2, cnt, pdec, scan, ret, nxt, ops, rf, kind,
                   EnvVars, RdVars, Ghosts>>

\* the shared release: the entry leaves the holder list; an early release leaves a non2pl entry
URLock(t) ==
    /\ pc[t] = "ur_lock" /\ ResFree
    /\ shg' = [shg EXCEPT ![t] = "none"]
    /\ IF kind[t] = "non2pl"
       \* dead-ok: a non2pl entry and the drop of its count (`GUnlock`, `URLock`, `UFin`): needs a grant and an early release, fired by...
       THEN n2' = [n2 EXCEPT ![t] = IF n2[t] = "none" THEN shg[t]
                                     ELSE IF n2[t] = "incon" \/ ~Compat(shg[t], n2[t]) THEN "incon"
                                     ELSE Sup(shg[t], n2[t])]
       ELSE UNCHANGED n2
    /\ pc' = [pc EXCEPT ![t] = IF Mutant = "free_before_non2pl" THEN "ur_dec" ELSE "ur_inc"]
    \* nxt carries whether lock_add_non2pl_lock made a new entry
    /\ nxt' = [nxt EXCEPT ![t] = IF kind[t] = "non2pl" /\ n2[t] = "none" THEN "new" ELSE "old"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, shb, wm, wt, nextTicket, cnt, pdec, scan, ret, ops, rf, kind,
                   EnvVars, RdVars, Ghosts>>

\* lock_add_non2pl_lock: a new non2pl entry of a class holds one count
URInc(t) ==
    /\ pc[t] = "ur_inc"
    /\ cnt' = IF nxt[t] = "new" /\ Mutant # "non2pl_not_counted" THEN cnt + 1 ELSE cnt
    /\ pc' = [pc EXCEPT ![t] = IF Mutant = "free_before_non2pl" THEN "ur_set" ELSE "ur_dec"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, n2, pdec, scan, ret, nxt, ops, rf, kind, EnvVars, RdVars,
                   Ghosts>>

\* lock_free_entry of the released entry drops the count it held
URDec(t) ==
    /\ pc[t] = "ur_dec"
    /\ cnt' = IF flag[t] THEN cnt - 1 ELSE cnt
    /\ flag' = [flag EXCEPT ![t] = FALSE]
    /\ ret' = [ret EXCEPT ![t] = IF flag[t] THEN "dropped" ELSE ret[t]]
    /\ pc' = [pc EXCEPT ![t] = IF Mutant = "free_before_non2pl" THEN "ur_inc" ELSE "ur_set"]
    /\ UNCHANGED <<ReqVars, counted, fp, TabVars, n2, pdec, scan, nxt, ops, rf, kind, EnvVars, RdVars, Ghosts>>

\* lock_grant_blocked_holder and lock_grant_blocked_waiter
USettle(t) ==
    /\ pc[t] = "ur_set"
    /\ LET s == Settle([g |-> shg, b |-> shb, w |-> wm, k |-> wt, n |-> n2, d |-> 0])
       IN /\ shg' = s.g /\ shb' = s.b /\ wm' = s.w /\ wt' = s.k /\ n2' = s.n /\ pdec' = s.d
    /\ nxt' = [nxt EXCEPT ![t] = "u_fin"]
    /\ pc' = [pc EXCEPT ![t] = IF pdec' = 0 THEN "u_fin" ELSE "g_unl"]
    /\ UNCHANGED <<ReqVars, counted, flag, fp, nextTicket, cnt, scan, ret, ops, rf, kind, EnvVars, RdVars, Ghosts>>

\* lock_unlock_all goes on to the non2pl list; other releases are done
UFin(t) ==
    /\ pc[t] = "u_fin"
    /\ IF kind[t] = "commit" /\ n2[t] # "none"
       THEN /\ ResFree
            \* lock_remove_non2pl
            \* dead-ok: a non2pl entry and the drop of its count (`GUnlock`, `URLock`, `UFin`): needs a grant and an early release, fired by...
            /\ n2' = [n2 EXCEPT ![t] = "none"]
            /\ pdec' = N2W
            /\ nxt' = [nxt EXCEPT ![t] = "idle"]
            /\ pc' = [pc EXCEPT ![t] = IF N2W = 0 THEN "idle" ELSE "g_unl"]
            /\ UNCHANGED leak
       ELSE /\ pc' = [pc EXCEPT ![t] = "idle"]
            /\ leak' = (leak \/ (kind[t] = "commit" /\ Holds(t)))
            /\ UNCHANGED <<n2, pdec, nxt>>
    /\ UNCHANGED <<ReqVars, counted, flag, fp, TabVars, cnt, scan, ret, ops, rf, kind, EnvVars, RdVars, slowWeak,
                   moved, reopened>>

\* ---------------------------------------------------------------- lock_internal_demote_class_lock to a weak mode
DLock(t) ==
    /\ pc[t] = "idle" /\ ops[t] > 0 /\ Strong(shg[t]) /\ flag[t] /\ ResFree
    \* dead-ok: a demotion (`DLock`, `DDec`): fired by `ClassLockFp.two`.
    /\ ops' = [ops EXCEPT ![t] = ops[t] - 1]
    /\ kind' = [kind EXCEPT ![t] = "plain"]
    /\ IF Mutant = "demote_dec_first"
       \* dead-ok: the wrong order of the mutant `demote_dec_first`.
       THEN /\ cnt' = cnt - 1
            /\ flag' = [flag EXCEPT ![t] = FALSE]
            /\ UNCHANGED shg
       ELSE /\ shg' = [shg EXCEPT ![t] = Lower(shg[t])]
            /\ UNCHANGED <<cnt, flag>>
    /\ pc' = [pc EXCEPT ![t] = "d_dec"]
    /\ UNCHANGED <<ReqVars, counted, fp, shb, wm, wt, nextTicket, n2, pdec, scan, ret, nxt, rf, EnvVars, RdVars,
                   Ghosts>>

DDec(t) ==
    /\ pc[t] = "d_dec"
    /\ IF Mutant = "demote_dec_first"
       \* dead-ok: the wrong order of the mutant `demote_dec_first`.
       THEN /\ shg' = [shg EXCEPT ![t] = Lower(shg[t])]
            /\ UNCHANGED <<cnt, flag, ret>>
       ELSE /\ cnt' = cnt - 1
            /\ flag' = [flag EXCEPT ![t] = FALSE]
            /\ ret' = [ret EXCEPT ![t] = "dropped"]
            /\ UNCHANGED shg
    /\ pc' = [pc EXCEPT ![t] = IF Mutant = "demote_no_settle" THEN "u_fin" ELSE "ur_set"]
    /\ UNCHANGED <<ReqVars, counted, fp, shb, wm, wt, nextTicket, n2, pdec, scan, nxt, ops, rf, kind, EnvVars,
                   RdVars, Ghosts>>

\* ---------------------------------------------------------------- a reader of the holder list
KStart ==
    /\ rpc = "k_idle" /\ rdLeft > 0
    \* dead-ok: the reader (`KStart` … `KDec`): fired by `ClassLockFp.reader` and `ClassLockFp.scale-3-reader`.
    /\ rdLeft' = rdLeft - 1
    /\ cnt' = IF Mutant = "reader_no_count" THEN cnt ELSE cnt + 1
    /\ rpc' = "k_lock"
    /\ UNCHANGED <<pc, ReqVars, counted, flag, fp, TabVars, n2, pdec, scan, ret, nxt, ops, rf, kind, EnvVars,
                   rscan, missed, Ghosts>>

KLock ==
    /\ rpc = "k_lock" /\ ResFree
    \* dead-ok: the reader (`KStart` … `KDec`): fired by `ClassLockFp.reader` and `ClassLockFp.scale-3-reader`.
    /\ rscan' = IF Mutant = "h3_reader_no_transfer" THEN {} ELSE Trans
    /\ rpc' = "k_scan"
    /\ UNCHANGED <<pc, ReqVars, counted, flag, fp, TabVars, n2, cnt, pdec, scan, ret, nxt, ops, rf, kind, EnvVars,
                   rdLeft, missed, Ghosts>>

KScan ==
    /\ rpc = "k_scan"
    /\ IF rscan = {}
       \* dead-ok: the reader (`KStart` … `KDec`): fired by `ClassLockFp.reader` and `ClassLockFp.scale-3-reader`.
       THEN /\ rpc' = "k_read"
            /\ UNCHANGED <<rscan, fp, shg, moved>>
       ELSE \E u \in rscan :
            /\ FirstOf(rscan, u)
            /\ HoldFree(u)
            \* dead-ok: the reader (`KStart` … `KDec`): fired by `ClassLockFp.reader` and `ClassLockFp.scale-3-reader`.
            /\ rscan' = rscan \ {u}
            /\ IF fp[u] # "none"
               \* dead-ok: the reader (`KStart` … `KDec`): fired by `ClassLockFp.reader` and `ClassLockFp.scale-3-reader`.
               THEN /\ shg' = [shg EXCEPT ![u] = fp[u]]
                    /\ fp' = [fp EXCEPT ![u] = "none"]
                    /\ moved' = TRUE
               ELSE UNCHANGED <<fp, shg, moved>>
            /\ UNCHANGED rpc
    /\ UNCHANGED <<pc, ReqVars, counted, flag, shb, wm, wt, nextTicket, n2, cnt, pdec, scan, ret, nxt, ops, rf,
                   kind, EnvVars, rdLeft, missed, slowWeak, leak, reopened>>

\* the holder list is read and res_mutex released
KRead ==
    /\ rpc = "k_read"
    \* dead-ok: the reader (`KStart` … `KDec`): fired by `ClassLockFp.reader` and `ClassLockFp.scale-3-reader`.
    /\ missed' = (missed \/ \E u \in Trans : fp[u] # "none")
    /\ rpc' = "k_dec"
    /\ UNCHANGED <<pc, ReqVars, counted, flag, fp, TabVars, n2, cnt, pdec, scan, ret, nxt, ops, rf, kind, EnvVars,
                   rscan, rdLeft, Ghosts>>

KDec ==
    /\ rpc = "k_dec"
    \* dead-ok: the reader (`KStart` … `KDec`): fired by `ClassLockFp.reader` and `ClassLockFp.scale-3-reader`.
    /\ cnt' = IF Mutant = "reader_no_count" THEN cnt ELSE cnt - 1
    /\ rpc' = "k_idle"
    /\ UNCHANGED <<pc, ReqVars, counted, flag, fp, TabVars, n2, pdec, scan, ret, nxt, ops, rf, kind, EnvVars,
                   rscan, rdLeft, missed, Ghosts>>

\* ---------------------------------------------------------------- another class of the same hash partition
EnvRaise ==
    /\ envLeft > 0 /\ envCnt = 0
    \* dead-ok: the other class of the partition (`EnvRaise`, `EnvDrop`): fired by `ClassLockFp.env`.
    /\ envCnt' = 1 /\ cnt' = cnt + 1 /\ envLeft' = envLeft - 1
    /\ UNCHANGED <<pc, ReqVars, counted, flag, fp, TabVars, n2, pdec, scan, ret, nxt, ops, rf, kind, RdVars, Ghosts>>

EnvDrop ==
    /\ envCnt = 1
    \* dead-ok: the other class of the partition (`EnvRaise`, `EnvDrop`): fired by `ClassLockFp.env`.
    /\ envCnt' = 0 /\ cnt' = cnt - 1
    /\ UNCHANGED <<pc, ReqVars, counted, flag, fp, TabVars, n2, pdec, scan, ret, nxt, ops, rf, kind, envLeft,
                   RdVars, Ghosts>>

AllDone ==
    /\ \A t \in Trans : pc[t] = "idle" /\ ops[t] = 0 /\ ~Holds(t) /\ n2[t] = "none"
    /\ rpc = "k_idle" /\ rdLeft = 0 /\ envCnt = 0
Terminating == AllDone /\ UNCHANGED vars

TranStep(t) ==
    \/ \E m \in Modes : Request(t, m)
    \/ FLock(t) \/ FRead(t) \/ FDecide(t) \/ SCount(t) \/ XLock(t) \/ RLock(t) \/ RScan(t) \/ Decide(t)
    \/ GUnlock(t) \/ Wake(t) \/ GiveUp(t) \/ GiveUpClean(t) \/ End(t)
    \/ \E k \in {"commit", "non2pl", "plain"} : URead(t, k)
    \/ UGo(t) \/ UTLock(t) \/ UTMove(t) \/ URLock(t) \/ URInc(t) \/ URDec(t) \/ USettle(t) \/ UFin(t)
    \/ DLock(t) \/ DDec(t)

Next ==
    \/ \E t \in Trans : TranStep(t)
    \/ KStart \/ KLock \/ KScan \/ KRead \/ KDec
    \/ EnvRaise \/ EnvDrop
    \/ Terminating

Spec == Init /\ [][Next]_vars

\* the paths a path test drives (ACTION_CONSTRAINT of the witness and mutant cfgs): a fastpath entry the transaction
\* already holds is regranted without an allocation, so FDecide cannot refuse it
Followable == \A t \in Trans : (pc[t] = "f_dec" /\ Found(t) = "fp" /\ FastOK(t)) => pc'[t] # "r_lock"

\* ================================================================ properties
PcLabels == {"idle", "f_lock", "f_read", "f_dec", "s_cnt", "x_lock", "r_lock", "r_scan", "decide", "g_unl", "sleep",
             "tmo", "end", "u_go", "ut_lock", "ut_move", "ur_lock", "ur_inc", "ur_dec", "ur_set", "u_fin", "d_dec"}
MN == Modes \cup {"none"}

TypeOK ==
    /\ pc \in [Trans -> PcLabels]
    /\ req \in [Trans -> MN]
    /\ obs \in [Trans -> {"none", "fp", "sh"}]
    /\ sawZero \in [Trans -> BOOLEAN]
    /\ counted \in [Trans -> BOOLEAN]
    /\ flag \in [Trans -> BOOLEAN]
    /\ fp \in [Trans -> {"none", "IS", "IX"}]
    /\ shg \in [Trans -> MN]
    /\ shb \in [Trans -> MN]
    /\ wm \in [Trans -> MN]
    /\ wt \in [Trans -> Nat]
    /\ nextTicket \in Nat /\ nextTicket >= 1
    /\ n2 \in [Trans -> MN \cup {"incon"}]
    /\ cnt \in Nat /\ pdec \in Nat
    /\ scan \in [Trans -> SUBSET Trans]
    /\ ret \in [Trans -> {"none", "granted", "timeout", "error", "dropped"}]
    /\ nxt \in [Trans -> {"idle", "end", "sleep", "f_lock", "u_fin", "new", "old"}]
    /\ ops \in [Trans -> Nat]
    /\ rf \in [Trans -> BOOLEAN]
    /\ kind \in [Trans -> {"none", "commit", "non2pl", "plain"}]
    /\ retried \in [Trans -> BOOLEAN]
    /\ envCnt \in {0, 1} /\ envLeft \in Nat
    /\ rpc \in {"k_idle", "k_lock", "k_scan", "k_read", "k_dec"}
    /\ rscan \in SUBSET Trans /\ rdLeft \in Nat
    /\ missed \in BOOLEAN /\ slowWeak \in BOOLEAN /\ leak \in BOOLEAN /\ moved \in BOOLEAN /\ reopened \in BOOLEAN

\* C1: no two transactions hold incompatible modes
Compatible == \A t \in Trans : \A u \in Trans : t = u \/ Compat(G(t), G(u))

\* C2: while a strong lock is held or waited for, every holder is in the resource's holder list
StrongPresent == \E t \in Trans : Strong(shg[t]) \/ Strong(shb[t]) \/ Strong(wm[t])
AllShared == StrongPresent => \A u \in Trans : fp[u] = "none"

\* C3: the counter is exactly the counts its owners hold
B2N(b) == IF b THEN 1 ELSE 0
N2Counted(t) == n2[t] # "none" /\ ~(pc[t] = "ur_inc" /\ nxt[t] = "new")
                /\ ~(Mutant = "free_before_non2pl" /\ pc[t] = "ur_dec" /\ nxt[t] = "new")
RdCounted == rpc \in {"k_lock", "k_scan", "k_read", "k_dec"}
CntExact ==
    cnt = Cardinality({t \in Trans : counted[t]}) + Cardinality({t \in Trans : flag[t]})
          + Cardinality({t \in Trans : N2Counted(t)}) + pdec + envCnt + B2N(RdCounted)

\* C4: with the resource mutex free, no sleeper could be granted
NoGrantableSleeper ==
    ResFree => LET s == [g |-> shg, b |-> shb, w |-> wm, k |-> wt, n |-> n2, d |-> 0]
               IN \A t \in Trans : ~HolderGrantable(s, t) /\ ~WaiterGrantable(s, t)

\* C5: a fastpath entry never stands where the shared grant would have changed a non2pl entry
Non2plSeen ==
    /\ \A t \in Trans : fp[t] # "none" => n2[t] = "none"
    /\ \A t \in Trans : \A u \in Trans : (t # u /\ fp[t] # "none" /\ n2[u] \in Modes) => Compat(fp[t], n2[u])

\* C7: a reader of the holder list reads every holder
ReaderSeesAll == ~missed
\* C8: a weak request that read 0 does not take the resource mutex
FastIsFast == ~slowWeak
\* C9: a commit leaves no lock of the transaction
CommitReleasesAll == ~leak

\* ---------------------------------------------------------------- the inductive invariant
MutexOK ==
    /\ \A t \in Trans : \A u \in Trans : (pc[t] \in ResHeldT /\ pc[u] \in ResHeldT) => t = u
    /\ \A t \in Trans : ~(pc[t] \in ResHeldT /\ rpc \in ResHeldR)
    /\ pdec > 0 => \E t \in Trans : pc[t] = "g_unl"
    /\ \A t \in Trans : scan[t] # {} => pc[t] = "r_scan"
    /\ rscan # {} => rpc = "k_scan"
    /\ \A t \in Trans : pc[t] = "g_unl" => nxt[t] \in {"idle", "end", "f_lock", "u_fin"}

\* one entry of the class per transaction, and where a blocked or waiting one's thread is
Shape ==
    /\ \A t \in Trans : fp[t] # "none" => shg[t] = "none"
    /\ \A t \in Trans : shb[t] # "none" => (shg[t] # "none" /\ wm[t] = "none" /\ pc[t] \in {"sleep", "tmo"})
    /\ \A t \in Trans : wm[t] # "none" => (shg[t] = "none" /\ fp[t] = "none" /\ pc[t] \in {"sleep", "tmo"} /\ wt[t] > 0)
    /\ \A t \in Trans : wm[t] = "none" => wt[t] = 0
    /\ \A t \in Trans : wt[t] < nextTicket
    /\ \A t \in Trans : \A u \in Trans : (t # u /\ wm[t] # "none" /\ wm[u] # "none") => wt[t] # wt[u]
    /\ \A t \in Trans : pc[t] = "tmo" => (shb[t] # "none" \/ wm[t] # "none")
    /\ \A t \in Trans : pc[t] = "sleep" => (shb[t] # "none" \/ wm[t] # "none" \/ shg[t] # "none")
    /\ \A t \in Trans : pc[t] \in {"sleep", "tmo"} => fp[t] = "none"

\* where a process no longer has a fastpath entry
FpWhere ==
    /\ \A t \in Trans : pc[t] \in {"x_lock", "decide", "g_unl", "ur_lock", "ur_inc", "ur_dec", "ur_set", "d_dec"}
                             => fp[t] = "none"
    /\ \A t \in Trans : pc[t] \in {"s_cnt", "r_lock"} => (fp[t] = "none" \/ obs[t] = "fp" \/ Strong(req[t]))
    /\ \A t \in Trans : pc[t] = "r_scan" => (fp[t] = "none" \/ t \in scan[t])
    /\ \A t \in Trans : pc[t] = "u_go" => rf[t]
    /\ \A t \in Trans : pc[t] \in {"ur_inc", "ur_dec"} => shg[t] = "none"

\* who holds a count of its own request
CountShape ==
    /\ \A t \in Trans : counted[t] => (/\ ~flag[t] /\ Strong(req[t])
                                          /\ pc[t] \in {"f_lock", "f_read", "f_dec", "r_lock", "r_scan", "decide",
                                                         "g_unl", "sleep", "tmo", "end"})
    /\ \A t \in Trans : (counted[t] /\ pc[t] \in {"f_lock", "f_read", "f_dec"}) => retried[t]
    /\ \A t \in Trans : (counted[t] /\ pc[t] = "g_unl") => (nxt[t] \in {"end", "f_lock"} /\ (nxt[t] = "f_lock" => retried[t]))
    /\ \A t \in Trans : (pc[t] \in {"r_lock", "r_scan", "decide", "sleep", "tmo"} /\ Strong(req[t]))
                             => (counted[t] \/ flag[t])
    /\ \A t \in Trans : (pc[t] = "x_lock" /\ Strong(req[t])) => flag[t]
    /\ \A t \in Trans : (retried[t] /\ Strong(req[t]) /\ (pc[t] \in {"f_lock", "f_read", "f_dec"} \/ (pc[t] = "g_unl" /\ nxt[t] = "f_lock")))
                             => (counted[t] \/ flag[t])
    /\ \A t \in Trans : pc[t] = "s_cnt" => (Strong(req[t]) /\ ~flag[t] /\ ~counted[t] /\ ~retried[t])

\* a strong mode in the table is covered by a count
StrongOwned ==
    /\ \A t \in Trans : (Strong(shg[t]) /\ ~flag[t])
                             => (/\ counted[t]
                                 /\ \/ (pc[t] = "sleep" /\ shb[t] = "none")
                                    \/ (pc[t] = "end" /\ ret[t] = "granted")
                                    \/ (pc[t] = "g_unl" /\ nxt[t] = "end" /\ ret[t] = "granted"))
    /\ \A t \in Trans : Strong(shb[t]) => (flag[t] \/ counted[t])
    /\ \A t \in Trans : Strong(wm[t]) => counted[t]
    /\ \A t \in Trans : (counted[t] /\ shb[t] # "none") => Strong(shb[t])
    /\ \A t \in Trans : (counted[t] /\ wm[t] # "none") => Strong(wm[t])
    /\ \A t \in Trans : (counted[t] /\ pc[t] = "sleep" /\ shb[t] = "none" /\ wm[t] = "none") => Strong(shg[t])
    /\ \A t \in Trans : (counted[t] /\ ret[t] = "granted" /\ (pc[t] = "end" \/ (pc[t] = "g_unl" /\ nxt[t] = "end")))
                             => Strong(shg[t])
    /\ \A t \in Trans : flag[t] => (shg[t] # "none" \/ pc[t] \in {"ur_inc", "ur_dec"})

\* a strong request that raised the counter has visited u's hold list
PostScan == {"decide", "g_unl", "sleep", "tmo", "end"}
Passed(t, u) == counted[t] /\ (retried[t] \/ pc[t] \in PostScan \/ (pc[t] = "r_scan" /\ u \notin scan[t]))
RPassed(u) == rpc = "k_read" \/ (rpc = "k_scan" /\ u \notin rscan)
\* u has no fastpath entry and is not about to link one
CantLink(u) == fp[u] = "none" /\ ~(pc[u] = "f_dec" /\ sawZero[u])
Closed == \A u \in Trans : CantLink(u)

Closing ==
    /\ \A t \in Trans : \A u \in Trans : Passed(t, u) => CantLink(u)
    /\ (\E t \in Trans : flag[t]) => Closed
    /\ (\E t \in Trans : Strong(n2[t])) => Closed
    /\ \A u \in Trans : RPassed(u) => CantLink(u)
    /\ \A t \in Trans : n2[t] # "none" => CantLink(t)
    /\ \A t \in Trans : Strong(n2[t]) => (flag[t] \/ N2Counted(t))

SharedCompat == \A t \in Trans : \A u \in Trans : t = u \/ Compat(shg[t], shg[u])

\* the table is settled but between a removal or a lowering and its grants
Settled ==
    LET s == [g |-> shg, b |-> shb, w |-> wm, k |-> wt, n |-> n2, d |-> 0]
    IN \A t \in Trans : ~HolderGrantable(s, t) /\ ~WaiterGrantable(s, t)
SettledUnless == (\A t \in Trans : pc[t] \notin {"ur_inc", "ur_dec", "ur_set", "d_dec"}) => Settled

ReleaseShape ==
    /\ \A t \in Trans : kind[t] = "commit" => pc[t] \in {"idle", "u_go", "ur_lock", "ur_inc", "ur_dec", "ur_set", "u_fin", "g_unl"}
    /\ \A t \in Trans : (kind[t] = "commit" /\ pc[t] \in {"ur_inc", "ur_dec", "ur_set", "u_fin", "g_unl"}) => ~Holds(t)
    /\ \A t \in Trans : (kind[t] = "commit" /\ pc[t] = "g_unl" /\ nxt[t] = "idle") => n2[t] = "none"
    /\ \A t \in Trans : (kind[t] = "commit" /\ pc[t] = "g_unl") => nxt[t] \in {"idle", "u_fin"}
    /\ \A t \in Trans : pc[t] \in {"ur_inc", "ur_dec"} => nxt[t] \in {"new", "old"}
    /\ \A t \in Trans : (pc[t] \in {"ur_inc", "ur_dec"} /\ nxt[t] = "new") => n2[t] # "none"
    /\ \A t \in Trans : pc[t] = "d_dec" => (Weak(shg[t]) /\ flag[t])
    /\ \A t \in Trans : pc[t] = "ur_lock" => shg[t] # "none"
    /\ \A t \in Trans : pc[t] \in {"u_go", "ut_lock", "ut_move"} => Holds(t)

IndInv ==
  /\ TypeOK
  /\ MutexOK
  /\ Shape
  /\ FpWhere
  /\ CountShape
  /\ StrongOwned
  /\ Closing
  /\ SharedCompat
  /\ SettledUnless
  /\ ReleaseShape
  /\ Compatible
  /\ AllShared
  /\ CntExact
  /\ NoGrantableSleeper
  /\ Non2plSeen
  /\ ReaderSeesAll
  /\ FastIsFast
  /\ CommitReleasesAll

\* witnesses
NotFastAndShared == ~(\E t \in Trans : \E u \in Trans : fp[t] # "none" /\ shg[u] # "none")
NotMoved == ~moved
NotStrongAfterMove == ~(moved /\ \E t \in Trans : Strong(shg[t]) /\ flag[t])
NotReopened == ~reopened
NotIncon == \A t \in Trans : n2[t] # "incon"
NotTimedOut == \A t \in Trans : ret[t] # "timeout"
NotWoken == ~(\E t \in Trans : ret[t] = "granted" /\ nxt[t] = "sleep")
NotAllDone == ~AllDone

\* @type: () => Bool;
CInit ==
    /\ Trans = {"t1", "t2", "t3"} /\ Heavy = {"t1", "t2", "t3"} /\ Mutant = "none"
    /\ MaxOps \in Nat /\ EnvOps \in Nat /\ RdRuns \in Nat
===============================================================================
