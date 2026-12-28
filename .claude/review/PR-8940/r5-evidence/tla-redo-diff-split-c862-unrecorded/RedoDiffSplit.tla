---------------------------- MODULE RedoDiffSplit----------------------------
(* PR #8940 (CBRD-28349), head 0e30e8d826: the redo data of a heap update is XORed with
   the undo data in parts (log_diff_recdes_split): the header after the type and the flags at
   the same offsets, the body before the tail by the starts of the bodies, an optional middle at
   the same offsets, and the tail both records end with by the ends of the records; the tail and
   middle lengths follow the redo data (two INT32, one unit here) and the redo length carries
   LOG_DIFF_SPLIT_LEN_FLAG (0x40000000). Updates whose header and record keep their lengths, and
   updates of equal header lengths whose records end differently, keep log_diff. Every reader
   restores the redo with log_diff_restore_redo. The log is the state the writer and the
   readers share: records 1..nd are durable, nd+1..nw are in the prior list / log buffer and a
   crash drops them. An image is a record type unit, a header whose first unit gives its length
   (the MVCC flags; real 8/16/24/32 bytes are 1..4 here) and a body; one unit stands for one
   8-byte word. MAP.md holds the claims, the refinement map and the mutants. *)
EXTENDS Integers, FiniteSets, Sequences

CONSTANTS Mutant, PairSet, MaxRecs, MaxCrash, HugeData
\* apalache-type: Mutant Str
\* apalache-type: PairSet Str
\* apalache-type: MaxRecs Int
\* apalache-type: MaxCrash Int
\* apalache-type: HugeData Bool

VARIABLES bin, up, nw, nd, log, crashes, seen, bad, upgraded, ooo, lost
\* apalache-type: bin Str
\* apalache-type: up Bool
\* apalache-type: nw Int
\* apalache-type: nd Int
\* apalache-type: log Int -> {w: Str, rcv: Str, u: {n: Int, b: Int -> Int}, r: {n: Int, b: Int -> Int}, zip: Bool, uzip: Bool, huge: Bool}
\* apalache-type: crashes Int
\* apalache-type: seen Str -> Set(Int)
\* apalache-type: bad Str -> Bool
\* apalache-type: upgraded Bool
\* apalache-type: ooo Bool
\* apalache-type: lost Bool

vars == <<bin, up, nw, nd, log, crashes, seen, bad, upgraded, ooo, lost>>

\* @typeAlias: img = {n: Int, b: Int -> Int};
\* @typeAlias: rec = {w: Str, rcv: Str, u: $img, r: $img, zip: Bool, uzip: Bool, huge: Bool};
RedoDiffSplitTypeAliases == TRUE

MaxL == 8
Pos == 1..MaxL
Byte == 0..3
Readers == {"rcv", "ha", "cdc"}
HOME == 0
NEWHOME == 1

Min(a, b) == IF a < b THEN a ELSE b
Max(a, b) == IF a > b THEN a ELSE b

\* bytewise XOR of two 2-bit values, as a table (Apalache does not finish with % and \div here)
XorT == [a \in Byte |-> [b \in Byte |->
          IF a = b THEN 0 ELSE IF a = 0 THEN b ELSE IF b = 0 THEN a ELSE 6 - a - b]]
Xor(a, b) == XorT[a][b]

\* @type: (Seq(Int)) => $img;
Mk(s) == [n |-> Len(s), b |-> [i \in Pos |-> IF i <= Len(s) THEN s[i] ELSE 0]]

NoImg == [n |-> 0, b |-> [i \in Pos |-> 0]]

\* mvcc_header_size_lookup[flags]: the header length follows from the flag byte
HL(f) == f + 1

(* log_recdes_image_body_offset: the number of bytes before the body, or -1 when the
   image is not a home record (REC_HOME, REC_NEWHOME) or is too short *)
\* @type: ($img) => Int;
TrueOff(img) ==
  IF img.n < 2 THEN -1
  ELSE IF img.b[1] # HOME /\ img.b[1] # NEWHOME THEN -1
  ELSE IF img.n < 1 + HL(img.b[2]) THEN -1
  ELSE 1 + HL(img.b[2])

\* @type: ($img) => Int;
BodyOff(img) ==
  IF img.n < 2 THEN -1
  ELSE IF img.b[1] # HOME /\ img.b[1] # NEWHOME /\ Mutant # "no_type_check" THEN -1
  ELSE IF img.n < 1 + HL(img.b[2]) /\ Mutant # "no_len_check" THEN -1
  ELSE 1 + HL(img.b[2])

\* log_diff: redo[i] ^= undo[i] from the first unit, over the shorter length
\* @type: ($img, $img) => $img;
LogDiff(u, r) ==
  [n |-> r.n, b |-> [i \in Pos |-> IF i <= r.n /\ i <= u.n THEN Xor(r.b[i], u.b[i]) ELSE r.b[i]]]

(* round 4 (634c3d7ee4): the body before the tail is probed whenever it holds one word
   (sizeof (UINT64) = one unit; round 3 had LOG_DIFF_PROBE_MIN_LENGTH, 128 bytes, scaled to 3
   units, kept as Mutant "probe_min_128"); LOG_DIFF_PROBE_COUNT probes *)
PMin == 1
PCount == 8
(* LOG_DIFF_SPLIT_MIN_SUFFIX_LENGTH (16 bytes = 2 units): with headers of the same length the
   split needs a longer tail (round 3 took any tail: Mutant "suffix_gt_0") *)
MinSuf == 2

(* log_diff_count_equal_backward: the units the two images end with, at most lim (the
   largest s with the last s units equal) *)
\* @type: ($img, $img, Int) => Int;
EqBack(u, r, lim) ==
  Cardinality({s \in Pos : s <= lim /\ \A j \in Pos : j <= s => u.b[u.n - j + 1] = r.b[r.n - j + 1]})

(* a read of unit i of an image; outside the image's units -1, which no unit holds (C6 names
   the reads that land there) *)
\* @type: ($img, Int) => Int;
Rd(img, i) == IF i >= 1 /\ i <= img.n THEN img.b[i] ELSE -1

(* log_diff_recdes_split_lengths: ok (split or log_diff), the tail s and the middle m.
   Round 5 (c862e3677d): the probes lie in [bs, pe), pe = MIN (rest, MIN (undo_length,
   redo_offset + undo body length)), so both reads of a probe lie in both images; a tie keeps
   log_diff for records of the same length or a redo body before the tail longer than the undo
   (rest > u.n), and XORs body to body otherwise.
   Mutant "no_layout_check": split also when header and record keep their lengths;
   "suffix_gt_0": with headers of the same length any tail is taken (round 3);
   "tie_middle": the middle is taken on a tie of the probes; "no_middle": never a middle;
   "probe_min_128": the probe needs 3 units before the tail (round 3);
   "middle_on_equal_length": records of the same length take the middle too (round 3);
   "no_clip": round 4 (634c3d7ee4): no probe when rest > u.n or the redo body before the tail is
   longer than the undo body, probes over [bs, rest), a tie XORs body to body;
   "tie_body": a tie XORs body to body whatever the lengths (round 4's tie rule alone);
   "clip_undo_only": pe = MIN (rest, u.n), the body-distance read not clipped to the undo body *)
\* @type: ($img, $img) => {ok: Bool, s: Int, m: Int};
SplitLen(u, r) ==
  LET uo == BodyOff(u)
      ro == BodyOff(r)
      s == EqBack(u, r, Min(u.n - uo, r.n - ro))
      rest == r.n - s
      bs == Max(uo, ro)
      ub == ro + (u.n - uo)
      un == u.n
      pu == Min(un, ub)
      pe == IF Mutant = "no_clip" THEN rest
            ELSE IF Mutant = "clip_undo_only" THEN Min(rest, un)
            ELSE Min(rest, pu)
      noprobe == \/ Mutant = "no_clip" /\ (rest > u.n \/ rest - ro > u.n - uo)
                 \/ pe - bs < (IF Mutant = "probe_min_128" THEN 3 ELSE PMin)
                 \/ Mutant = "no_middle"
      \* 0-based probe offsets, one unit wide (sizeof (UINT64) = 1 unit)
      P(k) == bs + ((pe - bs - 1) * k) \div (PCount + 1)
      so == Cardinality({k \in 1..PCount : LET i == P(k) + 1 IN Rd(u, i) = Rd(r, i)})
      sb == Cardinality({k \in 1..PCount : LET i == P(k) + 1
                                                j == uo + (P(k) - ro) + 1 IN Rd(u, j) = Rd(r, i)})
      tieBody == Mutant \in {"no_clip", "tie_body"}
  IN IF uo <= 0 \/ ro <= 0 THEN [ok |-> FALSE, s |-> 0, m |-> 0]
     ELSE IF uo = ro /\ u.n = r.n /\ Mutant # "no_layout_check" THEN [ok |-> FALSE, s |-> 0, m |-> 0]
     ELSE IF uo = ro THEN [ok |-> s > (IF Mutant = "suffix_gt_0" THEN 0 ELSE MinSuf), s |-> s, m |-> 0]
     ELSE IF noprobe THEN [ok |-> TRUE, s |-> s, m |-> 0]
     ELSE IF so < sb \/ (so = sb /\ tieBody) THEN [ok |-> TRUE, s |-> s, m |-> 0]
     ELSE IF (u.n = r.n /\ Mutant # "middle_on_equal_length") \/ rest > u.n THEN [ok |-> FALSE, s |-> 0, m |-> 0]
     ELSE IF so = sb /\ Mutant # "tie_middle" THEN [ok |-> TRUE, s |-> s, m |-> 0]
     ELSE [ok |-> TRUE, s |-> s, m |-> rest - bs]

(* C6 (round 5 commit message and code comment: "the probes must lie in both records, at the same
   offsets and at the same distances from the start of the body"): every probe the writer reads
   lies inside both images, read at the same offset and at the same distance from the body *)
\* @type: ($img, $img) => Bool;
ProbesInside(u, r) ==
  LET uo == BodyOff(u)
      ro == BodyOff(r)
      s == EqBack(u, r, Min(u.n - uo, r.n - ro))
      rest == r.n - s
      bs == Max(uo, ro)
      ub == ro + (u.n - uo)
      un == u.n
      pu == Min(un, ub)
      pe == IF Mutant = "no_clip" THEN rest
            ELSE IF Mutant = "clip_undo_only" THEN Min(rest, un)
            ELSE Min(rest, pu)
      probed == /\ uo > 0 /\ ro > 0 /\ uo # ro
                /\ ~(Mutant = "no_clip" /\ (rest > u.n \/ rest - ro > u.n - uo))
                /\ pe - bs >= (IF Mutant = "probe_min_128" THEN 3 ELSE PMin)
                /\ Mutant # "no_middle"
      P(k) == bs + ((pe - bs - 1) * k) \div (PCount + 1)
  IN probed =>
       \A k \in 1..PCount :
         /\ P(k) >= bs /\ P(k) + 1 <= rest
         /\ P(k) + 1 <= u.n /\ P(k) + 1 <= r.n
         /\ uo + (P(k) - ro) >= uo /\ uo + (P(k) - ro) + 1 <= u.n

(* log_diff_recdes_split's checks on the lengths (the reader takes them from the log) *)
\* @type: ($img, $img, Int, Int) => Bool;
SplitOK(u, r, s, m) ==
  LET uo == BodyOff(u)
      ro == BodyOff(r)
  IN /\ uo > 0 /\ ro > 0
     /\ s >= 0 /\ s <= Min(u.n - uo, r.n - ro)
     /\ m >= 0 /\ m <= (r.n - ro) - s
     /\ (m > 0 => r.n - s <= u.n)

(* log_diff_recdes_split: the type and the flags (units 1, 2) stay; the header units up to the
   shorter header are XORed at the same offsets; the body up to the middle by the starts of the
   bodies; the middle at the same offsets; the tail by the ends. Each redo unit is XORed once,
   with an undo unit that depends only on the lengths, so the same call gives the redo back.
   Mutant "xor_flags": the flag unit is XORed too *)
\* @type: ($img, $img, Int, Int) => $img;
Split(u, r, s, m) ==
  LET uo == BodyOff(u)
      ro == BodyOff(r)
      fl == Min((r.n - ro) - s - m, u.n - uo)
      ms == r.n - s - m
      lo == IF Mutant = "xor_flags" THEN 2 ELSE 3
  IN [n |-> r.n,
      b |-> [i \in Pos |->
               IF i > r.n THEN r.b[i]
               ELSE IF i >= lo /\ i <= Min(uo, ro) THEN Xor(r.b[i], u.b[i])
               ELSE IF i > ro /\ i <= ro + fl THEN Xor(r.b[i], u.b[uo + (i - ro)])
               ELSE IF i > ms /\ i <= ms + m THEN Xor(r.b[i], u.b[i])
               ELSE IF i > r.n - s THEN Xor(r.b[i], u.b[u.n - r.n + i])
               ELSE r.b[i]]]

\* nonzero units of an image
\* @type: ($img) => Int;
NZ(img) == Cardinality({i \in Pos : i <= img.n /\ img.b[i] # 0})

(* nonzero units of a stored redo img, where raw is the set of redo header units the encoding
   leaves un-XORed (beyond the type unit): those count whole whatever code the model gives them,
   because a real header word is never zero; the type unit counts by its code, since in the code
   the type, the representation id with the flags and the CHN share the first word *)
\* @type: ($img, Set(Int)) => Int;
NZR(img, raw) == Cardinality({i \in Pos : i <= img.n /\ (img.b[i] # 0 \/ i \in raw)})

------------------------------------------------------------------------------
(* Image pairs <<undo, redo>> the writer logs *)

\* @type: ($img, $img) => {u: $img, r: $img};
Pr(a, c) == [u |-> a, r |-> c]

\* hand-picked: every decision class and the shapes the claims name (MAP.md "Pairs")
P1 == Pr(Mk(<<0, 0, 1, 0, 1, 1>>), Mk(<<0, 2, 1, 1, 1, 0, 1, 1>>))     \* vacuumed -> updated, same body
P2 == Pr(Mk(<<0, 1, 1, 0, 1, 1>>), Mk(<<0, 2, 1, 1, 0, 1, 0>>))       \* inserted -> updated, one body byte
P3 == Pr(Mk(<<0, 2, 0, 1, 1, 1, 0>>), Mk(<<0, 2, 1, 0, 1, 1, 1>>))    \* updated -> updated, same header length
P4 == Pr(Mk(<<0, 0, 1, 1, 0, 1, 1>>), Mk(<<0, 2, 1, 0, 0, 1, 1>>))    \* front of the body shrinks by the header growth
P5 == Pr(Mk(<<1, 0, 0, 1>>), Mk(<<1, 2, 1, 0, 0, 1>>))                \* REC_NEWHOME, same body
P6 == Pr(Mk(<<2, 3, 1>>), Mk(<<2, 1, 3>>))                            \* REC_RELOCATION (a forward OID)
P7 == Pr(Mk(<<0, 0, 1, 1>>), Mk(<<2, 1, 3>>))                         \* home -> relocation
P8 == Pr(Mk(<<0, 2, 1, 1, 0, 1>>), Mk(<<0, 0, 0, 1>>))                \* header shrinks
P9 == Pr(Mk(<<0, 0>>), Mk(<<0, 2, 1, 1>>))                            \* empty body
P10 == Pr(Mk(<<0, 2, 1>>), Mk(<<0, 0, 1>>))                           \* header longer than the image
P11 == Pr(Mk(<<0>>), Mk(<<0, 0, 1>>))                                 \* too short to hold the flags
\* round 3: the first-stored unit pair shrinks by the header growth and the last unit changes
P12 == Pr(Mk(<<0, 0, 1, 2, 3, 1>>), Mk(<<0, 2, 1, 1, 3, 2>>))     \* body before the tail shorter than 3 units: not probed in round 3, log_diff in round 4 (same record length)
P13 == Pr(Mk(<<0, 0, 1, 1, 2, 3, 1>>), Mk(<<0, 2, 1, 1, 2, 3, 2>>))  \* long enough to probe: the middle in round 3, log_diff in round 4 (same record length)
P14 == Pr(Mk(<<0, 2, 1, 1, 1, 2>>), Mk(<<0, 2, 1, 1, 1, 3, 2>>))  \* same header, a unit grows before the last
P15 == Pr(Mk(<<0, 0, 2, 1, 2, 1, 1>>), Mk(<<0, 2, 3, 3, 2, 1, 2>>))  \* long enough to probe, the probes tie: no middle (round 5: same record length, so log_diff)
\* round 4: P12 and P13 keep the record length, so the probe that finds the same offsets keeps log_diff
P16 == Pr(Mk(<<0, 0, 1, 1, 3, 1>>), Mk(<<0, 2, 2, 2, 3, 2, 1>>))     \* one unit before a short tail, records of other lengths: the middle
P17 == Pr(Mk(<<0, 1, 1, 1, 2, 3, 2>>), Mk(<<0, 1, 1, 3, 3, 2, 3, 2>>))  \* same header, a tail of 3 units (> MinSuf)
\* round 5: the first unit shrinks by the header growth, the unit after it stays at its offsets
\* and the last grows, so the redo body before the tail passes the undo (rest > u.n): r4 split
\* without a probe (Z1), r5 probes and keeps log_diff
P18 == Pr(Mk(<<0, 0, 1, 2, 3, 1, 2>>), Mk(<<0, 1, 1, 1, 3, 1, 1, 3>>))
\* round 5: the header shrinks by one unit, a body unit grows by one and the last grows: r4 split
\* without a probe (rest > u.n), r5 probes inside the undo body and XORs body to body
P19 == Pr(Mk(<<0, 1, 1, 1, 2, 3, 2>>), Mk(<<0, 0, 1, 2, 1, 3, 1, 1>>))
SmallPairs == {P1, P2, P3, P4, P5, P6, P7, P8, P9, P10, P11, P12, P13, P14, P15, P16, P17, P18, P19}

\* every image of up to 6 bytes: a type, a flag byte, header bytes, a body over {0, 1}
\* @type: Int => Set(Seq(Int));
Hdrs(f) == IF f = 0 THEN {<<>>} ELSE IF f = 1 THEN {<<0>>, <<1>>} ELSE {<<0, 1>>, <<1, 0>>}
\* @type: Set(Seq(Int));
Bodies == {<<>>, <<0>>, <<1>>, <<0, 1>>, <<1, 1>>, <<1, 0, 1>>, <<0, 1, 1>>}
AllImgs == {Mk(<<t, f>> \o bd) : t \in {0, 1, 2}, f \in 0..2, bd \in Bodies}
           \cup UNION {{Mk(<<t, f>> \o h \o bd) : h \in Hdrs(f), bd \in Bodies} : t \in {0, 1}, f \in 1..2}

\* one canonical pair per class of (type, flag) of undo and redo, for trace validation
\* @type: (Int, Int) => $img;
Canon(t, f) == IF t = 2 THEN Mk(<<2, 3, 1>>) ELSE Mk(<<t, f>> \o (IF f = 0 THEN <<>> ELSE IF f = 1 THEN <<1>> ELSE IF f = 2 THEN <<1, 1>> ELSE <<1, 1, 1>>) \o <<1, 0>>)
(* the same home class with the body <<2, 3, 2, 3>>, only for pairs whose header lengths
   differ: such a pair aligns, while the body <<1, 0>> ties or leaves fewer units by
   log_diff; the trace needs both, since the head decides on the bytes and not on the class
   (a pair of equal header lengths keeps one canonical pair, so the trace does not branch) *)
\* @type: (Int, Int) => $img;
CanonB(t, f) == Mk(<<t, f>> \o (IF f = 0 THEN <<>> ELSE IF f = 1 THEN <<1>> ELSE <<1, 1>>) \o <<2, 3, 2, 3>>)
CanonPairs == {Pr(Canon(tu, fu), Canon(tr, fr)) : tu \in {0, 1, 2}, fu \in 0..3, tr \in {0, 1, 2}, fr \in 0..3}
               \cup UNION {{Pr(CanonB(tu, fu), CanonB(tr, fr)) : tr \in {0, 1}, fr \in (0..2) \ {fu}} : tu \in {0, 1}, fu \in 0..2}

Pairs ==
  IF PairSet = "all" THEN {Pr(a, c) : a \in AllImgs, c \in AllImgs}
  ELSE IF PairSet = "trace" THEN SmallPairs \cup CanonPairs
  ELSE IF PairSet = "core" THEN {P1, P4, P16}
  ELSE IF PairSet = "scale" THEN {P1, P16}
  ELSE IF PairSet = "canon" THEN CanonPairs
  ELSE SmallPairs

------------------------------------------------------------------------------
(* The writer, prior_lsa_gen_undoredo_record_from_crumbs.  A record keeps its inputs;
   what the writer stored is a function of them and of the writer's binary. *)

(* The core pairs' constants for Apalache: the split lengths (SplitLen), the eligibility of the
   images (PairEligible) and the middle the claim asks for (MiddleCalc), written out. The Apalache
   cfgs replace LitTables by Yes (CONSTANT LitTables <- Yes) and fix the constants, which Apalache
   folds before the SMT encoding; on a symbolic record the computations (EqBack and the probe
   counts) did not finish the first step in 5400 s. Only the core pairs reach it: WfPairs is an
   IndInv conjunct and Next appends records of Pairs. LitOK (main cfg) checks the rows. *)
LitTables == FALSE
Yes == TRUE
\* @type: ($rec) => {sl: {ok: Bool, s: Int, m: Int}, el: Bool, mid: Bool};
LitRow(x) ==
  CASE Pr(x.u, x.r) = P1 -> [sl |-> [ok |-> TRUE, s |-> 4, m |-> 0], el |-> TRUE, mid |-> FALSE]
    [] Pr(x.u, x.r) = P4 -> [sl |-> [ok |-> TRUE, s |-> 3, m |-> 0], el |-> TRUE, mid |-> FALSE]
    [] Pr(x.u, x.r) = P16 -> [sl |-> [ok |-> TRUE, s |-> 1, m |-> 2], el |-> TRUE, mid |-> TRUE]
    [] OTHER -> [sl |-> [ok |-> FALSE, s |-> 0, m |-> 0], el |-> FALSE, mid |-> FALSE]

\* is_diff_split before log_zip: the split lengths of the record, or none
\* @type: ($rec) => {ok: Bool, s: Int, m: Int};
SL(x) == IF LitTables THEN LitRow(x).sl ELSE SplitLen(x.u, x.r)

(* per-pair tables for TLC: the pairs are constants, so TLC evaluates each table once instead of
   in every state. The TLC cfgs replace SL and Enc by SLMemo and EncMemo (CONSTANT SL <- SLMemo);
   Apalache, which inlines every operator at each use, keeps SL and Enc and reads LitRow. A record
   whose pair is not in Pairs (the trace's long canonical pairs) computes directly. *)
SLTab == [p \in Pairs |-> SplitLen(p.u, p.r)]

\* @type: ($rec) => {ok: Bool, s: Int, m: Int};
SLMemo(x) == LET xu == x.u
                 xr == x.r
                 xp == Pr(xu, xr)
             IN IF xp \in DOMAIN SLTab THEN SLTab[xp] ELSE SplitLen(xu, xr)

\* @type: ($rec) => Bool;
Sp(x) ==
  /\ x.w = "new"
  /\ Mutant # "base_writer"
  /\ (x.rcv = "upd" \/ Mutant = "no_rcv_check")
  /\ LET sl == SL(x)
         xu == x.u
         xr == x.r
     IN sl.ok /\ SplitOK(xu, xr, sl.s, sl.m)

\* is_redo_zip: both lengths reach log_Zip_min_size_to_compress and LZ4 shrank the redo;
\* the new binary refuses a zipped length above LOG_ZIP_LEN_MAX
\* @type: ($rec) => Bool;
Zipped(x) == x.zip /\ (~x.huge \/ x.w = "old" \/ Mutant = "no_zip_len_max")

\* the split only where SplitOK admits the lengths, as Sp guards it at the use
EncTab == [p \in Pairs |->
             [split |-> IF SplitOK(p.u, p.r, SLTab[p].s, SLTab[p].m)
                        THEN Split(p.u, p.r, SLTab[p].s, SLTab[p].m) ELSE p.r,
              diff |-> LogDiff(p.u, p.r)]]

\* the redo units stored (before LZ4), without the trailer
\* @type: ($rec) => $img;
Enc(x) == IF ~Zipped(x) THEN x.r ELSE IF Sp(x) THEN Split(x.u, x.r, SL(x).s, SL(x).m) ELSE LogDiff(x.u, x.r)

\* @type: ($rec) => $img;
EncMemo(x) ==
  IF ~Zipped(x) THEN x.r
  ELSE IF Pr(x.u, x.r) \in DOMAIN EncTab
  THEN IF Sp(x) THEN EncTab[Pr(x.u, x.r)].split ELSE EncTab[Pr(x.u, x.r)].diff
  ELSE IF Sp(x) THEN Split(x.u, x.r, SL(x).s, SL(x).m) ELSE LogDiff(x.u, x.r)

\* the trailer the writer appends: <<suffix, middle>>
\* @type: ($rec) => <<Int, Int>>;
Tl(x) == IF Zipped(x) /\ Sp(x) THEN <<SL(x).s, SL(x).m>> ELSE <<0, 0>>

(* the redo header units that count whole in either encoding: the first word after the type
   (flags and CHN, which an update always changes) and the redo header units past the shorter
   header, which the split leaves raw and log_diff XORs with undo body bytes; a real header word
   is never zero and never equals the undo body word it meets *)
\* @type: ($rec) => Set(Int);
HdrRaw(x) ==
  IF TrueOff(x.u) > 0 /\ TrueOff(x.r) > 0
  THEN {i \in Pos : i = 2 \/ (i > Min(TrueOff(x.u), TrueOff(x.r)) /\ i <= TrueOff(x.r))}
  ELSE {}

(* the nonzero units the writer stores (before LZ4), and the trailer as one unit when a length
   is not 0 *)
\* @type: ($rec) => Int;
Stored(x) ==
  IF ~Zipped(x) THEN NZ(Enc(x))
  ELSE NZR(Enc(x), HdrRaw(x)) + (IF Tl(x)[1] # 0 \/ Tl(x)[2] # 0 THEN 1 ELSE 0)

\* bit 30 of the stored rlength: the flag, or part of a length of 2^30 bytes or more
\* @type: ($rec) => Bool;
B30(x) == IF Zipped(x) THEN Sp(x) \/ x.huge ELSE x.huge


\* @type: ($rec) => $rec;
Old(x) == [w |-> "old", rcv |-> x.rcv, u |-> x.u, r |-> x.r, zip |-> x.zip, uzip |-> x.uzip, huge |-> x.huge]

------------------------------------------------------------------------------
(* The readers.  b is the binary of the reading process. *)

\* the length a reader takes: GET_ZIP_LEN of the new binary strips bit 30 as well
\* @type: (Str, Str, $rec) => Bool;
LenOK(rd, b, x) ==
  IF b = "old" THEN TRUE
  ELSE IF Zipped(x) THEN ~x.huge
  ELSE rd # "ha" \/ ~x.huge    \* la_get_log_data applies GET_ZIP_LEN to a raw rlength

\* DIFF_BODY_ALIGNED_CHECK on the stored rlength
\* @type: (Str, $rec) => Bool;
FlagRead(b, x) == b = "new" /\ Zipped(x) /\ B30(x)

\* @type: ($img) => $img;
Garble(u) == [n |-> u.n, b |-> [i \in Pos |-> Xor(u.b[i], 1)]]

\* la_get_zipped_data takes the unzipped undo when the undo was zipped
\* @type: (Str, $rec) => $img;
UndoRead(rd, x) == IF rd = "ha" /\ x.uzip /\ Mutant = "ha_undo_stale" THEN Garble(x.u) ELSE x.u

\* @type: (Str) => Bool;
Ignores(rd) ==
  \/ rd = "rcv" /\ Mutant = "rcv_ignores_flag"
  \/ rd = "ha" /\ Mutant = "ha_ignores_flag"
  \/ rd = "cdc" /\ Mutant = "cdc_ignores_flag"

(* log_diff_restore_redo: with the flag, the trailer gives the lengths, which are checked
   against the undo and the stored redo (failure: the reader stops, NoImg); Mutant
   "no_trailer_strip": the reader keeps the trailer as one more redo unit *)
\* @type: (Str, Str, $rec) => $img;
Decode(rd, b, x) ==
  IF ~LenOK(rd, b, x) THEN NoImg
  ELSE IF ~Zipped(x) THEN x.r
  ELSE IF FlagRead(b, x) /\ ~Ignores(rd)
  THEN IF ~SplitOK(UndoRead(rd, x), Enc(x), Tl(x)[1], Tl(x)[2]) THEN NoImg
       ELSE LET d == Split(UndoRead(rd, x), Enc(x), Tl(x)[1], Tl(x)[2])
            IN IF Mutant = "no_trailer_strip" THEN [n |-> d.n + 1, b |-> d.b] ELSE d
  ELSE LogDiff(UndoRead(rd, x), Enc(x))

(* for Apalache (LitTables): with Mutant "none" and no HugeData, a core pair's record decodes to
   its redo unless the old binary reads a split record; LitOK checks it against Decode on every
   record of the core pairs. Decode on the symbolic record (Split of Split) ran out of a 6 GB
   heap encoding Read *)
\* @type: (Str, Str, $rec) => Bool;
LitDecOK(rd, b, x) == ~(Zipped(x) /\ Sp(x) /\ b = "old")
\* @type: (Str, Str, $rec) => Bool;
DecOK(rd, b, x) == IF LitTables THEN LitDecOK(rd, b, x) ELSE Decode(rd, b, x) = x.r

Rcvs == {"upd", "other"}

------------------------------------------------------------------------------

\* an unused slot of the log
\* @type: $rec;
NoRec == [w |-> "old", rcv |-> "upd", u |-> NoImg, r |-> NoImg, zip |-> FALSE, uzip |-> FALSE, huge |-> FALSE]

Written == {i \in 1..MaxRecs : i <= nw}
Dur == {i \in 1..MaxRecs : i <= nd}

Init ==
  /\ bin \in {"old", "new"}
  /\ up = TRUE
  /\ nw = 0
  /\ nd = 0
  /\ log = [i \in 1..MaxRecs |-> NoRec]
  /\ crashes = 0
  /\ seen = [rd \in Readers |-> {}]
  /\ bad = [rd \in Readers |-> FALSE]
  /\ upgraded = FALSE
  /\ ooo = FALSE
  /\ lost = FALSE

\* the writer appends one record to the prior list (volatile until Flush)
\* @type: (Str, {u: $img, r: $img}, Bool, Bool, Bool) => Bool;
Write(rcv, p, zip, uzip, huge) ==
  /\ nw < MaxRecs
  /\ log' = [log EXCEPT ![nw + 1] = [w |-> bin, rcv |-> rcv, u |-> p.u, r |-> p.r,
                                     zip |-> zip, uzip |-> uzip, huge |-> huge]]
  /\ nw' = nw + 1
  /\ UNCHANGED <<bin, up, nd, crashes, seen, bad, upgraded, ooo, lost>>

\* logpb_flush_*: the oldest volatile record reaches the log volume
Flush ==
  /\ nd < nw
  /\ nd' = nd + 1
  /\ UNCHANGED <<bin, up, nw, log, crashes, seen, bad, upgraded, ooo, lost>>

\* kill -9: the prior list and the unflushed log buffer are lost
Crash ==
  /\ up
  /\ crashes < MaxCrash
  /\ up' = FALSE
  /\ nw' = nd
  \* the lost records leave no trace, so states after a crash do not differ by them
  /\ log' = [i \in 1..MaxRecs |-> IF i <= nd THEN log[i] ELSE NoRec]
  /\ lost' = (lost \/ nw > nd)
  /\ crashes' = crashes + 1
  /\ seen' = [seen EXCEPT !["rcv"] = {}, !["cdc"] = {}]
  /\ UNCHANGED <<bin, nd, bad, upgraded, ooo>>

\* the server is restarted on the new binary before its recovery runs
\* (Mutant "downgrade": or back on the old binary, which C4 excludes)
Upgrade ==
  /\ ~up
  /\ (bin = "old" \/ Mutant = "downgrade")
  /\ seen["rcv"] = {}
  /\ bin' = IF bin = "old" THEN "new" ELSE "old"
  /\ upgraded' = (bin = "old")
  /\ UNCHANGED <<up, nw, nd, log, crashes, seen, bad, ooo, lost>>

\* a reader decodes durable record i (recovery: serial or parallel redo, any order)
\* @type: (Str, Int) => Bool;
Read(rd, i) ==
  /\ i \in Dur
  /\ IF rd = "rcv" THEN ~up ELSE IF rd = "cdc" THEN up ELSE TRUE
  /\ seen' = [seen EXCEPT ![rd] = seen[rd] \cup {i}]
  /\ bad' = [bad EXCEPT ![rd] = bad[rd] \/ ~DecOK(rd, bin, log[i])]
  /\ ooo' = (ooo \/ (rd = "rcv" /\ \E j \in Dur : j < i /\ j \notin seen["rcv"]))
  /\ UNCHANGED <<bin, up, nw, nd, log, crashes, upgraded, lost>>

\* recovery is over when every durable record was redone
Restart ==
  /\ ~up
  /\ seen["rcv"] = Dur
  /\ up' = TRUE
  /\ UNCHANGED <<bin, nw, nd, log, crashes, seen, bad, upgraded, ooo, lost>>

Done ==
  /\ up /\ nw = MaxRecs /\ nd = nw
  /\ \A rd \in Readers \ {"rcv"} : seen[rd] = Dur
  /\ UNCHANGED vars

Next ==
  \* the guard first: TLC would enumerate every pair to find Write disabled
  \/ /\ nw < MaxRecs
     /\ \E rcv \in Rcvs, p \in Pairs, zip \in BOOLEAN, uzip \in BOOLEAN,
           huge \in (IF HugeData THEN BOOLEAN ELSE {FALSE}) :
          Write(rcv, p, zip, uzip /\ zip, huge /\ zip)
  \/ Flush
  \/ Crash
  \/ Upgrade
  \/ \E rd \in Readers, i \in 1..MaxRecs : Read(rd, i)
  \/ Restart
  \/ Done

Spec == Init /\ [][Next]_vars

------------------------------------------------------------------------------
(* Properties (MAP.md "Claim and sources") *)


TypeOK ==
  /\ bin \in {"old", "new"}
  /\ up \in BOOLEAN
  /\ nw \in 0..MaxRecs
  /\ nd \in 0..MaxRecs
  /\ crashes \in 0..MaxCrash
  /\ \A rd \in Readers : seen[rd] \subseteq 1..MaxRecs
  /\ \A rd \in Readers : bad[rd] \in BOOLEAN

\* C1: every reader rebuilds the exact redo image the writer was given
NoBadRcv == ~bad["rcv"]
NoBadHa == ~bad["ha"]
NoBadCdc == ~bad["cdc"]

\* C2b: a record the new binary does not split is stored as the old binary stores it
FormatUnchanged ==
  \A i \in Written :
    LET x == log[i] IN
      (x.w = "new" /\ ~Sp(x)) =>
        /\ Zipped(x) = Zipped(Old(x))
        /\ B30(x) = B30(Old(x))
        /\ Enc(x) = Enc(Old(x))
        /\ Tl(x) = <<0, 0>>

(* the probe of the body before the tail, on the true offsets (round 5, c862e3677d code comment:
   "The probes lie where both records hold the words, at the same offsets and at the same
   distances from the start of the body"): pr = the probes were taken, so / sb = the probes that
   find the same offsets / the same distances from the body, rest = the end of the body before
   the tail *)
\* @type: ($img, $img) => {pr: Bool, so: Int, sb: Int, rest: Int};
ProbeCmp(u, r) ==
  LET uo == TrueOff(u)
      ro == TrueOff(r)
      s == EqBack(u, r, Min(u.n - uo, r.n - ro))
      rest == r.n - s
      bs == Max(uo, ro)
      ub == ro + (u.n - uo)
      un == u.n
      pu == Min(un, ub)
      pe == Min(rest, pu)
      P(k) == bs + ((pe - bs - 1) * k) \div (PCount + 1)
      pr == uo # ro /\ pe - bs >= PMin
  IN [pr |-> pr,
      so |-> IF pr THEN Cardinality({k \in 1..PCount : LET i == P(k) + 1 IN Rd(u, i) = Rd(r, i)}) ELSE 0,
      sb |-> IF pr THEN Cardinality({k \in 1..PCount : LET i == P(k) + 1
                                                        j == uo + (P(k) - ro) + 1 IN Rd(u, j) = Rd(r, i)}) ELSE 0,
      rest |-> rest]

(* the probes do not favour the distances from the body (round 5: "when the probes do not find
   more words at the same distances from the start of the body than at the same offsets") *)
\* @type: ($img, $img) => Bool;
ProbeNotBody(u, r) == LET c == ProbeCmp(u, r) IN c.pr /\ c.so >= c.sb

(* an eligible update (the PR text and the round 4 commit message, on the true offsets):
   RVHF_UPDATE or RVHF_UPDATE_NOTIFY_VACUUM, both images home records, not the same layout
   (header and record of the same lengths); when the headers have the same length, a tail longer
   than 16 bytes ("the split diff is taken only when the tail is longer than 16 bytes"); and not
   records of the same length whose body before the tail is at the same offsets ("Records of the
   same length whose body before the tail is at the same offsets keep log_diff") *)
\* @type: ($img, $img) => Bool;
PairEligible(u, r) ==
  LET uo == TrueOff(u)
      ro == TrueOff(r)
  IN /\ uo > 0 /\ ro > 0
     /\ ~(uo = ro /\ u.n = r.n)
     /\ (uo = ro => EqBack(u, r, Min(u.n - uo, r.n - ro)) > MinSuf)
     \* round 5: "log_diff is kept ... when the probes do not find more words at the same
     \* distances from the start of the body than at the same offsets while the records have the
     \* same length ... or the redo body before the tail is longer than the undo record"
     /\ ~(ProbeNotBody(u, r) /\ (u.n = r.n \/ ProbeCmp(u, r).rest > u.n))
\* @type: ($rec) => Bool;
Eligible(x) ==
  /\ x.rcv = "upd"
  /\ IF LitTables THEN LitRow(x).el ELSE PairEligible(x.u, x.r)

\* C2a: the new binary splits exactly the eligible updates
SplitIffEligible ==
  \A i \in Written :
    LET x == log[i] IN Sp(x) <=> (x.w = "new" /\ Eligible(x))

(* C2c: the middle is taken iff the records differ in length, the probe finds more words at the
   same offsets than at the same distances from the body, and the body before the tail fits in
   the undo (rest <= u.n), on the true offsets *)
\* @type: ($img, $img) => Bool;
MiddleCalc(u, r) ==
  LET c == ProbeCmp(u, r) IN u.n # r.n /\ c.pr /\ c.so > c.sb /\ c.rest <= u.n
\* @type: ($rec) => Bool;
MiddleSpec(x) == IF LitTables THEN LitRow(x).mid ELSE MiddleCalc(x.u, x.r)

(* the rows LitRow writes out are the computations, for each core pair, and LitDecOK is Decode's
   verdict on every record of a core pair (under the main cfg's Mutant "none") *)
LitOK ==
  \A p \in {P1, P4, P16} :
    /\ LET x == [w |-> "new", rcv |-> "upd", u |-> p.u, r |-> p.r, zip |-> TRUE, uzip |-> FALSE, huge |-> FALSE]
       IN /\ LitRow(x).sl = SplitLen(p.u, p.r)
          /\ LitRow(x).el = PairEligible(p.u, p.r)
          /\ LitRow(x).mid = MiddleCalc(p.u, p.r)
    /\ \A w \in {"old", "new"}, rcv \in Rcvs, zip \in BOOLEAN, uzip \in BOOLEAN, rd \in Readers, b \in {"old", "new"} :
         LET x == [w |-> w, rcv |-> rcv, u |-> p.u, r |-> p.r, zip |-> zip, uzip |-> uzip /\ zip, huge |-> FALSE]
         IN LitDecOK(rd, b, x) = (Decode(rd, b, x) = x.r)
(* C6 on every record the new binary writes (its pair is drawn from Pairs: the "all" pair set
   reaches every image of up to 6 units) *)
ProbesIn ==
  \A i \in Written :
    LET x == log[i] IN (x.w = "new" /\ x.rcv = "upd") => ProbesInside(x.u, x.r)

MiddleRule ==
  \A i \in Written :
    LET x == log[i] IN (Zipped(x) /\ Sp(x)) => ((Tl(x)[2] > 0) <=> MiddleSpec(x))

(* C3 (JIRA AC1): an eligible update of a body that keeps its length stores 0 for every body
   unit it did not change *)
Shrinks ==
  \A i \in Written :
    LET x == log[i]
        uo == TrueOff(x.u)
        ro == TrueOff(x.r)
    IN (x.w = "new" /\ Zipped(x) /\ Eligible(x) /\ x.u.n - uo = x.r.n - ro) =>
         \A j \in Pos : (j > ro /\ j <= x.r.n /\ x.r.b[j] = x.u.b[uo + (j - ro)]) => Enc(x).b[j] = 0

(* C5 (JIRA AC2): an update stores no more nonzero units than the old binary did *)
NoGrowth ==
  \A i \in Written :
    LET x == log[i] IN
      (x.w = "new" /\ Zipped(x)) => Stored(x) <= Stored(Old(x))

\* an old binary never reads a record of the new binary: the log only moves old -> new
NoDowngradeRead == bin = "old" => \A i \in Written : log[i].w = "old"

WfCounts == nd <= nw
WfSeen == \A rd \in Readers : seen[rd] \subseteq Dur
WfUpgrade == upgraded => bin = "new"
WfWriter == \A i \in Written : log[i].w = "old" \/ log[i].w = "new"
WfPairs == \A i \in Written : \E p \in Pairs : p.u = log[i].u /\ p.r = log[i].r
WfRcv == \A i \in Written : log[i].rcv \in Rcvs
WfHuge == \A i \in Written : (log[i].huge => HugeData /\ log[i].zip)
WfUzip == \A i \in Written : (log[i].uzip => log[i].zip)

IndInv ==
  /\ TypeOK
  /\ WfCounts
  /\ WfSeen
  /\ WfUpgrade
  /\ WfWriter
  /\ WfPairs
  /\ WfRcv
  /\ WfHuge
  /\ WfUzip
  /\ NoDowngradeRead
  /\ NoBadRcv
  /\ NoBadHa
  /\ NoBadCdc
  /\ SplitIffEligible
  /\ MiddleRule
  /\ FormatUnchanged
  /\ Shrinks

\* witnesses (expected violated)
NotSplitReadByAll ==
  ~\E i \in Dur : Sp(log[i]) /\ Zipped(log[i]) /\ i \in seen["rcv"] /\ i \in seen["ha"] /\ i \in seen["cdc"]
NotMixedRecovered ==
  ~(upgraded /\ \E i, j \in Dur : log[i].w = "old" /\ log[j].w = "new" /\ Sp(log[j]) /\ {i, j} \subseteq seen["rcv"])
NotOutOfOrder == ~ooo
NotCrashLost == ~lost
NotSmaller == ~\E i \in Written : Zipped(log[i]) /\ Stored(log[i]) < Stored(Old(log[i]))
NotMiddle == ~\E i \in Written : Zipped(log[i]) /\ Sp(log[i]) /\ Tl(log[i])[2] > 0
NotTailOnly == ~\E i \in Written : Zipped(log[i]) /\ Sp(log[i]) /\ Tl(log[i])[1] > 0 /\ Tl(log[i])[2] = 0
NotEqHdrSplit == ~\E i \in Written : Zipped(log[i]) /\ Sp(log[i]) /\ TrueOff(log[i].u) = TrueOff(log[i].r)
=============================================================================
