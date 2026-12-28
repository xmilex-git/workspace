---------------------------- MODULE RedoDiffBody ----------------------------
(* PR #8940 (CBRD-28349), head bd0b9feeb2: the redo data of a heap update is XORed
   with the undo data body to body (log_diff_recdes_body) when the two record headers
   differ in length and log_diff_can_align_recdes_body counts fewer 8-byte words left
   that way than by log_diff (round 1, 9f22d395f8, aligned on the header lengths alone:
   Mutant "always_body"), and the redo length carries LOG_DIFF_BODY_ALIGNED_LEN_FLAG; the
   readers (recovery redo, serial or parallel; HA applylogdb; CDC and flashback) pick
   the inverse by that flag.  The log is the state the writer and the readers share:
   records 1..nd are durable, nd+1..nw are in the prior list / log buffer and a crash
   drops them.  An image is a record type byte, a header whose first byte gives its
   length (the MVCC flags; real 8/16/24/32 bytes are 1..4 here) and a body.  One model
   byte stands for one 8-byte word of the image, the unit log_diff_count_words counts;
   which bytes of a word differ is below this model (MAP.md "Bounds and limits").
   MAP.md holds the claims, the refinement map and the mutants. *)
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
RedoDiffBodyTypeAliases == TRUE

MaxL == 8
Pos == 1..MaxL
Byte == 0..3
Readers == {"rcv", "ha", "cdc"}
HOME == 0
NEWHOME == 1

Min(a, b) == IF a < b THEN a ELSE b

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

\* log_diff_can_align_recdes_body
\* @type: ($img, $img) => Bool;
CanAlign(u, r) ==
  LET uo == BodyOff(u)
      ro == BodyOff(r)
  IN uo > 0 /\ ro > 0 /\ (uo # ro \/ Mutant = "no_hdr_len_check")

\* log_diff: redo[i] ^= undo[i] from the first byte, over the shorter length
\* @type: ($img, $img) => $img;
LogDiff(u, r) ==
  [n |-> r.n, b |-> [i \in Pos |-> IF i <= r.n /\ i <= u.n THEN Xor(r.b[i], u.b[i]) ELSE r.b[i]]]

(* log_diff_recdes_body: the record type and the header of the redo are left as they
   are; the bodies are XORed from their first bytes.  The same call makes and undoes it.
   On an image it cannot place it returns false and leaves the redo unchanged. *)
\* @type: ($img, $img) => $img;
BodyDiff(u, r) ==
  LET uo == BodyOff(u)
      ro == BodyOff(r)
      k == Min(u.n - uo, r.n - ro)
  IN IF uo <= 0 \/ ro <= 0 THEN r
     ELSE [n |-> r.n,
           b |-> [i \in Pos |->
                    IF i <= r.n /\ i > ro /\ i - ro <= k THEN Xor(r.b[i], u.b[uo + (i - ro)])
                    ELSE IF Mutant = "xor_header" /\ i <= ro /\ i <= u.n THEN Xor(r.b[i], u.b[i])
                    ELSE r.b[i]]]

\* nonzero units of an image
\* @type: ($img) => Int;
NZ(img) == Cardinality({i \in Pos : i <= img.n /\ img.b[i] # 0})

(* nonzero units of a stored redo img, where raw is the set of redo header units (type, flags,
   header) the encoding leaves un-XORed: those count whole whatever code the model gives them,
   because the first real word of a record holds the record type, the representation id and the
   MVCC flags and a header word is never zero (the code counts raw units as left "whatever they
   hold"); the model codes REC_HOME and the shortest header as 0 *)
\* @type: ($img, Set(Int)) => Int;
NZR(img, raw) == Cardinality({i \in Pos : i <= img.n /\ (img.b[i] # 0 \/ i \in raw)})
\* the redo header units a body-to-body XOR leaves raw: all of them
\* @type: ($img, $img) => Int;
NZH(r, img) == NZR(img, {i \in Pos : i <= BodyOff(r)})
\* the redo header units log_diff leaves raw: those past the end of the undo image
\* @type: ($img, $img, $img) => Int;
NZL(u, r, img) == NZR(img, {i \in Pos : u.n < i /\ i <= TrueOff(r)})

\* log_diff_count_words: the units j = 1..k where u from uo + j and r from ro + j differ
\* @type: ($img, Int, $img, Int, Int) => Int;
DiffCount(u, uo, r, ro, k) == Cardinality({j \in Pos : j <= k /\ u.b[uo + j] # r.b[ro + j]})

\* left_first_byte: log_diff leaves the differing units and every redo unit past the undo
\* @type: ($img, $img) => Int;
LeftFirst(u, r) == LET m == Min(u.n, r.n) IN DiffCount(u, 0, r, 0, m) + (r.n - m)

(* left_body: log_diff_recdes_body leaves the differing body units and every redo unit it
   does not XOR (type, header, the body past the undo body); Mutant "no_raw_count" leaves
   the type and the header out of the count *)
\* @type: ($img, $img) => Int;
LeftBody(u, r) ==
  LET uo == BodyOff(u)
      ro == BodyOff(r)
      k == Min(u.n - uo, r.n - ro)
  IN DiffCount(u, uo, r, ro, k) + (r.n - k) - (IF Mutant = "no_raw_count" THEN ro ELSE 0)

(* the PR text: body to body only if it leaves fewer units than log_diff, counted on the
   true offsets ("두 방식 각각에 대해 undo와 값이 다른 8바이트 단위의 수를 세고, 본문끼리
   맞춘 쪽이 더 적을 때만 ... 같으면 log_diff") *)
\* @type: ($img, $img) => Bool;
Prefer(u, r) ==
  LET uo == TrueOff(u)
      ro == TrueOff(r)
      k == Min(u.n - uo, r.n - ro)
      m == Min(u.n, r.n)
  IN DiffCount(u, uo, r, ro, k) + (r.n - k) < DiffCount(u, 0, r, 0, m) + (r.n - m)

------------------------------------------------------------------------------
(* The writer, prior_lsa_gen_undoredo_record_from_crumbs.  A record keeps its inputs;
   what the writer stored is a function of them and of the writer's binary. *)

\* is_diff_body_aligned
\* @type: ($rec) => Bool;
Al(x) ==
  /\ x.w = "new"
  /\ Mutant # "base_writer"
  /\ (x.rcv = "upd" \/ Mutant = "no_rcv_check")
  /\ CanAlign(x.u, x.r)
  /\ IF Mutant = "fix_min" THEN NZH(x.r, BodyDiff(x.u, x.r)) < NZL(x.u, x.r, LogDiff(x.u, x.r))
     ELSE IF Mutant = "always_body" THEN TRUE
     ELSE IF Mutant = "tie_body" THEN LeftBody(x.u, x.r) <= LeftFirst(x.u, x.r)
     ELSE LeftBody(x.u, x.r) < LeftFirst(x.u, x.r)

\* is_redo_zip: both lengths reach log_Zip_min_size_to_compress and LZ4 shrank the redo;
\* the new binary refuses a zipped length above LOG_ZIP_LEN_MAX
\* @type: ($rec) => Bool;
Zipped(x) == x.zip /\ (~x.huge \/ x.w = "old" \/ Mutant = "no_zip_len_max")

\* the redo bytes stored (before LZ4)
\* @type: ($rec) => $img;
Enc(x) == IF ~Zipped(x) THEN x.r ELSE IF Al(x) THEN BodyDiff(x.u, x.r) ELSE LogDiff(x.u, x.r)

\* the nonzero units the writer stores (before LZ4), raw header units of an aligned record whole
\* @type: ($rec) => Int;
Stored(x) == IF ~Zipped(x) THEN NZ(Enc(x)) ELSE IF Al(x) THEN NZH(x.r, Enc(x)) ELSE NZL(x.u, x.r, Enc(x))

\* bit 30 of the stored rlength: the flag, or part of a length of 2^30 bytes or more
\* @type: ($rec) => Bool;
B30(x) == IF Zipped(x) THEN Al(x) \/ x.huge ELSE x.huge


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

\* @type: (Str, Str, $rec) => $img;
Decode(rd, b, x) ==
  IF ~LenOK(rd, b, x) THEN NoImg
  ELSE IF ~Zipped(x) THEN x.r
  ELSE IF FlagRead(b, x) /\ ~Ignores(rd) THEN BodyDiff(UndoRead(rd, x), Enc(x))
  ELSE LogDiff(UndoRead(rd, x), Enc(x))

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
SmallPairs == {P1, P2, P3, P4, P5, P6, P7, P8, P9, P10, P11}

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
  ELSE IF PairSet = "core" THEN {P1, P4}
  ELSE IF PairSet = "canon" THEN CanonPairs
  ELSE SmallPairs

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
  /\ bad' = [bad EXCEPT ![rd] = bad[rd] \/ Decode(rd, bin, log[i]) # log[i].r]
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

\* C2b: a record the new binary does not align is stored as the old binary stores it
FormatUnchanged ==
  \A i \in Written :
    LET x == log[i] IN
      (x.w = "new" /\ ~Al(x)) =>
        /\ Zipped(x) = Zipped(Old(x))
        /\ B30(x) = B30(Old(x))
        /\ Enc(x) = Enc(Old(x))

\* an eligible update: home images whose headers differ in length (true offsets)
\* @type: ($rec) => Bool;
Eligible(x) ==
  /\ x.rcv = "upd"
  /\ TrueOff(x.u) > 0
  /\ TrueOff(x.r) > 0
  /\ TrueOff(x.u) # TrueOff(x.r)

(* C2a: the new binary aligns exactly the eligible updates (RVHF_UPDATE or
   RVHF_UPDATE_NOTIFY_VACUUM, both images home records, headers of different lengths)
   for which body to body leaves fewer units; a tie keeps log_diff *)
AlignedIffEligible ==
  \A i \in Written :
    LET x == log[i] IN Al(x) <=> (x.w = "new" /\ Eligible(x) /\ Prefer(x.u, x.r))

(* C3 (JIRA AC1): an eligible update of a body that keeps its length stores no more
   nonzero units than the body-to-body XOR, so the units it did not change are zero *)
Shrinks ==
  \A i \in Written :
    LET x == log[i] IN
      (x.w = "new" /\ Zipped(x) /\ Eligible(x) /\ x.u.n - TrueOff(x.u) = x.r.n - TrueOff(x.r)) =>
        Stored(x) <= NZH(x.r, BodyDiff(x.u, x.r))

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
  /\ AlignedIffEligible
  /\ FormatUnchanged
  /\ Shrinks

\* witnesses (expected violated)
NotAlignedReadByAll ==
  ~\E i \in Dur : Al(log[i]) /\ Zipped(log[i]) /\ i \in seen["rcv"] /\ i \in seen["ha"] /\ i \in seen["cdc"]
NotMixedRecovered ==
  ~(upgraded /\ \E i, j \in Dur : log[i].w = "old" /\ log[j].w = "new" /\ Al(log[j]) /\ {i, j} \subseteq seen["rcv"])
NotOutOfOrder == ~ooo
NotCrashLost == ~lost
NotSmaller == ~\E i \in Written : Zipped(log[i]) /\ Stored(log[i]) < Stored(Old(log[i]))
\* an eligible update the new binary writes by log_diff (the selector keeps develop's encoding)
NotEligibleLogDiff == ~\E i \in Written : log[i].w = "new" /\ Eligible(log[i]) /\ Zipped(log[i]) /\ ~Al(log[i])
=============================================================================
