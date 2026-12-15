------------------------------- MODULE ToolFiles -------------------------------
(* Map ticket #693: the files of a remote (db@host) loaddb / unloaddb are the tool host's. A session that came
   through cub_master opens no file itself: each file operation of the utility (open, read at an offset, write,
   close) is a frame the server sends on the session's connection inside the utility request, and the tool does
   it on its own host and answers. The session's thread and, for unloaddb --thread-count, the writer thread
   share that one connection. A design model; MAP.md has the claims.

   One request: the session's thread S opens the object file, starts the writer thread W, queues NB blocks for
   it, prints output frames and writes the unload log, joins W, closes the file and sends the final frame. W
   writes each block it takes from the queue. The session's thread also does file operations before it starts W
   (the unload log's open, the list of classes) and after it closed the object file (the log's last write and
   close): the code's order, which the recorded runs follow. loaddb is the same module with a writer that has
   nothing to write (NB = 0): its files are read by S, before the writer's start.

   Constants:
     NB, QMax    blocks the session's thread queues, room of the write queue
     NOut, NLog  output frames and log-file operations of the session's thread
     Carrier     "mutex"         any thread sends its own file operation, one at a time under the wire mutex
                 "session_only"  only the session's thread touches the connection; the writer hands it a block
     Ack         "each"   every file operation is answered before the next frame
                 "close"  writes are not answered; a failed write is told by the close
     Mutant      "none"
                 | "no_mutex"           frames are sent without the wire mutex
                   (no "ack_outside_mutex": no other thread waits for an answer meanwhile, MAP.md Mutants)
                 | "no_poison"          a wait given up leaves the connection usable for the next operation
                 | "no_abandon"         a send or a wait does not look at the interrupt
                 | "keep_conn"          the session reads its next request after a wait was given up
                 | "end_after_torn"     the final frame is sent after a frame was given up half sent
                 | "ignore_wr_err"      the writer goes on after a failed write
                 | "no_join"            the session's thread ends the request without joining the writer
                 | "exit_undrained"     the writer ends at the terminate flag with blocks still queued *)
EXTENDS Naturals

CONSTANTS
    \* @type: Int;
    NB,
    \* @type: Int;
    QMax,
    \* @type: Int;
    NOut,
    \* @type: Int;
    NLog,
    \* @type: Str;
    Carrier,
    \* @type: Str;
    Ack,
    \* @type: Str;
    Mutant

Thr == {"S", "W"}

VARIABLES
    \* @type: Str;
    pcS,        \* the session's thread
    \* @type: Str;
    retS,       \* where it goes back to after it sent a block for the writer (session_only)
    \* @type: Str;
    pcW,        \* the writer thread
    \* @type: Str -> Str;
    w,          \* a thread's place in one frame: "idle" | "want" | "locked" | "mid" (half sent) | "wait" (answer)
    \* @type: Str -> Str;
    kind,       \* its frame: "op" (answered file operation) | "wr" (a write) | "out" (output) | "end" (final)
    \* @type: Str -> Str;
    res,        \* how its last frame ended: "none" | "ok" | "err" (the tool's error) | "fail" (no answer)
    \* @type: Str;
    mtx,        \* the wire mutex: "free" | "S" | "W"
    \* @type: Str;
    mid,        \* the thread whose frame is half sent: "none" | "S" | "W"
    \* @type: Str;
    o1,         \* the tool's unread operations, oldest first: the asker, "none" for empty
    \* @type: Str;
    o2,
    \* @type: Bool;
    ow1,        \* the operation is a write
    \* @type: Bool;
    ow2,
    \* @type: Str;
    u1,         \* the answers the server has not read, oldest first: the asker
    \* @type: Str;
    u2,
    \* @type: Bool;
    ue1,        \* the answer is an error
    \* @type: Bool;
    ue2,
    \* @type: Str;
    tool,       \* "up" | "dead"
    \* @type: Bool;
    intr,       \* the request's transaction is interrupted (the tool's cancel, killtran, the hang-up watch, a stop)
    \* @type: Bool;
    poisoned,   \* an answer or a frame was given up: the connection carries no further file operation
    \* @type: Bool;
    downTorn,   \* a frame was given up half sent
    \* @type: Bool;
    err,        \* error_occurred
    \* @type: Bool;
    wterm,      \* writer_thread_proc_terminate
    \* @type: Int;
    q,          \* blocks in the write queue
    \* @type: Int;
    produced,
    \* @type: Int;
    outs,
    \* @type: Int;
    logs,
    \* @type: Str;
    hand,       \* session_only: the block the writer handed over: "none" | "full" | "ok" | "err"
    \* @type: Bool;
    fbad,       \* a write failed on the tool's host (disk full)
    \* @type: Int;
    fileBlocks, \* blocks in the tool's file
    \* @type: Bool;
    ended,      \* the final frame was sent
    \* @type: Bool;
    closed,     \* the session closed its connection after the request
    \* @type: Bool;
    torn,       \* ghost: a frame started inside another frame, or after a half-sent one
    \* @type: Bool;
    stolen,     \* ghost: a thread read the answer of another thread's operation
    \* @type: Bool;
    misparse,   \* ghost: the session read a late answer as its next request
    \* @type: Bool;
    wasted,     \* ghost: a write was sent for a file whose earlier write had failed
    \* @type: Bool;
    late        \* ghost: a frame was sent after the final frame

\* @type: <<Str, Str, Str>>;
vP == <<pcS, retS, pcW>>
\* @type: <<Str -> Str, Str -> Str, Str -> Str>>;
vW == <<w, kind, res>>
\* @type: <<Str, Str>>;
vL == <<mtx, mid>>
vO == <<o1, o2, ow1, ow2>>
vU == <<u1, u2, ue1, ue2>>
vE == <<tool, intr>>
\* @type: <<Bool, Bool, Bool, Bool>>;
vF == <<poisoned, downTorn, err, wterm>>
\* @type: <<Int, Int, Int, Int>>;
vK == <<q, produced, outs, logs>>
vD == <<fbad, fileBlocks>>
\* @type: <<Bool, Bool>>;
vZ == <<ended, closed>>
\* @type: <<Bool, Bool, Bool, Bool, Bool>>;
vG == <<torn, stolen, misparse, wasted, late>>

vars == <<vP, vW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

WSt == {"idle", "want", "locked", "mid", "wait"}
Owner == {"none", "S", "W"}

TypeOK ==
    /\ pcS \in {"open", "open_r", "start", "pre_r", "run", "enq", "log_r", "pump_r", "join", "close", "close_r",
                "end", "post_r", "end_r", "done"}
    /\ retS \in {"run", "join"}
    /\ pcW \in {"off", "loop", "wr_r", "hand_w", "exit", "done"}
    /\ w \in [Thr -> WSt]
    /\ kind \in [Thr -> {"op", "wr", "out", "end"}]
    /\ res \in [Thr -> {"none", "ok", "err", "fail"}]
    /\ mtx \in {"free", "S", "W"} /\ mid \in Owner
    /\ o1 \in Owner /\ o2 \in Owner /\ u1 \in Owner /\ u2 \in Owner
    /\ ow1 \in BOOLEAN /\ ow2 \in BOOLEAN /\ ue1 \in BOOLEAN /\ ue2 \in BOOLEAN
    /\ tool \in {"up", "dead"}
    /\ intr \in BOOLEAN /\ poisoned \in BOOLEAN /\ downTorn \in BOOLEAN /\ err \in BOOLEAN /\ wterm \in BOOLEAN
    /\ q \in 0..QMax /\ produced \in 0..NB /\ outs \in 0..NOut /\ logs \in 0..NLog
    /\ hand \in {"none", "full", "ok", "err"}
    /\ fbad \in BOOLEAN /\ fileBlocks \in 0..NB
    /\ ended \in BOOLEAN /\ closed \in BOOLEAN
    /\ torn \in BOOLEAN /\ stolen \in BOOLEAN /\ misparse \in BOOLEAN /\ wasted \in BOOLEAN /\ late \in BOOLEAN

Init ==
    /\ pcS = "open" /\ retS = "run" /\ pcW = "off"
    /\ w = [t \in Thr |-> "idle"]
    /\ kind = [t \in Thr |-> "op"]
    /\ res = [t \in Thr |-> "none"]
    /\ mtx = "free" /\ mid = "none"
    /\ o1 = "none" /\ o2 = "none" /\ ow1 = FALSE /\ ow2 = FALSE
    /\ u1 = "none" /\ u2 = "none" /\ ue1 = FALSE /\ ue2 = FALSE
    /\ tool = "up" /\ intr = FALSE
    /\ poisoned = FALSE /\ downTorn = FALSE /\ err = FALSE /\ wterm = FALSE
    /\ q = 0 /\ produced = 0 /\ outs = 0 /\ logs = 0
    /\ hand = "none"
    /\ fbad = FALSE /\ fileBlocks = 0
    /\ ended = FALSE /\ closed = FALSE
    /\ torn = FALSE /\ stolen = FALSE /\ misparse = FALSE /\ wasted = FALSE /\ late = FALSE

-----------------------------------------------------------------------------
(* One frame of a thread: take the mutex, send the head, send the body, and for an answered operation read the
   answer, all before the mutex is given back. *)

\* the thread asks for a frame of kind k
Issue(t, k) ==
    \* dead-ok: `Issue` as `SPump` calls it: the option `Carrier = "session_only"` only (the other callers fire)
    /\ w' = [w EXCEPT ![t] = "want"]
    /\ kind' = [kind EXCEPT ![t] = k]
    /\ res' = [res EXCEPT ![t] = "none"]

\* the thread's frame is over with result r: the mutex goes back
Fin(t, r) ==
    \* dead-ok: `Body`'s branch of a write nobody answers, and `Fin` as it calls it: the option `Ack = "close"` only (`mutant-option-...
    /\ w' = [w EXCEPT ![t] = "idle"]
    /\ res' = [res EXCEPT ![t] = r]
    /\ mtx' = IF mtx = t THEN "free" ELSE mtx

Begin(t) ==
    /\ w[t] = "want"
    \* dead-ok: `Begin` without the mutex: `mutant-no-mutex` only
    /\ IF Mutant = "no_mutex" THEN mtx' = mtx ELSE mtx = "free" /\ mtx' = t
    /\ w' = [w EXCEPT ![t] = "locked"]
    /\ UNCHANGED <<kind, res, mid, vP, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

\* under the mutex: a connection that was given up carries nothing more, but its final frame when no frame was
\* left half sent (that frame tells the tool that it lost its server, and the session is closed after it)
Head(t) ==
    /\ w[t] = "locked"
    /\ IF \/ tool = "dead"
          \/ (downTorn /\ ~(Mutant = "end_after_torn" /\ kind[t] = "end"))
          \/ (poisoned /\ kind[t] # "end")
       THEN /\ Fin(t, "fail")
            /\ poisoned' = TRUE
            /\ UNCHANGED <<mid, torn, late>>
       ELSE /\ w' = [w EXCEPT ![t] = "mid"]
            /\ mid' = t
            /\ torn' = (torn \/ mid # "none" \/ downTorn)
            /\ late' = (late \/ ended)
            /\ UNCHANGED <<res, mtx, poisoned>>
    /\ UNCHANGED <<kind, vP, vO, vU, vE, downTorn, err, wterm, vK, hand, vD, vZ, stolen, misparse, wasted>>

\* the rest of the frame reaches the tool
Body(t) ==
    /\ w[t] = "mid"
    /\ mid' = IF mid = t THEN "none" ELSE mid
    /\ IF tool = "dead"
       THEN /\ Fin(t, "fail")
            /\ poisoned' = TRUE
            /\ UNCHANGED <<vO, vD, ended, wasted>>
       ELSE IF kind[t] = "op" \/ (kind[t] = "wr" /\ Ack = "each")
       THEN /\ o2 = "none"
            /\ IF o1 = "none"
               THEN o1' = t /\ ow1' = (kind[t] = "wr") /\ UNCHANGED <<o2, ow2>>
               \* dead-ok: a second operation and a second answer on the connection: one operation is out at a time (`IndInv` `OneOut`); the rem...
               ELSE o2' = t /\ ow2' = (kind[t] = "wr") /\ UNCHANGED <<o1, ow1>>
            /\ w' = [w EXCEPT ![t] = "wait"]
            /\ mtx' = mtx
            /\ UNCHANGED <<res, poisoned, vD, ended, wasted>>
       ELSE IF kind[t] = "wr"
       THEN \* a write nobody answers: the tool writes it, or fails, or has failed before
            /\ Fin(t, "ok")
            /\ \E f \in BOOLEAN :
                 \* dead-ok: `Body`'s branch of a write nobody answers, and `Fin` as it calls it: the option `Ack = "close"` only (`mutant-option-...
                 /\ fbad' = (fbad \/ f)
                 /\ fileBlocks' = IF fbad \/ f THEN fileBlocks ELSE fileBlocks + 1
            /\ wasted' = (wasted \/ fbad)
            /\ UNCHANGED <<vO, poisoned, ended>>
       ELSE /\ Fin(t, "ok")
            /\ ended' = (ended \/ kind[t] = "end")
            /\ UNCHANGED <<vO, poisoned, vD, wasted>>
    /\ UNCHANGED <<kind, vP, vU, vE, downTorn, err, wterm, vK, hand, closed, torn, stolen, misparse, late>>

\* a send that does not go on (the tool does not read) is given up at the interrupt: the frame stays half sent
AbandonSend(t) ==
    /\ w[t] = "mid" /\ intr /\ Mutant # "no_abandon"
    /\ Fin(t, "fail")
    /\ mid' = IF mid = t THEN "none" ELSE mid
    /\ poisoned' = TRUE /\ downTorn' = TRUE
    /\ UNCHANGED <<kind, vP, vO, vU, vE, err, wterm, vK, hand, vD, vZ, vG>>

\* the next answer on the connection is taken as this thread's
Wait(t) ==
    /\ w[t] = "wait" /\ u1 # "none"
    /\ stolen' = (stolen \/ u1 # t)
    /\ Fin(t, IF ue1 THEN "err" ELSE "ok")
    /\ u1' = u2 /\ ue1' = ue2 /\ u2' = "none" /\ ue2' = FALSE
    /\ UNCHANGED <<kind, mid, vP, vO, vE, vF, vK, hand, vD, vZ, torn, misparse, wasted, late>>

\* the connection is closed and nothing is left to read
Eof(t) ==
    /\ w[t] = "wait" /\ u1 = "none" /\ tool = "dead"
    /\ Fin(t, "fail")
    /\ poisoned' = TRUE
    /\ UNCHANGED <<kind, mid, vP, vO, vU, vE, downTorn, err, wterm, vK, hand, vD, vZ, vG>>

\* the wait ends at the interrupt; the answer may still come
Abandon(t) ==
    /\ w[t] = "wait" /\ intr /\ Mutant # "no_abandon"
    /\ Fin(t, "fail")
    /\ poisoned' = (poisoned \/ Mutant # "no_poison")
    /\ UNCHANGED <<kind, mid, vP, vO, vU, vE, downTorn, err, wterm, vK, hand, vD, vZ, vG>>

Wire(t) == Begin(t) \/ Head(t) \/ Body(t) \/ AbandonSend(t) \/ Wait(t) \/ Eof(t) \/ Abandon(t)

-----------------------------------------------------------------------------
(* The tool: one thread that does the operations in the order of their frames. *)

ToolDo ==
    /\ tool = "up" /\ o1 # "none" /\ u2 = "none"
    /\ \E f \in BOOLEAN :
         \* any operation can fail on the tool's host (no such file, no permission, no space); a file that
         \* failed a write fails the later ones, and tells it by its close only where writes are not answered
         /\ LET e == f \/ (ow1 /\ fbad) \/ (Ack = "close" /\ o1 = "S" /\ pcS = "close_r" /\ fbad)
            IN IF u1 = "none"
               THEN u1' = o1 /\ ue1' = e /\ UNCHANGED <<u2, ue2>>
               \* dead-ok: a second operation and a second answer on the connection: one operation is out at a time (`IndInv` `OneOut`); the rem...
               ELSE u2' = o1 /\ ue2' = e /\ UNCHANGED <<u1, ue1>>
         /\ fbad' = (fbad \/ (ow1 /\ f))
         /\ fileBlocks' = IF ow1 /\ ~fbad /\ ~f THEN fileBlocks + 1 ELSE fileBlocks
    /\ wasted' = (wasted \/ (ow1 /\ fbad))
    /\ o1' = o2 /\ ow1' = ow2 /\ o2' = "none" /\ ow2' = FALSE
    /\ UNCHANGED <<vP, vW, vL, vE, vF, vK, hand, vZ, torn, stolen, misparse, late>>

\* the tool is killed, its host goes away, the network breaks: what the server has not read yet stays readable
ToolDie ==
    /\ tool = "up"
    /\ tool' = "dead"
    /\ o1' = "none" /\ o2' = "none" /\ ow1' = FALSE /\ ow2' = FALSE
    /\ UNCHANGED <<intr, vP, vW, vL, vU, vF, vK, hand, vD, vZ, vG>>

\* csql_hangup_watch: the hang-up interrupts the request's transaction
Hangup ==
    /\ tool = "dead" /\ ~intr
    /\ intr' = TRUE
    /\ UNCHANGED <<tool, vP, vW, vL, vO, vU, vF, vK, hand, vD, vZ, vG>>

\* the tool's Ctrl-C (a cancel on a second connection), killtran, the server's stop
Interrupt ==
    /\ ~intr
    /\ intr' = TRUE
    /\ UNCHANGED <<tool, vP, vW, vL, vO, vU, vF, vK, hand, vD, vZ, vG>>

-----------------------------------------------------------------------------
(* The session's thread. *)

Si == w["S"] = "idle"

SOpen ==
    /\ pcS = "open" /\ Si /\ ~intr
    /\ Issue("S", "op")
    /\ pcS' = "open_r"
    /\ UNCHANGED <<retS, pcW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

\* the utility reads the interrupt as it looks the classes of its list up, before the object file's open, and that
\* read clears it (a database operation consumes the interrupt it reports): it ends with no file open
SOpenIntr ==
    /\ pcS = "open" /\ Si /\ intr
    /\ err' = TRUE /\ intr' = FALSE
    /\ pcS' = "end"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, tool, poisoned, downTorn, wterm, vK, hand, vD, vZ, vG>>

\* after the open the utility picks the classes: it reads the interrupt there too, and that read clears it; it
\* then opens no log and starts no thread (SStartIntr)
SOpenR ==
    /\ pcS = "open_r" /\ Si
    /\ IF res["S"] = "ok"
       THEN pcS' = "start" /\ err' = (err \/ intr) /\ intr' = FALSE
       ELSE pcS' = "end" /\ err' = TRUE /\ intr' = intr
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, tool, poisoned, downTorn, wterm, vK, hand, vD, vZ, vG>>

\* a file operation before the writer starts (the unload log's open, a file a load reads). The utility goes on
\* after some failures (a log file it cannot open) and gives up after others
SPreOp ==
    /\ pcS = "start" /\ Si /\ logs < NLog
    /\ Issue("S", "op")
    /\ logs' = logs + 1
    /\ pcS' = "pre_r"
    /\ UNCHANGED <<retS, pcW, vL, vO, vU, vE, vF, q, produced, outs, hand, vD, vZ, vG>>

SPreOpR ==
    /\ pcS = "pre_r" /\ Si
    /\ \E e \in BOOLEAN :
         /\ err' = (err \/ (e /\ res["S"] # "ok"))
         /\ pcS' = IF e /\ res["S"] # "ok" THEN "end" ELSE "start"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, poisoned, downTorn, wterm, vK, hand, vD, vZ, vG>>

\* a file operation after the object file was closed (the log's last write and its close)
SPostOp ==
    /\ pcS = "end" /\ Si /\ logs < NLog
    /\ Issue("S", "op")
    /\ logs' = logs + 1
    /\ pcS' = "post_r"
    /\ UNCHANGED <<retS, pcW, vL, vO, vU, vE, vF, q, produced, outs, hand, vD, vZ, vG>>

SPostOpR ==
    /\ pcS = "post_r" /\ Si
    /\ \E e \in BOOLEAN : err' = (err \/ (e /\ res["S"] # "ok"))
    /\ pcS' = "end"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, poisoned, downTorn, wterm, vK, hand, vD, vZ, vG>>

SStart ==
    /\ pcS = "start" /\ Si /\ ~err
    /\ pcS' = "run" /\ pcW' = "loop"
    /\ UNCHANGED <<retS, vW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

\* after the interrupt it read before the open the utility unloads nothing: it closes the object file
SStartIntr ==
    /\ pcS = "start" /\ Si /\ err
    /\ pcS' = "close"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

SRunEnq ==
    /\ pcS = "run" /\ Si /\ ~err /\ produced < NB
    /\ pcS' = "enq"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

\* text_print_request_flush: a queue with room takes the block, error or not; a full one is tried again until
\* error_occurred
SEnq ==
    /\ pcS = "enq"
    /\ IF q < QMax
       THEN q' = q + 1 /\ produced' = produced + 1 /\ pcS' = "run"
       \* dead-ok: `SEnq`'s give-up at a full queue after an error: the error comes from the writer's end after its failed write, and th...
       ELSE err /\ pcS' = "run" /\ UNCHANGED <<q, produced>>
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, vF, outs, logs, hand, vD, vZ, vG>>

\* what the utility prints goes to the tool in a frame nobody answers, wherever it prints
SRunOut ==
    /\ pcS \in {"start", "run", "end"} /\ Si /\ outs < NOut
    /\ Issue("S", "out")
    /\ outs' = outs + 1
    /\ UNCHANGED <<vP, vL, vO, vU, vE, vF, q, produced, logs, hand, vD, vZ, vG>>

\* the unload log is a file of the tool's host too
SRunLog ==
    /\ pcS = "run" /\ Si /\ logs < NLog
    /\ Issue("S", "op")
    /\ logs' = logs + 1
    /\ pcS' = "log_r"
    /\ UNCHANGED <<retS, pcW, vL, vO, vU, vE, vF, q, produced, outs, hand, vD, vZ, vG>>

SLogR ==
    /\ pcS = "log_r" /\ Si
    /\ err' = (err \/ res["S"] # "ok")
    /\ pcS' = "run"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, poisoned, downTorn, wterm, vK, hand, vD, vZ, vG>>

SRunIntr ==
    /\ pcS = "run" /\ Si /\ intr /\ ~err
    /\ err' = TRUE
    /\ UNCHANGED <<vP, vW, vL, vO, vU, vE, poisoned, downTorn, wterm, vK, hand, vD, vZ, vG>>

SRunTerm ==
    /\ pcS = "run" /\ Si /\ (err \/ produced = NB)
    /\ wterm' = TRUE
    /\ pcS' = IF Mutant = "no_join" THEN "close" ELSE "join"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, poisoned, downTorn, err, vK, hand, vD, vZ, vG>>

\* session_only: the session's thread sends the writer's block where it can look for one
SPump ==
    /\ Carrier = "session_only" /\ pcS \in {"run", "join"} /\ Si /\ hand = "full"
    /\ Issue("S", "wr")
    \* dead-ok: `SPump`, `SPumpR`, the hand-over branch of `WDeq`, `WHandR`: the option `Carrier = "session_only"` only (`mutant-opti...
    /\ retS' = pcS /\ pcS' = "pump_r"
    /\ UNCHANGED <<pcW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

SPumpR ==
    /\ pcS = "pump_r" /\ Si
    \* dead-ok: `SPump`, `SPumpR`, the hand-over branch of `WDeq`, `WHandR`: the option `Carrier = "session_only"` only (`mutant-opti...
    /\ hand' = IF res["S"] = "ok" THEN "ok" ELSE "err"
    /\ pcS' = retS
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, vF, vK, vD, vZ, vG>>

SJoin ==
    /\ pcS = "join" /\ Si /\ pcW = "done"
    /\ pcS' = "close"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

SClose ==
    /\ pcS = "close" /\ Si
    /\ Issue("S", "op")
    /\ pcS' = "close_r"
    /\ UNCHANGED <<retS, pcW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

SCloseR ==
    /\ pcS = "close_r" /\ Si
    /\ err' = (err \/ res["S"] # "ok")
    /\ pcS' = "end"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, poisoned, downTorn, wterm, vK, hand, vD, vZ, vG>>

SEnd ==
    /\ pcS = "end" /\ Si
    /\ Issue("S", "end")
    /\ pcS' = "end_r"
    /\ UNCHANGED <<retS, pcW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

\* a request that gave up an answer or a frame ends its session: the connection is closed, not read again
SEndR ==
    /\ pcS = "end_r" /\ Si
    /\ closed' = (poisoned /\ Mutant # "keep_conn")
    /\ pcS' = "done"
    /\ UNCHANGED <<retS, pcW, vW, vL, vO, vU, vE, vF, vK, hand, vD, ended, vG>>

\* the session reads its next request: a late answer is on the connection instead
NextRead ==
    /\ pcS = "done" /\ ~closed /\ tool = "up" /\ u1 # "none" /\ ~misparse
    \* dead-ok: `NextRead`: `mutant-keep-conn` only (`IndInv` `EndIsLast`: a request that gave up closed its session)
    /\ misparse' = TRUE
    /\ UNCHANGED <<vP, vW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, torn, stolen, wasted, late>>

SProg ==
    \/ SOpen \/ SOpenIntr \/ SOpenR \/ SPreOp \/ SPreOpR \/ SPostOp \/ SPostOpR \/ SStart \/ SStartIntr \/ SRunEnq \/ SEnq \/ SRunOut \/ SRunLog \/ SLogR \/ SRunIntr \/ SRunTerm
    \/ SPump \/ SPumpR \/ SJoin \/ SClose \/ SCloseR \/ SEnd \/ SEndR

-----------------------------------------------------------------------------
(* The writer thread. *)

Wi == w["W"] = "idle"

\* the writer writes every block it takes, whatever error_occurred says
WDeq ==
    /\ pcW = "loop" /\ Wi /\ q > 0
    /\ q' = q - 1
    /\ IF Carrier = "mutex"
       THEN Issue("W", "wr") /\ pcW' = "wr_r" /\ hand' = hand
       \* dead-ok: `SPump`, `SPumpR`, the hand-over branch of `WDeq`, `WHandR`: the option `Carrier = "session_only"` only (`mutant-opti...
       ELSE hand' = "full" /\ pcW' = "hand_w" /\ UNCHANGED vW
    /\ UNCHANGED <<pcS, retS, vL, vO, vU, vE, vF, produced, outs, logs, vD, vZ, vG>>

\* a failed write ends the writer's loop: it leaves the rest of the queue and sets error_occurred as it ends
WWrR ==
    /\ pcW = "wr_r" /\ Wi
    /\ pcW' = IF res["W"] = "ok" \/ Mutant = "ignore_wr_err" THEN "loop" ELSE "exit"
    /\ UNCHANGED <<pcS, retS, vW, vL, vO, vU, vE, vF, vK, hand, vD, vZ, vG>>

WHandR ==
    /\ pcW = "hand_w" /\ hand \in {"ok", "err"}
    \* dead-ok: `SPump`, `SPumpR`, the hand-over branch of `WDeq`, `WHandR`: the option `Carrier = "session_only"` only (`mutant-opti...
    /\ err' = (err \/ hand = "err")
    /\ hand' = "none"
    /\ pcW' = "loop"
    /\ UNCHANGED <<pcS, retS, vW, vL, vO, vU, vE, poisoned, downTorn, wterm, vK, vD, vZ, vG>>

WExit ==
    /\ Wi
    /\ \/ pcW = "loop" /\ wterm /\ (q = 0 \/ Mutant = "exit_undrained") /\ err' = err
       \/ pcW = "exit" /\ err' = TRUE
    /\ pcW' = "done"
    /\ UNCHANGED <<pcS, retS, vW, vL, vO, vU, vE, poisoned, downTorn, wterm, vK, hand, vD, vZ, vG>>

WProg == WDeq \/ WWrR \/ WHandR \/ WExit

-----------------------------------------------------------------------------
SNext == SProg \/ Wire("S")
WNext == WProg \/ Wire("W")

Next == SNext \/ WNext \/ ToolDo \/ ToolDie \/ Hangup \/ Interrupt \/ NextRead

Spec == Init /\ [][Next]_vars
\* the server's own threads go on; nothing is assumed of the tool
FairSpec == Spec /\ WF_vars(SNext) /\ WF_vars(WNext) /\ WF_vars(Hangup)
\* environment assumption of F7: a tool that is not gone does the operation it was sent
FairToolSpec == FairSpec /\ WF_vars(ToolDo)

Done == pcS = "done" /\ pcW \in {"off", "done"}

\* F1: the tool reads whole frames: no frame starts inside another one or after a half-sent one
FrameWhole == ~torn
\* F2: an answer is read by the thread whose operation it answers
AnswerToAsker == ~stolen
\* F3: the session reads no late answer as a request
NoStaleParse == ~misparse
AlignedAtEnd == (pcS = "done" /\ ~poisoned /\ tool = "up") => (u1 = "none" /\ o1 = "none")
\* F4: after a failed write no further write is sent for that file
StopsAtFailedWrite == ~wasted
\* F5: nothing follows the request's final frame
QuietAfterEnd == ~late
\* F6: without an error every queued block is in the tool's file when the request is over
AllDelivered == (Done /\ ~err /\ ~poisoned /\ ~fbad) => fileBlocks = NB
\* F7 (FairToolSpec): the request ends
Ends == <>Done
\* F8 (FairSpec): an interrupted request ends whatever the tool does
\* an interrupt the utility has not consumed: one that came after its reads around the object file's open
InterruptEnds == (intr /\ pcS \notin {"open", "open_r"}) ~> Done
\* the runs of the liveness cfgs to their end, the paths their unit tests follow (cubrid-unit-test, TLA+ spec to
\* unit test): the request ends; an interrupted request ends
\* a witness: an interrupt that comes while the object file opens ends the unload before its threads
NotStoppedAtClasses == ~(pcS = "close" /\ pcW = "off" /\ err /\ res["S"] = "ok")
IntrAfterOpen == (~intr /\ intr') => pcS # "open"
\* a witness: the log's open failed on the tool's host and the unload went on to its end without it
NotUnloadedWithoutLog == ~(pcS = "close" /\ pcW = "done" /\ res["S"] = "err" /\ logs = 1 /\ fileBlocks = NB)
NotFinished == ~Done
NotFinishedInterrupted == ~(intr /\ Done)

(* The steps the code can follow (the path tests' ACTION_CONSTRAINT, MAP.md "Path tests"): the model lets the
   session's thread do these where the code does not.
   - no file operation of the session's thread while the writer runs (SRunLog): the code has none there;
   - an unload's output frame only after a block the session's thread printed and queued: the gauge (gauge_show)
     is shown after an area the session's thread printed (a load, NB = 0, sends its log lines wherever it prints);
   - no further area after the interrupt: the utility reads it at every fetch (SRunIntr);
   - no log operation when no log was opened (the object file's open failed, the interrupt ended the unload
     before the log's open), and no log open after the interrupt was read;
   - the tool does not die before the object file's open, nor the threads start after it died: the session thread
     reads the list of classes and writes the object file's header first (operations the path does not model,
     which the test answers);
   - the final frame is not given up at the interrupt: the dispatcher's write of the reply does not look at it. *)
Followable ==
    /\ ~(pcS = "run" /\ pcS' = "log_r")
    /\ outs' > outs => (NB = 0 \/ (pcS = "run" /\ produced > 0))
    /\ (pcS = "run" /\ pcS' = "enq") => ~intr
    /\ (pcS = "end" /\ pcS' = "post_r") => (pcW # "off" \/ logs > 0)
    /\ (pcS = "start" /\ pcS' = "pre_r") => ~err
    /\ kind["S"] = "end" => downTorn' = downTorn
    /\ (tool = "up" /\ tool' = "dead") => pcS # "open"
    /\ (pcS = "start" /\ pcS' = "run") => tool = "up"

\* witnesses
NotDoneClean == ~(Done /\ ~err /\ ~poisoned /\ fileBlocks = NB)
NotWriteFailed == ~(Done /\ fbad /\ ~poisoned)
NotGivenUp == ~(Done /\ poisoned /\ tool = "up" /\ closed /\ ended)
NotToolDied == ~(Done /\ tool = "dead")
NotTornSend == ~(Done /\ downTorn)
NotContended == ~(w["S"] = "want" /\ w["W"] = "wait")
NotLateAnswer == ~(pcS = "done" /\ closed /\ u1 # "none")
-----------------------------------------------------------------------------
(* The inductive invariant of the design that is taken: Carrier = "mutex", Ack = "each", no mutant. *)

Held(t) == w[t] \in {"locked", "mid", "wait"}
\* the wire mutex is held from the frame's head to its answer
MtxHolder == \A t \in Thr : Held(t) <=> mtx = t
MidIs == /\ \A t \in Thr : w[t] = "mid" <=> mid = t
\* one operation is out at a time
OneOut ==
    /\ o2 = "none" /\ u2 = "none" /\ ~ow2 /\ ~ue2
    /\ ~(o1 # "none" /\ u1 # "none")
    /\ ow1 = (o1 = "W")
    /\ tool = "dead" => o1 = "none"
\* an operation or an answer on the connection belongs to the thread that waits, unless the wait was given up
OutIsWaited ==
    /\ o1 # "none" => (poisoned \/ w[o1] = "wait")
    /\ u1 # "none" => (poisoned \/ w[u1] = "wait")
\* a connection that was given up has nobody waiting, and carries at most its final frame
PoisonQuiet ==
    /\ poisoned => \A t \in Thr : w[t] # "wait" /\ (w[t] = "mid" => kind[t] = "end")
    /\ downTorn => poisoned
\* which frame a thread is in follows from where its program is
PcKind ==
    /\ w["S"] # "idle" =>
         \/ pcS \in {"open_r", "pre_r", "log_r", "close_r", "post_r"} /\ kind["S"] = "op"
         \/ pcS \in {"start", "run", "end"} /\ kind["S"] = "out"
         \/ pcS = "end_r" /\ kind["S"] = "end"
    /\ w["W"] # "idle" => pcW = "wr_r" /\ kind["W"] = "wr"
    /\ pcS # "pump_r" /\ pcW # "hand_w" /\ hand = "none" /\ retS = "run"
    /\ \A t \in Thr : w[t] = "wait" => kind[t] \in {"op", "wr"}
\* the writer exists from the start of the class to the join
PcOrder ==
    /\ pcS \in {"open", "open_r", "start", "pre_r"} => (pcW = "off" /\ produced = 0 /\ q = 0 /\ ~wterm)
    /\ pcW = "off" => (pcS \in {"open", "open_r", "start", "pre_r"}
                       \/ (pcS \in {"close", "close_r", "end", "post_r", "end_r", "done"} /\ err))
    /\ pcS \in {"close", "close_r", "end", "post_r", "end_r", "done"} => pcW \in {"off", "done"}
    /\ wterm => pcS \in {"join", "close", "close_r", "end", "post_r", "end_r", "done"}
    /\ pcS \in {"join", "close", "close_r", "end", "post_r", "end_r", "done"} => (err \/ produced = NB)
    /\ pcW = "done" => ((wterm /\ q = 0) \/ err)
    /\ pcS = "enq" => produced < NB
\* the final frame is the last thing on the connection
EndIsLast ==
    /\ ended => (pcS \in {"end_r", "done"} /\ \A t \in Thr : w[t] = "idle")
    /\ (pcS = "done" \/ (pcS = "end_r" /\ w["S"] = "idle")) => (ended \/ poisoned)
    /\ IF pcS = "done" THEN closed = poisoned ELSE ~closed
\* a failed write is known to the writer before it sends anything else
FbadKnown ==
    /\ fbad => \/ pcW \in {"exit", "done"}
               \/ pcW = "wr_r" /\ \/ w["W"] = "wait" /\ u1 = "W" /\ ue1
                                  \/ w["W"] = "idle" /\ res["W"] # "ok"
    /\ fbad => (o1 # "W" /\ w["W"] \in {"idle", "wait"})
\* a write whose wait was given up is an error of the writer
StaleKnown ==
    ((o1 = "W" \/ u1 = "W") /\ w["W"] # "wait") =>
        (w["W"] = "idle" /\ (pcW \in {"exit", "done"} \/ (pcW = "wr_r" /\ res["W"] = "fail")))
\* where the queued blocks are
AtWriter == IF pcW = "wr_r" /\ w["W"] \in {"want", "locked", "mid"} THEN 1 ELSE 0
AtTool == IF o1 = "W" THEN 1 ELSE 0
Blocks ==
    /\ fileBlocks + q + AtWriter + AtTool <= produced
    /\ (~err /\ ~poisoned /\ ~fbad /\ (tool = "up" \/ ended)) => produced = fileBlocks + q + AtWriter + AtTool
NoGhost == ~torn /\ ~stolen /\ ~misparse /\ ~wasted /\ ~late

IndInv ==
  /\ TypeOK
  /\ FrameWhole
  /\ AnswerToAsker
  /\ NoStaleParse
  /\ AlignedAtEnd
  /\ StopsAtFailedWrite
  /\ QuietAfterEnd
  /\ AllDelivered
  /\ MtxHolder
  /\ MidIs
  /\ OneOut
  /\ OutIsWaited
  /\ PoisonQuiet
  /\ PcKind
  /\ PcOrder
  /\ EndIsLast
  /\ FbadKnown
  /\ StaleKnown
  /\ Blocks
  /\ NoGhost

CInit ==
    /\ NB \in 0..3 /\ QMax \in 1..2 /\ NOut \in 0..1 /\ NLog \in 0..1
    /\ Carrier = "mutex" /\ Ack = "each" /\ Mutant = "none"
================================================================================
