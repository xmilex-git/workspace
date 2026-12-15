----------------------------- MODULE LogwrStop -----------------------------
(* The server's stop against fold sessions, one of which serves an HA peer's log receiver (a LOGWR request:
   xlogwr_get_log_pages () on the session's own thread). develop stops its request workers in two phases
   (server_support.c css_init): every worker but a log writer first (css_stop_non_log_writer: the interrupt, the
   wake of a suspended thread, the lock wait forced), then, after the last log of the shutdown is flushed, the log
   writers (css_stop_log_writer: the wake of a thread suspended in LOGWR), each 50 ms until they are gone. A fold
   session runs on a thread of its own, out of the request worker pool, and adoption::stop () stops it.

   M  the stop: adoption::stop () (phase 1: StopRound1, StopDrained1), the shutdown's last flush (StopTail,
      StopTailDone: serial_flush_cache_pool_replicated () and logpb_force_flush_pages ()), the phase of the log
      writers (StopRound2) and the free of the adoption manager (StopFree)
   L  the session that serves the peer's log receiver, from its request (fn_csql_request, CAS_CSQL_SUB_LOGWR) to
      its sign-off (registry_session_finished)
   N  another session, inside a request that may suspend in a wait (WithN)
   F  the log flush of the running server (another session's commit), which wakes a waiting log writer
   H  the hangup watch of L's request (cas_csql.cpp csql_hangup_watch), when the peer hangs up

   Time is not modeled: a wait with no wake pending is a wait for ever, and the stop's _exit after
   shutdown_wait_time_in_secs is not modeled (C1 says the stop ends without it). *)
EXTENDS Naturals

CONSTANTS MaxFlush,     \* log flushes of the running server
          WithN,        \* a second, non-LOGWR session
          NStopOnly,    \* N's wait has no waker but the stop's wake (develop's generic wake of css_stop_non_log_writer)
          PeerMayHang,  \* the peer's receiver may hang up
          WithStop,     \* the server stops
          Spurious,     \* a condition wait may return with no signal
          Mutant
ASSUME Assm == /\ MaxFlush \in Nat /\ WithN \in BOOLEAN /\ NStopOnly \in BOOLEAN /\ PeerMayHang \in BOOLEAN
               /\ WithStop \in BOOLEAN /\ Spurious \in BOOLEAN
               /\ Mutant \in {"none", "fold_now", "phase1_wake", "wake_once", "free_early", "hangup_intr_only",
                              "no_generic_wake", "wake_unlocked"}
\* apalache-type: MaxFlush Int
\* apalache-type: WithN Bool
\* apalache-type: NStopOnly Bool
\* apalache-type: PeerMayHang Bool
\* apalache-type: WithStop Bool
\* apalache-type: Spurious Bool
\* apalache-type: Mutant Str
\* apalache-type: mpc Str
\* apalache-type: m1 Bool
\* apalache-type: m2 Bool
\* apalache-type: lpc Str
\* apalache-type: llogwr Bool
\* apalache-type: lfirst Bool
\* apalache-type: ldelay Bool
\* apalache-type: lshut Bool
\* apalache-type: lintr Bool
\* apalache-type: lres Str
\* apalache-type: lsig Bool
\* apalache-type: lfetch Bool
\* apalache-type: sent Int
\* apalache-type: flushed Int
\* apalache-type: nflush Int
\* apalache-type: fpc Str
\* apalache-type: palive Bool
\* apalache-type: hpc Str
\* apalache-type: hsusp Bool
\* apalache-type: npc Str
\* apalache-type: nshut Bool
\* apalache-type: nintr Bool
\* apalache-type: nres Str
\* apalache-type: classL Str
\* apalache-type: lcs Bool
\* apalache-type: tailEnd Int
\* apalache-type: uaf Bool

(* mpc: M "run" (the server runs), "p1" (adoption::stop's drain), "mid" (the other workers stop), "tail" (the last
        flush waits for the log writers it woke), "p2" (the log writers' phase), "freed" (the manager is deleted)
   m1, m2: M has made a round of phase 1 / of phase 2
   lpc: L "req" (inside its request, before xlogwr_get_log_pages), "reg" (registers its writer entry under
        flush_start_mutex), "pre" (registered WAIT, flush_start_mutex held, not yet suspended), "set" (its
        resume status says LOGWR_SUSPENDED, set under its entry lock, which it released; flush_start_mutex still
        held), "susp" (in pthread_cond_wait on flush_start_mutex), "woke" (back from the wait), "send" (packs and sends the pages), "await" (reads the peer's next
        page request), "end" (leaves xlogwr_get_log_pages), "out" (the session ended, still in the registry),
        "gone" (signed off)
   llogwr: L's connection entry has stop_phase THREAD_STOP_LOGWR; lfirst: L has no writer entry yet (its first
        registration is DELAY); ldelay: L's entry is DELAY (logwr_write_end after a send short of the flushed end, or
        after an interrupt with log not sent)
   lshut, lintr: the stop has shut L's socket / the transaction's interrupt; lres: L's resume status after its
        suspend, "none" (LOGWR_SUSPENDED), "logwr" (THREAD_LOGWR_RESUMED), "intr" (THREAD_RESUME_DUE_TO_INTERRUPT)
   lsig: a pthread_cond_signal reached L's wait (a signal sent before the wait began is lost)
   lcs: L holds LOG_CS: a DELAY entry copies under it (log_writer.c logwr.copying) and, in SYNC mode, keeps it through
        the send and the peer's next request, to logwr.requested or the error exit; a flush needs it
   lfetch: L's entry is FETCH (a flush woke it and waits, in SYNC mode, for its logwr_write_end)
   sent: the end of the log L has sent to the peer; flushed: the end of the flushed log, in units of which a flush
        adds two (Unit), so that a send can stop inside the log of one flush
   fpc: F "idle" or "wait" (the flush waits for the writer it woke); nflush: flushes of the running server
   palive: the peer's receiver is connected; hpc: H "idle", "intr", "wake", "done"; hsusp (ghost): L was
        suspended in LOGWR when H's wake ran
   npc: N "run" (inside its request), "susp" (suspended in a wait), "wire" (reads its socket), "end", "out",
        "gone"; nshut, nintr, nres: as for L
   classL (ghost): what L was at M's first round, "none" (no round yet), "logwr", "other"
   tailEnd (ghost): the end of the flushed log at the shutdown's last flush (StopTail), or 0
   uaf (ghost): a sign-off touched the deleted manager *)
VARIABLES mpc, m1, m2, lpc, llogwr, lfirst, ldelay, lshut, lintr, lres, lsig, lfetch, lcs, sent, flushed, nflush, fpc,
          palive, hpc, hsusp, npc, nshut, nintr, nres, classL, tailEnd, uaf

vars == <<mpc, m1, m2, lpc, llogwr, lfirst, ldelay, lshut, lintr, lres, lsig, lfetch, sent, flushed, nflush, fpc,
          palive, hpc, hsusp, npc, nshut, nintr, nres, classL, tailEnd, uaf, lcs>>
mv == <<mpc, m1, m2, classL, tailEnd>>
lv == <<lpc, llogwr, lfirst, ldelay, lshut, lintr, lres, lsig, lfetch, sent, lcs>>
fv == <<flushed, nflush, fpc>>
hv == <<palive, hpc, hsusp>>
nv == <<npc, nshut, nintr, nres>>

Init == /\ mpc = "run" /\ m1 = FALSE /\ m2 = FALSE
        /\ lpc = "req" /\ llogwr = FALSE /\ lfirst = TRUE /\ ldelay = FALSE /\ lshut = FALSE /\ lintr = FALSE
        /\ lres = "none" /\ lsig = FALSE /\ lfetch = FALSE /\ sent = 0 /\ flushed = 0 /\ nflush = 0 /\ fpc = "idle"
        /\ palive = TRUE /\ hpc = "idle" /\ hsusp = FALSE
        /\ npc = (IF WithN THEN "run" ELSE "gone") /\ nshut = FALSE /\ nintr = FALSE /\ nres = "none"
        /\ classL = "none" /\ tailEnd = 0 /\ uaf = FALSE /\ lcs = FALSE

LIn == lpc \notin {"out", "gone"}
Unit == 2
MaxLog == Unit * (MaxFlush + 1)
LOnWire == lshut \/ ~palive

(* ---- L: the session of the peer's log receiver ---- *)
\* xlogwr_get_log_pages () sets its connection's stop_phase first, then registers
LEnter == /\ lpc = "req"
          /\ lpc' = "reg" /\ llogwr' = TRUE
          /\ UNCHANGED <<lfirst, ldelay, lshut, lintr, lres, lsig, lfetch, sent>>
          /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs
\* logwr_register_writer_entry () under flush_start_mutex: a new entry or a DELAY entry copies at once, a WAIT entry
\* waits for the next flush (flush_start_mutex stays held into the suspend)
LReg == /\ lpc = "reg"
        /\ lpc' = IF lfirst \/ ldelay THEN "send" ELSE "pre"
        /\ lcs' = (lfirst \/ ldelay)
        /\ lfirst' = FALSE /\ ldelay' = FALSE /\ lres' = "none"
        /\ UNCHANGED <<llogwr, lshut, lintr, lsig, lfetch, sent>>
        /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf
\* thread_suspend_with_other_mutex (INF_WAIT, THREAD_LOGWR_SUSPENDED): under the thread entry's lock the resume
\* status is set and the lock released (LSet), then pthread_cond_wait on flush_start_mutex releases that mutex (LWait)
LSet == /\ lpc = "pre"
        /\ lpc' = "set"
        /\ UNCHANGED <<llogwr, lfirst, ldelay, lshut, lintr, lres, lsig, lfetch, sent>>
        /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs
LWait == /\ lpc = "set"
         /\ lpc' = "susp" /\ lsig' = FALSE
         /\ UNCHANGED <<llogwr, lfirst, ldelay, lshut, lintr, lres, lfetch, sent>>
         /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs
\* the wait returns on a signal, or on none (a spurious wakeup); there is no loop over the resume status
LWoken == /\ lpc = "susp" /\ (lsig \/ Spurious)
          /\ lpc' = "woke" /\ lsig' = FALSE
          /\ UNCHANGED <<llogwr, lfirst, ldelay, lshut, lintr, lres, lfetch, sent>>
          /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs
\* logtb_is_interrupted () first; an interrupt resume sends what is left (logwr_is_delayed) or ends
LCheck == /\ lpc = "woke"
          /\ IF lintr THEN /\ lpc' = "end" /\ UNCHANGED ldelay
             ELSE IF lres = "intr"
                  \* dead-ok: nostop` (`WithStop = FALSE`, `WithN = FALSE`; its actions are its `uncovered-ok` lines): ``, `` (`LCheck`'s interrupt
                  THEN IF sent < flushed THEN /\ lpc' = "reg" /\ ldelay' = TRUE
                                          ELSE /\ lpc' = "end" /\ UNCHANGED ldelay
                  ELSE IF lres = "logwr" THEN /\ lpc' = "send" /\ UNCHANGED ldelay
                  \* dead-ok: LCheck`'s end on a resume status that is neither interrupt nor flush; reached only by a spurious return of
                  ELSE /\ lpc' = "end" /\ UNCHANGED ldelay
          \* the DELAY branch's logwr_write_end () ends a FETCH the flush waits for
          \* every branch but the send ends with logwr_write_end: the DELAY one, the error exit
          /\ lfetch' = (lfetch /\ ~lintr /\ lres = "logwr")
          /\ UNCHANGED <<llogwr, lfirst, lshut, lintr, lres, lsig, sent>>
          /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs
\* logwr_pack_log_pages () up to the flushed end, xlog_send_log_pages_to_client () on the session's socket
\* the packed pages stop at the area's size: short of the flushed end the status is DELAY (log_writer.c:2930-2938), and
\* the next registration copies at once again
\* the request's mode is the peer's: an ASYNC request leaves LOG_CS before the send (log_writer.c:3232-3236), a SYNC
\* one keeps it through the send and the next request
LSend == /\ lpc = "send"
         /\ IF LOnWire THEN /\ lpc' = "end" /\ UNCHANGED <<sent, ldelay>>
                       ELSE /\ lpc' = "await"
                            /\ \E s \in 0..MaxLog : /\ sent <= s /\ s <= flushed /\ (s > sent \/ sent = flushed)
                                                          /\ sent' = s /\ ldelay' = (s < flushed)
         \* a failed send goes to the error exit at once: logwr_cs_exit, logwr_write_end (log_writer.c:3297-3303)
         /\ \E sync \in BOOLEAN : lcs' = (lcs /\ sync /\ ~LOnWire)
         /\ lfetch' = (lfetch /\ ~LOnWire)
         /\ UNCHANGED <<llogwr, lfirst, lshut, lintr, lres, lsig>>
         /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf
\* xlog_get_page_request_with_reply (): the peer's next request, then logwr_write_end () (SYNC)
LAwait == /\ lpc = "await"
          /\ lpc' = IF LOnWire THEN "end" ELSE "reg"
          /\ lcs' = FALSE
          /\ lfetch' = FALSE
          /\ UNCHANGED <<llogwr, lfirst, ldelay, lshut, lintr, lres, lsig, sent>>
          /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf
\* the error exit of xlogwr_get_log_pages (logwr_write_end), the request's FN_CLOSE_CONN, the session's teardown;
\* the request's end joins its hangup watch, which finishes a wake it has begun
\* the watch's poll returns with the destructor's wake; a hangup visible then is fired first (the join waits for it)
LEnd == /\ lpc = "end" /\ (hpc = "done" \/ (hpc = "idle" /\ palive /\ ~lshut))
        /\ lpc' = "out" /\ lfetch' = FALSE /\ lcs' = FALSE
        /\ UNCHANGED <<llogwr, lfirst, ldelay, lshut, lintr, lres, lsig, sent>>
        /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf
\* registry_session_finished (): the erase and the sign-off touch the manager
LSignOff == /\ lpc = "out"
            /\ lpc' = "gone" /\ uaf' = (uaf \/ mpc = "freed")
            /\ UNCHANGED <<llogwr, lfirst, ldelay, lshut, lintr, lres, lsig, lfetch, sent>>
            /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED lcs

(* ---- F: a flush of the running server (logpb_flush_all_append_pages): under flush_start_mutex a WAIT entry
   becomes FETCH and its suspended thread is resumed; in SYNC mode the flush then waits for its write end ---- *)
\* L's entry is WAIT (it becomes FETCH, and the flush waits for its write end); its thread is woken only while its resume
\* status still says LOGWR_SUSPENDED. The flush holds flush_start_mutex, which L holds from its registration to its wait.
FlushFetch == lpc = "susp" /\ lres # "logwr"
FlushWake == lpc = "susp" /\ lres = "none"
\* the log flush daemon and the other threads flush through the whole stop, as on develop
FFlush == /\ mpc # "freed"
          /\ nflush < MaxFlush /\ fpc = "idle" /\ lpc \notin {"pre", "set"} /\ ~lcs
          /\ flushed' = flushed + Unit /\ nflush' = nflush + 1
          /\ lres' = IF FlushWake THEN "logwr" ELSE lres
          /\ lsig' = (lsig \/ FlushWake)
          /\ lfetch' = (lfetch \/ FlushFetch)
          /\ fpc' = IF lfetch \/ FlushFetch THEN "wait" ELSE "idle"
          /\ UNCHANGED <<lpc, llogwr, lfirst, ldelay, lshut, lintr, sent>>
          /\ UNCHANGED mv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs
FEnd == /\ fpc = "wait" /\ ~lfetch
        /\ fpc' = "idle"
        /\ UNCHANGED <<flushed, nflush>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED hv /\ UNCHANGED nv
        /\ UNCHANGED uaf

(* ---- a wake with an interrupt of a thread suspended in LOGWR (thread_check_suspend_reason_and_wakeup ():
   css_stop_log_writer, net_server_wakeup_workers): under L's entry lock, if the resume status still says
   LOGWR_SUSPENDED, it signals the condition and sets the status. The signal reaches L only once L waits; one sent
   between LSet and LWait is lost, and the status no longer says LOGWR_SUSPENDED to a later wake. The change takes
   flush_start_mutex around the wake, as the flush does, so it cannot fall between them (wake_unlocked: it does not). ---- *)
WakeCan == Mutant = "wake_unlocked" \/ lpc \notin {"pre", "set"}
WakeHits == lpc \in {"set", "susp"} /\ lres = "none"
\* dead-ok: WakeL`'s body as `StopRound1` calls it; only `phase1_wake` wakes a log writer in the first phase (the round
WakeL == /\ lres' = IF WakeHits THEN "intr" ELSE lres
         /\ lsig' = (lsig \/ (WakeHits /\ lpc = "susp"))

\* the watch before the change raised the interrupt alone
HangupIntrOnly == Mutant \in {"hangup_intr_only", "fold_now"}

(* ---- H: the peer hangs up, or the stop shuts the socket (the watch polls the session's own socket: a shutdown of
   it is a hangup too); the watch of L's request raises the interrupt and wakes L (develop:
   handle_connection_close -> net_server_wakeup_workers) ---- *)
PHang == /\ PeerMayHang /\ palive
         /\ palive' = FALSE
         /\ UNCHANGED <<hpc, hsusp>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED nv /\ UNCHANGED uaf
\* the watch's poll sees the hangup (logwr.hangup); a request that ends first stops and joins the watch, which then
\* never fires (cas_csql.cpp csql_hangup_watch's destructor)
HFire == /\ hpc = "idle" /\ LIn /\ (~palive \/ lshut)
         /\ hpc' = "intr"
         /\ UNCHANGED <<palive, hsusp>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED nv /\ UNCHANGED uaf
HIntr == /\ hpc = "intr"
         /\ lintr' = TRUE
         /\ hpc' = IF HangupIntrOnly THEN "done" ELSE "wake"
         /\ hsusp' = (HangupIntrOnly /\ lpc \in {"set", "susp"})
         /\ UNCHANGED <<lpc, llogwr, lfirst, ldelay, lshut, lres, lsig, lfetch, sent>>
         /\ UNCHANGED palive /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs
\* net_server_wakeup_workers (): L inside its request is counted; a thread suspended in LOGWR is resumed
HWake == /\ hpc = "wake" /\ WakeCan
         /\ WakeL
         /\ hsusp' = (lpc \in {"set", "susp"})
         /\ hpc' = "done"
         /\ UNCHANGED <<lpc, llogwr, lfirst, ldelay, lshut, lintr, lfetch, sent>>
         /\ UNCHANGED palive /\ UNCHANGED mv /\ UNCHANGED fv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs

(* ---- N: another session's request ---- *)
NSusp == /\ npc = "run"
         \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
         /\ npc' = "susp" /\ nres' = "none"
         /\ UNCHANGED <<nshut, nintr>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv
         /\ UNCHANGED uaf
\* the wait's own waker (a page latch released, a lock granted)
NWaker == /\ ~NStopOnly /\ npc = "susp" /\ nres = "none"
          \* dead-ok: NWaker` in a cfg with `NStopOnly = TRUE` (`liveness-stop`, `scale-3`): N's wait has no waker but the stop.
          /\ nres' = "own"
          /\ UNCHANGED <<npc, nshut, nintr>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv
          /\ UNCHANGED uaf
NWoken == /\ npc = "susp" /\ nres # "none"
          \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
          /\ npc' = IF nintr THEN "end" ELSE "run"
          /\ UNCHANGED <<nshut, nintr, nres>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv
          /\ UNCHANGED uaf
\* the request ends (with the interrupt it ends with an error); the session reads its socket
NDone == /\ npc = "run"
         \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
         /\ npc' = "wire"
         /\ UNCHANGED <<nshut, nintr, nres>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv
         /\ UNCHANGED uaf
NEof == /\ npc = "wire" /\ nshut
        \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
        /\ npc' = "end"
        /\ UNCHANGED <<nshut, nintr, nres>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv
        /\ UNCHANGED uaf
NEnd == /\ npc = "end"
        \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
        /\ npc' = "out"
        /\ UNCHANGED <<nshut, nintr, nres>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv
        /\ UNCHANGED uaf
NSignOff == /\ npc = "out"
            \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
            /\ npc' = "gone" /\ uaf' = (uaf \/ mpc = "freed")
            /\ UNCHANGED <<nshut, nintr, nres>> /\ UNCHANGED mv /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv

(* ---- M: the stop ---- *)
MStop == /\ WithStop /\ mpc = "run"
         \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
         /\ mpc' = "p1"
         /\ UNCHANGED <<m1, m2, classL, tailEnd>> /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv
         /\ UNCHANGED uaf

\* the stop of a session that is not a log writer (develop: css_stop_non_log_writer): the socket, the interrupt, and
\* the wake of a suspended thread
StopsL1 == CASE Mutant = "fold_now" -> ~m1
             [] Mutant = "phase1_wake" -> TRUE
             [] OTHER -> ~llogwr
WakesL1 == Mutant = "phase1_wake"
NWakes1 == Mutant \notin {"fold_now", "no_generic_wake"}
Round1Enabled == Mutant # "fold_now" \/ ~m1

StopRound1 == /\ mpc = "p1" /\ Round1Enabled /\ (WakesL1 => WakeCan)
              \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
              /\ m1' = TRUE
              /\ classL' = IF classL = "none" /\ LIn THEN (IF llogwr THEN "logwr" ELSE "other") ELSE classL
              /\ IF LIn /\ StopsL1
                 \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
                 THEN /\ lshut' = TRUE /\ lintr' = TRUE
                      /\ IF WakesL1 THEN WakeL ELSE UNCHANGED <<lres, lsig>>
                 ELSE UNCHANGED <<lshut, lintr, lres, lsig>>
              /\ UNCHANGED hpc
              /\ IF npc \notin {"out", "gone"} /\ (Mutant # "fold_now" \/ ~m1)
                 \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
                 THEN /\ nshut' = TRUE /\ nintr' = TRUE
                      /\ nres' = IF NWakes1 /\ npc = "susp" /\ nres = "none" THEN "intr" ELSE nres
                 ELSE UNCHANGED <<nshut, nintr, nres>>
              /\ UNCHANGED <<mpc, m2, tailEnd>> /\ UNCHANGED <<lpc, llogwr, lfirst, ldelay, lfetch, sent>>
              /\ UNCHANGED npc /\ UNCHANGED fv /\ UNCHANGED <<palive, hsusp>> /\ UNCHANGED uaf /\ UNCHANGED lcs

\* the drain of phase 1 ends when every session left in the registry is a log writer (before: when it is empty)
Drained1 == /\ npc = "gone"
            /\ IF Mutant \in {"fold_now", "phase1_wake"} THEN lpc = "gone" ELSE (lpc = "gone" \/ llogwr)
StopDrained1 == /\ mpc = "p1" /\ m1 /\ Drained1
                \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
                /\ mpc' = "mid"
                /\ UNCHANGED <<m1, m2, classL, tailEnd>> /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv
                /\ UNCHANGED uaf

\* serial_flush_cache_pool_replicated () and logpb_force_flush_pages (): the shutdown's last log, flushed by the stop's
\* own thread, which wakes a waiting writer and waits for it as F does
StopTail == /\ mpc = "mid" /\ fpc = "idle" /\ lpc \notin {"pre", "set"} /\ ~lcs
            \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
            /\ flushed' = flushed + Unit
            /\ lres' = IF FlushWake THEN "logwr" ELSE lres
            /\ lsig' = (lsig \/ FlushWake)
            /\ lfetch' = (lfetch \/ FlushFetch)
            /\ mpc' = "tail" /\ tailEnd' = flushed + Unit
            /\ UNCHANGED <<m1, m2, classL>> /\ UNCHANGED <<lpc, llogwr, lfirst, ldelay, lshut, lintr, sent>>
            /\ UNCHANGED <<nflush, fpc>> /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs
StopTailDone == /\ mpc = "tail" /\ ~lfetch
                \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
                /\ mpc' = "p2"
                /\ UNCHANGED <<m1, m2, classL, tailEnd>> /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv
                /\ UNCHANGED uaf

\* develop's css_stop_log_writer (): a thread suspended in LOGWR is resumed with an interrupt, each round
Round2Wakes == Mutant \notin {"fold_now", "phase1_wake"} /\ (Mutant # "wake_once" \/ ~m2)
StopRound2 == /\ mpc = "p2" /\ lpc # "gone" /\ Mutant # "free_early" /\ WakeCan
              \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
              /\ m2' = TRUE
              /\ IF Round2Wakes /\ llogwr THEN WakeL ELSE UNCHANGED <<lres, lsig>>
              /\ UNCHANGED <<mpc, m1, classL, tailEnd>> /\ UNCHANGED <<lpc, llogwr, lfirst, ldelay, lshut, lintr, lfetch, sent>>
              /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv /\ UNCHANGED uaf /\ UNCHANGED lcs
\* the registry is empty: the finishers are waited for, the channels joined, the manager deleted
StopFree == /\ mpc = "p2" /\ npc = "gone" /\ (lpc = "gone" \/ Mutant = "free_early")
            \* dead-ok: transaction's interrupt first, so `LCheck` takes the `lintr` branch), the N actions ``, ``, ``, ``, ``, ``, ``, ``, `...
            /\ mpc' = "freed"
            /\ UNCHANGED <<m1, m2, classL, tailEnd>> /\ UNCHANGED lv /\ UNCHANGED fv /\ UNCHANGED hv /\ UNCHANGED nv
            /\ UNCHANGED uaf

Finished == /\ lpc = "gone" /\ npc = "gone" /\ fpc = "idle" /\ hpc \in {"idle", "done"}
            /\ (WithStop => mpc = "freed")
Term == Finished /\ UNCHANGED vars
\* without a stop: L waits for a flush that does not come (or has ended), N reads its socket
Serving == /\ ~WithStop /\ ((lpc = "susp" /\ ~lsig) \/ lpc = "gone") /\ npc \in {"wire", "gone"}
           \* dead-ok: Serving`'s body, in a cfg where the server stops.
           /\ fpc = "idle" /\ hpc \in {"idle", "done"} /\ UNCHANGED vars

LNext == LEnter \/ LReg \/ LSet \/ LWait \/ LWoken \/ LCheck \/ LSend \/ LAwait \/ LEnd \/ LSignOff
NNext == NSusp \/ NWoken \/ NDone \/ NEof \/ NEnd \/ NSignOff
MNext == MStop \/ StopRound1 \/ StopDrained1 \/ StopTail \/ StopTailDone \/ StopRound2 \/ StopFree
HNext == HFire \/ HIntr \/ HWake
Next == LNext \/ NNext \/ NWaker \/ MNext \/ HNext \/ FFlush \/ FEnd \/ PHang \/ Term \/ Serving

Spec == Init /\ [][Next]_vars
\* the threads are fair; the flushes, the peer's hangup and the time of the stop are the environment's.  N's own
\* waker is fair (it is a thread that runs) unless NStopOnly.
Fairness == /\ WF_vars(LNext) /\ WF_vars(NNext) /\ WF_vars(HNext) /\ WF_vars(FEnd)
            /\ WF_vars(StopRound1) /\ WF_vars(StopDrained1) /\ WF_vars(StopTail) /\ WF_vars(StopTailDone)
            /\ WF_vars(StopRound2) /\ WF_vars(StopFree) /\ WF_vars(NWaker)
FairSpec == Spec /\ Fairness
\* the stop has begun (MStop is the environment's choice; the liveness cfgs start from it)
StopSpec == Spec /\ Fairness /\ WF_vars(MStop)

TypeOK == /\ mpc \in {"run", "p1", "mid", "tail", "p2", "freed"} /\ m1 \in BOOLEAN /\ m2 \in BOOLEAN
          /\ lpc \in {"req", "reg", "pre", "set", "susp", "woke", "send", "await", "end", "out", "gone"}
          /\ llogwr \in BOOLEAN /\ lfirst \in BOOLEAN /\ ldelay \in BOOLEAN /\ lshut \in BOOLEAN
          /\ lintr \in BOOLEAN /\ lres \in {"none", "logwr", "intr"} /\ lsig \in BOOLEAN /\ lfetch \in BOOLEAN
          /\ sent \in 0..MaxLog /\ flushed \in 0..MaxLog /\ nflush \in 0..MaxFlush
          /\ fpc \in {"idle", "wait"} /\ palive \in BOOLEAN /\ hpc \in {"idle", "intr", "wake", "done"}
          /\ hsusp \in BOOLEAN
          /\ npc \in {"run", "susp", "wire", "end", "out", "gone"} /\ nshut \in BOOLEAN /\ nintr \in BOOLEAN
          /\ nres \in {"none", "own", "intr"} /\ classL \in {"none", "logwr", "other"} /\ uaf \in BOOLEAN
          /\ tailEnd \in 0..MaxLog /\ lcs \in BOOLEAN

(* ---- claims ---- *)
\* C2: a peer still connected when the stop deletes the manager has every log the server flushed, the shutdown's
\* last flush included, when its session was a log writer at the stop's first round
TailDelivered == mpc = "freed" /\ palive /\ classL = "logwr" => sent >= tailEnd
\* C3: no session touches the adoption manager after its delete
NoUseAfterFree == ~uaf
\* C4: once the hangup watch has woken L's transaction, L is not left waiting in LOGWR with no signal
HangupWakes == hpc = "done" /\ hsusp /\ lpc = "susp" => lsig
\* C1 (liveness): the stop ends, every session signed off, without the _exit of its wait
StopEnds == <>(mpc = "freed")

Wf == /\ (lpc # "req" => llogwr)
      /\ (mpc = "freed" => lpc = "gone" /\ npc = "gone")
      /\ (mpc = "p2" => npc = "gone")
      /\ (lpc = "req" => ~llogwr /\ lfirst)
      /\ (lpc \in {"pre", "set", "susp", "woke"} => ~lfirst)
      /\ (lpc \in {"pre", "set"} => lres = "none" /\ ~lsig)
      /\ (lsig => lpc = "susp" /\ lres # "none")
      /\ (Mutant = "none" /\ lpc = "susp" /\ lres # "none" => lsig)
      /\ sent <= flushed
      /\ (lcs => lpc \in {"send", "await", "end"})
      /\ ((tailEnd = 0) <=> (mpc \in {"run", "p1", "mid"}))
      /\ tailEnd <= flushed
      /\ flushed = Unit * (nflush + (IF mpc \in {"tail", "p2", "freed"} THEN 1 ELSE 0))
      /\ (lfirst => lpc \in {"req", "reg"})
      /\ (classL = "logwr" => ~lshut /\ llogwr)
      /\ (lintr /\ hpc = "idle" => lshut)
      /\ (lshut => lintr /\ classL = "other")
      /\ (lpc \in {"end", "out", "gone"} => lintr \/ lshut \/ ~palive \/ (m2 /\ sent >= tailEnd))
      /\ (m1 /\ classL = "none" => lpc \in {"out", "gone"})
      /\ (classL = "other" /\ LIn => lshut)
      /\ (lres = "intr" => m2 \/ hpc = "done")
      /\ (ldelay => lpc \in {"reg", "await", "end", "out", "gone"})
      /\ (ldelay /\ lres = "intr" => lpc = "reg")
      /\ (lpc \in {"send", "await"} => lres # "intr")
      /\ (lfetch /\ lpc \in {"susp", "woke"} => lres # "none")
      /\ (lfetch => fpc = "wait" \/ mpc = "tail")
      /\ (classL = "logwr" /\ palive /\ lpc \in {"end", "out", "gone"} => mpc \in {"p2", "freed"} /\ sent >= tailEnd)
      /\ (lfetch => lpc \in {"susp", "woke", "send", "await", "end"})
      /\ (lpc = "pre" => lres = "none")
      /\ (mpc = "run" => ~m1 /\ ~m2 /\ classL = "none")
      /\ (mpc \in {"mid", "tail", "p2", "freed"} => npc = "gone")
      /\ (hpc # "idle" => ~palive \/ lshut)
      /\ (~WithN => npc = "gone")
      /\ (~WithStop => mpc = "run")
      /\ (~PeerMayHang => palive)
      /\ (~PeerMayHang /\ ~lshut => hpc = "idle")
      /\ (mpc \in {"run", "p1", "mid", "tail"} => ~m2)
      /\ (mpc \in {"mid", "tail", "p2", "freed"} => m1)
      /\ (lshut => m1)
      /\ (classL # "none" => m1)
      /\ (lintr => m1 \/ hpc \in {"wake", "done"})
      /\ (hpc \in {"wake", "done"} => lintr)
      /\ (hsusp => hpc = "done" /\ lpc \in {"susp", "woke", "end", "out", "gone"})
      /\ (~Spurious /\ lpc = "woke" => lres # "none")
      /\ (nshut \/ nintr => m1)
      /\ (nres = "intr" => nintr)
IndInv ==
  /\ TypeOK
  /\ Wf
  /\ TailDelivered
  /\ NoUseAfterFree
  /\ HangupWakes

\* constants for Apalache
CInit == /\ MaxFlush \in 1..3 /\ WithN \in BOOLEAN /\ NStopOnly \in BOOLEAN /\ PeerMayHang \in BOOLEAN
         /\ WithStop \in BOOLEAN /\ Spurious = FALSE /\ Mutant = "none"

\* witnesses
NotTailSent == ~(mpc = "freed" /\ palive /\ classL = "logwr" /\ sent >= tailEnd)
NotDelayedResend == ~(ldelay /\ lres = "intr" /\ lpc = "reg" /\ mpc = "p2")
NotHangupWoken == ~(hpc = "done" /\ hsusp /\ lpc = "woke" /\ lintr)
NotStoppedWhileReq == ~(mpc = "freed" /\ classL = "other")
NotNWoken1 == ~(mpc = "p1" /\ npc = "susp" /\ nres = "intr")
NotFinished == ~Finished
=============================================================================
