---------------------------- MODULE RedoDiffBody ----------------------------
(* PR #8940 (CBRD-28349), head 2a4cf4117f (aa3126f3ab plus readers that take a refused diff for a
   corrupted log): log_diff takes the recovery index.  For a heap
   update (RVHF_UPDATE, RVHF_UPDATE_NOTIFY_VACUUM) whose undo image is a home record it
   leaves the record type and the header of the redo image as they are and XORs the
   bodies from their first bytes; when the redo image is not a home record it refuses
   and the writer logs the record without a diff.  Every other record is XORed from the
   first byte.  No flag is stored: the readers (recovery redo, serial or parallel; HA
   applylogdb; CDC and flashback) call the same log_diff with the record's recovery
   index and the undo image, and find the same offsets.  The log is the state the writer and the readers share:
   records 1..nd are durable, nd+1..nw are in the prior list / log buffer and a crash
   drops them.  An image is a record type byte, a header whose first byte gives its
   length (the MVCC flags; real 8/16/24/32 bytes are 1..4 here) and a body.  One model
   byte stands for one 8-byte word of the image, the unit log_diff_count_words counts;
   which bytes of a word differ is below this model (MAP.md "Bounds and limits").
   MAP.md holds the claims, the refinement map and the mutants. *)
EXTENDS Integers, FiniteSets, Sequences

CONSTANTS Mutant, PairSet, MaxRecs, MaxCrash
\* apalache-type: Mutant Str
\* apalache-type: PairSet Str
\* apalache-type: MaxRecs Int
\* apalache-type: MaxCrash Int

VARIABLES bin, up, nw, nd, log, crashes, seen, bad, upgraded, ooo, lost
\* apalache-type: bin Str
\* apalache-type: up Bool
\* apalache-type: nw Int
\* apalache-type: nd Int
\* apalache-type: log Int -> {w: Str, rcv: Str, u: {n: Int, b: Int -> Int}, r: {n: Int, b: Int -> Int}, zip: Bool, uzip: Bool}
\* apalache-type: crashes Int
\* apalache-type: seen Str -> Set(Int)
\* apalache-type: bad Str -> Bool
\* apalache-type: upgraded Bool
\* apalache-type: ooo Bool
\* apalache-type: lost Bool

vars == <<bin, up, nw, nd, log, crashes, seen, bad, upgraded, ooo, lost>>

\* @typeAlias: img = {n: Int, b: Int -> Int};
\* @typeAlias: rec = {w: Str, rcv: Str, u: $img, r: $img, zip: Bool, uzip: Bool};
RedoDiffBodyTypeAliases == TRUE

MaxL == 8
Pos == 1..MaxL
Byte == 0..3
Readers == {"rcv", "ha", "cdc"}
HOME == 1
NEWHOME == 2

Min(a, b) == IF a < b THEN a ELSE b

\* bytewise XOR of two 2-bit values, as a table (Apalache does not finish with % and \div here)
XorT == [a \in Byte |-> [b \in Byte |->
          IF a = b THEN 0 ELSE IF a = 0 THEN b ELSE IF b = 0 THEN a ELSE 6 - a - b]]
Xor(a, b) == XorT[a][b]

(* Pair literals name the record type 0 home, 1 newhome, 2 relocation, 3 bigone; Mk stores the
   code's value of it (REC_HOME 1, REC_NEWHOME 2, REC_RELOCATION 3, REC_ASSIGN_ADDRESS 0), so
   that a type byte XORed with an equal one reads 0, a type no reader takes for a home record,
   as REC_HOME ^ REC_HOME = 0 at runtime *)
\* @type: Seq(Int);
TyCode == <<1, 2, 3, 0>>
\* @type: (Seq(Int)) => $img;
Mk(s) == [n |-> Len(s), b |-> [i \in Pos |-> IF i > Len(s) THEN 0 ELSE IF i = 1 THEN TyCode[s[1] + 1] ELSE s[i]]]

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

\* log_diff without a body: redo[i] ^= undo[i] from the first byte, over the shorter length
\* @type: ($img, $img) => $img;
LogDiff(u, r) ==
  [n |-> r.n, b |-> [i \in Pos |-> IF i <= r.n /\ i <= u.n THEN Xor(r.b[i], u.b[i]) ELSE r.b[i]]]

(* log_diff with both body offsets: the record type and the header of the redo are left
   as they are; the bodies are XORed from their first bytes.  The same call makes and
   undoes it. *)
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
   hold"); the model codes the shortest header as 0 *)
\* @type: ($img, Set(Int)) => Int;
NZR(img, raw) == Cardinality({i \in Pos : i <= img.n /\ (img.b[i] # 0 \/ i \in raw)})
\* the redo header units a body-to-body XOR leaves raw: all of them
\* @type: ($img, $img) => Int;
NZH(r, img) == NZR(img, {i \in Pos : i <= BodyOff(r)})
\* the redo header units log_diff leaves raw: those past the end of the undo image
\* @type: ($img, $img, $img) => Int;
NZL(u, r, img) == NZR(img, {i \in Pos : u.n < i /\ i <= TrueOff(r)})

------------------------------------------------------------------------------
(* log_diff (rcvindex, undo, redo): one function for the writer and the readers.
   rc is "upd" for RVHF_UPDATE / RVHF_UPDATE_NOTIFY_VACUUM, "other" for every other
   recovery index (RV_NOT_DEFINED included). *)

\* the heap-update branch is taken: the recovery index and the undo image decide
\* @type: (Str, $img) => Bool;
HomeUpd(rc, u) == rc = "upd" /\ BodyOff(u) > 0

\* the return value: false when the undo is a home record and the redo is not
\* @type: (Str, $img, $img) => Bool;
DiffOK(rc, u, r) == HomeUpd(rc, u) => (BodyOff(r) > 0 \/ Mutant = "no_refuse")

\* the redo buffer after the call
\* @type: (Str, $img, $img) => $img;
DiffImg(rc, u, r) ==
  IF HomeUpd(rc, u)
    THEN IF BodyOff(r) > 0 THEN BodyDiff(u, r)
         ELSE IF Mutant = "no_refuse" THEN LogDiff(u, r) ELSE r
    ELSE LogDiff(u, r)

------------------------------------------------------------------------------
(* The writer, prior_lsa_gen_undoredo_record_from_crumbs.  A record keeps its inputs;
   what the writer stored is a function of them and of the writer's binary.  x.zip is
   is_redo_zip: both lengths reach log_Zip_min_size_to_compress and LZ4 shrank the redo
   bytes it was given. *)

\* the recovery index the writer passes to log_diff
\* @type: ($rec) => Str;
WR(x) == IF Mutant = "no_rcv_check" THEN "upd" ELSE x.rcv

\* is_diffed
\* @type: ($rec) => Bool;
Diffed(x) == IF x.w = "old" \/ Mutant = "base_writer" THEN TRUE ELSE DiffOK(WR(x), x.u, x.r)

\* the record type is a diff undoredo: is_redo_zip && is_diffed
\* @type: ($rec) => Bool;
IsDiff(x) == x.zip /\ (Diffed(x) \/ Mutant = "no_diffed_guard")

\* the writer XORed the bodies
\* @type: ($rec) => Bool;
Al(x) == x.w = "new" /\ Mutant # "base_writer" /\ HomeUpd(WR(x), x.u) /\ BodyOff(x.r) > 0

\* the redo bytes stored (before LZ4); an unzipped redo is copied from the crumbs
\* @type: ($rec) => $img;
Enc(x) ==
  IF ~x.zip THEN x.r
  ELSE IF x.w = "old" \/ Mutant = "base_writer" THEN LogDiff(x.u, x.r)
  ELSE DiffImg(WR(x), x.u, x.r)

\* the nonzero units the writer stores (before LZ4), raw header units of an aligned record whole
\* @type: ($rec) => Int;
Stored(x) ==
  IF ~IsDiff(x) THEN NZR(Enc(x), {i \in Pos : i <= TrueOff(x.r)})
  ELSE IF Al(x) THEN NZH(x.r, Enc(x)) ELSE NZL(x.u, x.r, Enc(x))

\* @type: ($rec) => $rec;
Old(x) == [w |-> "old", rcv |-> x.rcv, u |-> x.u, r |-> x.r, zip |-> x.zip, uzip |-> x.uzip]

------------------------------------------------------------------------------
(* The readers.  b is the binary of the reading process.  A reader calls log_diff only on
   a diff undoredo record. *)

\* @type: ($img) => $img;
Garble(u) == [n |-> u.n, b |-> [i \in Pos |-> Xor(u.b[i], 1)]]

\* la_get_zipped_data takes the unzipped undo when the undo was zipped
\* @type: (Str, $rec) => $img;
UndoRead(rd, x) == IF rd = "ha" /\ x.uzip /\ Mutant = "ha_undo_stale" THEN Garble(x.u) ELSE x.u

\* a reader that does not pass the record's recovery index (RV_NOT_DEFINED)
\* @type: (Str) => Bool;
NoRcv(rd) ==
  \/ rd = "rcv" /\ Mutant = "rcv_no_rcvindex"
  \/ rd = "ha" /\ Mutant = "ha_no_rcvindex"
  \/ rd = "cdc" /\ Mutant = "cdc_no_rcvindex"

\* the recovery index a reader passes
\* @type: (Str, $rec) => Str;
RR(rd, x) == IF NoRcv(rd) THEN "other" ELSE x.rcv

\* the reader XORed the bodies
\* @type: (Str, Str, $rec) => Bool;
RdAl(rd, b, x) == b = "new" /\ IsDiff(x) /\ HomeUpd(RR(rd, x), UndoRead(rd, x)) /\ BodyOff(Enc(x)) > 0

\* @type: (Str, Str, $rec) => $img;
Decode(rd, b, x) ==
  IF ~IsDiff(x) THEN Enc(x)
  ELSE DiffImg(RR(rd, x), UndoRead(rd, x), Enc(x))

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
P12 == Pr(Mk(<<0, 2, 1, 1, 0, 1>>), Mk(<<0, 2, 1>>))                  \* home -> an image shorter than its header
P13 == Pr(Mk(<<1, 2, 1, 0, 1, 1>>), Mk(<<3, 1>>))                     \* newhome -> another type (REC_BIGONE)
P14 == Pr(Mk(<<2, 0, 1, 1, 0, 1>>), Mk(<<0, 0, 1, 0, 0, 1>>))          \* a long non-home undo (no such heap update reaches log_diff at runtime)
SmallPairs == {P1, P2, P3, P4, P5, P6, P7, P8, P9, P10, P11, P12, P13, P14}

\* every image of up to 6 bytes: a type, a flag byte, header bytes, a body over {0, 1}
\* @type: Int => Set(Seq(Int));
Hdrs(f) == IF f = 0 THEN {<<>>} ELSE IF f = 1 THEN {<<0>>, <<1>>} ELSE {<<0, 1>>, <<1, 0>>}
\* @type: Set(Seq(Int));
Bodies == {<<>>, <<0>>, <<1>>, <<0, 1>>, <<1, 1>>, <<1, 0, 1>>, <<0, 1, 1>>}
AllImgs == {Mk(<<t, f>> \o bd) : t \in {0, 1, 2, 3}, f \in 0..2, bd \in Bodies}
           \cup UNION {{Mk(<<t, f>> \o h \o bd) : h \in Hdrs(f), bd \in Bodies} : t \in {0, 1}, f \in 1..2}

\* one canonical pair per class of (type, flag) of undo and redo, for trace validation
\* @type: (Int, Int) => $img;
Canon(t, f) == IF t = 2 THEN Mk(<<2, 3, 1>>) ELSE Mk(<<t, f>> \o (IF f = 0 THEN <<>> ELSE IF f = 1 THEN <<1>> ELSE IF f = 2 THEN <<1, 1>> ELSE <<1, 1, 1>>) \o <<1, 0>>)
CanonPairs == {Pr(Canon(tu, fu), Canon(tr, fr)) : tu \in {0, 1, 2}, fu \in 0..3, tr \in {0, 1, 2}, fr \in 0..3}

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
NoRec == [w |-> "new", rcv |-> "upd", u |-> NoImg, r |-> NoImg, zip |-> FALSE, uzip |-> FALSE]

Written == {i \in 1..MaxRecs : i <= nw}
Dur == {i \in 1..MaxRecs : i <= nd}

Init ==
  /\ bin = "new"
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
\* @type: (Str, {u: $img, r: $img}, Bool, Bool) => Bool;
Write(rcv, p, zip, uzip) ==
  /\ nw < MaxRecs
  /\ log' = [log EXCEPT ![nw + 1] = [w |-> bin, rcv |-> rcv, u |-> p.u, r |-> p.r, zip |-> zip, uzip |-> uzip]]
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
     /\ \E rcv \in Rcvs, p \in Pairs, zip \in BOOLEAN, uzip \in BOOLEAN : Write(rcv, p, zip, uzip /\ zip)
  \/ Flush
  \/ Crash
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

\* a heap update whose undo image is a home record (true offsets)
\* @type: ($rec) => Bool;
HeapHome(x) == x.rcv = "upd" /\ TrueOff(x.u) > 0

(* C2a: the new binary XORs body to body exactly the heap updates (RVHF_UPDATE or
   RVHF_UPDATE_NOTIFY_VACUUM) whose two images are home records *)
AlignedIffHomeUpdate ==
  \A i \in Written :
    LET x == log[i] IN Al(x) <=> (x.w = "new" /\ HeapHome(x) /\ TrueOff(x.r) > 0)

\* C2b: every other record is stored as the old binary stores it
FormatUnchanged ==
  \A i \in Written :
    LET x == log[i] IN
      (x.w = "new" /\ ~HeapHome(x)) => (IsDiff(x) = IsDiff(Old(x)) /\ Enc(x) = Enc(Old(x)))

(* C2c: a heap update from a home record to an image that is not one is refused: it is
   logged without a diff, its redo as given.  So in a diff record whose undo is a home
   record the redo is a home record too *)
RefusedIsRaw ==
  \A i \in Written :
    LET x == log[i] IN
      (x.w = "new" /\ HeapHome(x) /\ TrueOff(x.r) <= 0) => (~IsDiff(x) /\ Enc(x) = x.r)

(* C7: no reader of a diff record the build wrote meets a refusal of log_diff, so the readers'
   assert (false) and corrupted-log error paths that 2a4cf4117f adds are never taken on a log one
   build wrote *)
\* @type: (Str, $rec) => Bool;
ReaderRefuses(rd, x) == IsDiff(x) /\ ~DiffOK(RR(rd, x), UndoRead(rd, x), Enc(x))
NoReaderRefusal ==
  \A i \in Written, rd \in Readers : ~ReaderRefuses(rd, log[i])

\* an update whose header length changes: home images whose headers differ in length
\* @type: ($rec) => Bool;
Eligible(x) == HeapHome(x) /\ TrueOff(x.r) > 0 /\ TrueOff(x.u) # TrueOff(x.r)

(* C3 (JIRA AC1): an eligible update of a body that keeps its length stores no more
   nonzero units than the body-to-body XOR, so the units it did not change are zero *)
Shrinks ==
  \A i \in Written :
    LET x == log[i] IN
      (x.w = "new" /\ x.zip /\ Eligible(x) /\ x.u.n - TrueOff(x.u) = x.r.n - TrueOff(x.r)) =>
        Stored(x) <= NZH(x.r, BodyDiff(x.u, x.r))

(* C6 (JIRA AC2, first sentence): in an eligible update the header shift is gone: every
   body unit the update kept at the same distance from the body start is stored as zero *)
NoHeaderShift ==
  \A i \in Written :
    LET x == log[i]
        uo == TrueOff(x.u)
        ro == TrueOff(x.r)
        k == Min(x.u.n - uo, x.r.n - ro)
    IN (x.w = "new" /\ x.zip /\ Eligible(x)) =>
         \A j \in Pos : (j <= k /\ x.u.b[uo + j] = x.r.b[ro + j]) => Enc(x).b[ro + j] = 0

(* no claim (known limits, witnesses only): an update stores no more nonzero units than the
   old binary did.  The head breaks it where the front of the body shrinks by the header
   growth (P4, out of AC2 by its second sentence) and, by the raw header units, on an update
   that keeps the header length (P3, the PR's "+8 바이트") *)
NoGrowth ==
  \A i \in Written :
    LET x == log[i] IN (x.w = "new" /\ x.zip) => Stored(x) <= Stored(Old(x))
NoGrowthSameHeader ==
  \A i \in Written :
    LET x == log[i] IN
      (x.w = "new" /\ x.zip /\ HeapHome(x) /\ TrueOff(x.u) = TrueOff(x.r)) => Stored(x) <= Stored(Old(x))

\* one build writes and reads (CUBRID upgrades in lockstep; the change is not released)
OneBinary == bin = "new" /\ \A i \in 1..MaxRecs : log[i].w = "new"

WfCounts == nd <= nw
WfSeen == \A rd \in Readers : seen[rd] \subseteq Dur
WfWriter == \A i \in Written : log[i].w = "old" \/ log[i].w = "new"
WfPairs == \A i \in Written : \E p \in Pairs : p.u = log[i].u /\ p.r = log[i].r
WfRcv == \A i \in Written : log[i].rcv \in Rcvs
WfUzip == \A i \in Written : (log[i].uzip => log[i].zip)

IndInv ==
  /\ TypeOK
  /\ WfCounts
  /\ WfSeen
  /\ WfWriter
  /\ WfPairs
  /\ WfRcv
  /\ WfUzip
  /\ OneBinary
  /\ NoBadRcv
  /\ NoBadHa
  /\ NoBadCdc
  /\ AlignedIffHomeUpdate
  /\ FormatUnchanged
  /\ RefusedIsRaw
  /\ NoReaderRefusal
  /\ Shrinks
  /\ NoHeaderShift

\* witnesses (expected violated)
NotAlignedReadByAll ==
  ~\E i \in Dur : Al(log[i]) /\ log[i].zip /\ i \in seen["rcv"] /\ i \in seen["ha"] /\ i \in seen["cdc"]
NotSameHeaderAlignedRead ==
  ~\E i \in Dur : Al(log[i]) /\ log[i].zip /\ TrueOff(log[i].u) = TrueOff(log[i].r) /\ i \in seen["rcv"] /\ i \in seen["cdc"]
NotRefusedRead ==
  ~\E i \in Dur : log[i].zip /\ HeapHome(log[i]) /\ TrueOff(log[i].r) <= 0 /\ i \in seen["rcv"] /\ i \in seen["ha"]
NotOutOfOrder == ~ooo
NotCrashLost == ~lost
NotSmaller == ~\E i \in Written : log[i].zip /\ Stored(log[i]) < Stored(Old(log[i]))
=============================================================================
