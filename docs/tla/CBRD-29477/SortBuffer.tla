----------------------------- MODULE SortBuffer -----------------------------
EXTENDS Integers

\* The count of the buffers of a parallel sort (external_sort.c, work_memory.c). A leader takes one buffer for each of three workers. A worker
\* writes its buffer from both ends. The middle that nobody has written is the gap; it is not counted. Before a worker writes into the gap
\* it makes the gap smaller, adds the difference to the shared counter and looks at the limit. The leader gives the buffers back when all
\* workers have ended. Sizes are in steps.

CONSTANTS S,
          Limit,
          Mutant

\* apalache-type: S Int
\* apalache-type: Limit Int
\* apalache-type: Mutant Str

VARIABLES phase,
          mem,
          work,
          gapFrom,
          gapTo,
          pend,
          low,
          high,
          counter,
          badWrite

\* apalache-type: phase Str
\* apalache-type: mem Int -> Str
\* apalache-type: work Int -> Str
\* apalache-type: gapFrom Int -> Int
\* apalache-type: gapTo Int -> Int
\* apalache-type: pend Int -> Int
\* apalache-type: low Int -> Int
\* apalache-type: high Int -> Int
\* apalache-type: counter Int
\* apalache-type: badWrite Bool

vars == <<phase, mem, work, gapFrom, gapTo, pend, low, high, counter, badWrite>>

Bufs == {1, 2, 3}

\* @type: (Int) => Int;
Gap(b) == gapTo[b] - gapFrom[b]
\* what the owner of the buffer has put into the shared counter
\* @type: (Int) => Int;
Counted(b) == IF mem[b] \in {"held", "refused"} THEN S - Gap(b) - pend[b] ELSE 0
\* @type: (Int) => Int;
Touched(b) == IF mem[b] \in {"held", "refused"} THEN low[b] + (S - high[b]) ELSE 0

Init ==
  /\ phase = "alloc"
  /\ mem = [b \in Bufs |-> "none"]
  /\ work = [b \in Bufs |-> "idle"]
  /\ gapFrom = [b \in Bufs |-> 0]
  /\ gapTo = [b \in Bufs |-> 0]
  /\ pend = [b \in Bufs |-> 0]
  /\ low = [b \in Bufs |-> 0]
  /\ high = [b \in Bufs |-> S]
  /\ counter = 0
  /\ badWrite = FALSE

\* workmem_buf_alloc_ends (): the buffer has its gap, a step at each end is not in the counter yet
Take(b) ==
  /\ phase = "alloc"
  /\ mem[b] = "none"
  /\ \A c \in Bufs : pend[c] = 0
  /\ mem' = [mem EXCEPT ![b] = "held"]
  /\ gapFrom' = [gapFrom EXCEPT ![b] = 1]
  /\ gapTo' = [gapTo EXCEPT ![b] = S - 1]
  /\ pend' = [pend EXCEPT ![b] = 2]
  /\ UNCHANGED <<phase, work, low, high, counter, badWrite>>

\* the atomic add in workmem_area_add_used (), then the look at the limit: over it the leader gives up, or goes on when it is not chosen
CountFirst(b) ==
  /\ phase = "alloc"
  /\ mem[b] = "held" /\ pend[b] > 0
  /\ counter' = counter + pend[b]
  /\ pend' = [pend EXCEPT ![b] = 0]
  /\ \/ UNCHANGED <<phase, mem>>
     \/ /\ counter + pend[b] > Limit
        /\ mem' = [mem EXCEPT ![b] = "refused"]
        /\ phase' = "free"
  /\ UNCHANGED <<work, gapFrom, gapTo, low, high, badWrite>>

Start ==
  /\ phase = "alloc"
  /\ \A b \in Bufs : mem[b] = "held" /\ pend[b] = 0
  /\ phase' = "run"
  /\ work' = [b \in Bufs |-> "run"]
  /\ UNCHANGED <<mem, gapFrom, gapTo, pend, low, high, counter, badWrite>>

MayWrite(b) == work[b] = "run" \/ (Mutant = "written_first" /\ work[b] = "grown")

\* a record at the low end; pages are taken by the system here
WriteLow(b) ==
  /\ MayWrite(b)
  /\ low[b] < (IF Gap(b) = 0 THEN high[b] ELSE gapFrom[b])
  /\ low' = [low EXCEPT ![b] = low[b] + 1]
  /\ badWrite' = (badWrite \/ mem[b] # "held")
  /\ UNCHANGED <<phase, mem, work, gapFrom, gapTo, pend, high, counter>>

\* its pointer and its slots at the high end
WriteHigh(b) ==
  /\ MayWrite(b)
  /\ high[b] > (IF Gap(b) = 0 THEN low[b] ELSE gapTo[b])
  /\ high' = [high EXCEPT ![b] = high[b] - 1]
  /\ badWrite' = (badWrite \/ mem[b] # "held")
  /\ UNCHANGED <<phase, mem, work, gapFrom, gapTo, pend, low, counter>>

\* workmem_buf_extend (): the gap gets smaller; 0, 0 is no gap. A merge takes all of the buffer at once.
Shrink(b, from, to) ==
  /\ work[b] = "run"
  /\ Gap(b) > 0
  /\ from >= gapFrom[b] /\ from <= to /\ to <= gapTo[b]
  /\ to - from < Gap(b)
  /\ gapFrom' = [gapFrom EXCEPT ![b] = IF from = to THEN 0 ELSE from]
  /\ gapTo' = [gapTo EXCEPT ![b] = IF from = to THEN 0 ELSE to]
  /\ pend' = [pend EXCEPT ![b] = Gap(b) - (to - from)]
  /\ work' = [work EXCEPT ![b] = "grown"]
  /\ UNCHANGED <<phase, mem, low, high, counter, badWrite>>

CountMore(b) ==
  /\ work[b] = "grown"
  /\ counter' = counter + pend[b]
  /\ pend' = [pend EXCEPT ![b] = 0]
  /\ work' = [work EXCEPT ![b] = "look"]
  /\ UNCHANGED <<phase, mem, gapFrom, gapTo, low, high, badWrite>>

\* rtmem_must_refuse (): over the limit the statement ends when it was chosen; what was counted stays until the buffer goes back
Look(b) ==
  /\ work[b] = "look"
  /\ \/ work' = [work EXCEPT ![b] = "run"]
     \/ counter > Limit /\ work' = [work EXCEPT ![b] = "ended"]
  /\ UNCHANGED <<phase, mem, gapFrom, gapTo, pend, low, high, counter, badWrite>>

\* no more rows, or an error, at any fill
EndWork(b) ==
  /\ work[b] = "run"
  /\ work' = [work EXCEPT ![b] = "ended"]
  /\ UNCHANGED <<phase, mem, gapFrom, gapTo, pend, low, high, counter, badWrite>>

\* SORT_WAIT_PARALLEL ()
Join ==
  /\ phase = "run"
  /\ (Mutant = "no_join" \/ \A b \in Bufs : work[b] = "ended")
  /\ phase' = "free"
  /\ UNCHANGED <<mem, work, gapFrom, gapTo, pend, low, high, counter, badWrite>>

\* workmem_buf_free (): the counter first, then the memory. The memory is not "held" from the first of the two on.
GiveBack(b) ==
  /\ phase = "free"
  /\ mem[b] \in {"held", "refused"}
  /\ counter' = counter - (IF Mutant = "part_not_given_back" THEN 2 ELSE IF Mutant = "whole_size" THEN S ELSE S - Gap(b))
  /\ mem' = [mem EXCEPT ![b] = "back"]
  /\ gapFrom' = [gapFrom EXCEPT ![b] = 0]
  /\ gapTo' = [gapTo EXCEPT ![b] = 0]
  /\ UNCHANGED <<phase, work, pend, low, high, badWrite>>

Next ==
  \/ Start \/ Join
  \/ \E b \in Bufs :
       \/ Take(b) \/ CountFirst(b) \/ WriteLow(b) \/ WriteHigh(b) \/ CountMore(b) \/ Look(b) \/ EndWork(b) \/ GiveBack(b)
       \/ \E from \in 0..S : \E to \in 0..S : Shrink(b, from, to)

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ phase \in {"alloc", "run", "free"}
  /\ mem \in [Bufs -> {"none", "held", "refused", "back"}]
  /\ work \in [Bufs -> {"idle", "run", "grown", "look", "ended"}]
  /\ DOMAIN gapFrom = Bufs /\ DOMAIN gapTo = Bufs /\ DOMAIN pend = Bufs /\ DOMAIN low = Bufs /\ DOMAIN high = Bufs
  /\ \A b \in Bufs :
       /\ gapFrom[b] >= 0 /\ gapFrom[b] <= S /\ gapTo[b] >= 0 /\ gapTo[b] <= S
       /\ pend[b] >= 0 /\ pend[b] <= S
       /\ low[b] >= 0 /\ low[b] <= S /\ high[b] >= 0 /\ high[b] <= S
  /\ badWrite \in BOOLEAN

\* what the limit check reads is never less than what the held buffers take of the system
C1_CountedNotBelowTouched == counter >= Touched(1) + Touched(2) + Touched(3)

\* after a normal end, an error and a refusal nothing stays in the counter
C2_NothingStays == (\A b \in Bufs : mem[b] \in {"none", "back"}) => counter = 0

C3_NoWriteAfterGiveBack == ~badWrite

IndInv ==
  /\ TypeOK
  /\ badWrite = FALSE
  /\ counter = Counted(1) + Counted(2) + Counted(3)
  \* the leader counts one buffer before it takes the next
  /\ (phase = "alloc" => \A b, c \in Bufs : b # c => pend[b] = 0 \/ pend[c] = 0)
  /\ \A b \in Bufs :
       /\ gapFrom[b] <= gapTo[b]
       /\ low[b] <= high[b]
       /\ (Gap(b) > 0 => low[b] <= gapFrom[b] /\ high[b] >= gapTo[b])
       /\ (mem[b] = "none" => phase # "run" /\ work[b] = "idle" /\ low[b] = 0 /\ high[b] = S /\ Gap(b) = 0 /\ pend[b] = 0)
       /\ (mem[b] = "back" => phase = "free" /\ pend[b] = 0 /\ Gap(b) = 0)
       /\ (mem[b] = "refused" => phase = "free" /\ pend[b] = 0)
       /\ (work[b] = "idle" => phase # "run" /\ low[b] = 0 /\ high[b] = S)
       /\ (work[b] \in {"run", "grown", "look"} => phase = "run" /\ mem[b] = "held")
       /\ (work[b] = "ended" => phase # "alloc")
       /\ (pend[b] > 0 => mem[b] = "held" /\ (work[b] = "grown" \/ (phase = "alloc" /\ pend[b] = 2)))
       \* what was counted before this step covers what was written
       /\ (mem[b] \in {"held", "refused"} => low[b] + (S - high[b]) <= S - Gap(b) - pend[b])

NotRefusedWorker == ~(phase = "free" /\ counter > Limit /\ \A b \in Bufs : work[b] = "ended")
NotFullBuffer == ~(\E b \in Bufs : mem[b] = "held" /\ low[b] = high[b])
NotRefusedAtTheStart == ~(\E b \in Bufs : mem[b] = "refused")
=============================================================================
