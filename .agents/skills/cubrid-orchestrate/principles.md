# Decision principles

The principles behind the decisions the orchestrator settles itself and behind the user's answers, written so the
next question of the same kind is answered from the rules (SKILL.md "Answering a work session", P15). Each
principle: the rule, how to apply it, and the cases it came from. A principle the user wrote or corrected binds; one
the orchestrator settled stands until the user corrects it. A principle the user marked as provisional says so; it
is applied, and its provisional status is carried into what it decides.

## Who gets a new CBRD issue

- **Rule:** a clearly severe defect goes to `cubrid todo` (the CTO's triage queue). A defect whose severity the
  user cannot judge yet goes to the user, to be looked at later. Recommend by this; the assignee is still asked.
- **Cases (2026-12-07/08):** workspace #688 → CBRD-28695 (serial drops leave keys in `_db_serial`, checkdb
  -1180, recreate fails after a crash): `cubrid todo`. Workspace #691 (3+ HA nodes, a restarted applylogdb loses
  its applier-table slot, failover loses committed rows): the user. The user: "너무 좀 심한 오류인 경우엔
  cubrid-todo(CTO TRIAGE)로 넘기고, HA는 내가 이게 얼마나 심한건지 모르겠어서 일단 나로 올리고 나중에 보려고".
- **Rule, our team's work goes to shparkcubrid:** a CBRD that is our team's work is assigned to `shparkcubrid`
  before the two rules above are weighed. Our team's work means one of two things: an issue in the optimizer or the
  query executor, or a regression of an issue that one of our seven team members carried out. The seven, with their
  JIRA usernames and GitHub logins, are in the orchestrator's local auto-memory `team-members.md`; the user keeps the
  list off GitHub, so it is never written into this repository.
- **Case (2026-12-21):** two develop defects that #658's harnesses found were filed on the user's direct request
  (the 2026-12-14 bar below is unchanged; "이번 2건만"): JDBC REPEATABLE READ falls to the default isolation after
  a lost connection, and a partition-scan assert aborts the server. The user named shpark as assignee: "우리팀일이면
  shpark (우리팀 일이란, optimizer나 query executor 쪽의 이슈거나, 아니면 우리팀 7인 이 진행한 이슈에 대한
  회귀라면 우리팀 일이라고 판단)".
- **Rule, already filed by someone else:** when the duplicate search finds the defect already filed in another
  person's issue, the filing stops there: no new issue, no comment with our measurements, no fix PR. The session
  cleans up and closes. Recommend this.
- **Case (2026-12-21):** dev-rr-iso reproduced the JDBC REPEATABLE READ loss on develop and found it as APIS-1132
  "현상 1" (assignee hwanyseo, Confirmed). It asked to post its measurements and the trade-off of two fixes as a
  comment (recommended yes). The user: "댓글 없이 종료".
- **Rule, only a debug build with a test-only parameter shows it:** a defect that needs a debug build and a hidden
  parameter meant for QA is not filed, even when the user said to file it on an earlier, wider description: the
  premise changed, so the filing stops and the user is told what the measurement showed.
- **Case (2026-12-23, settled by the orchestrator):** "a server killed before vacuum took its first log block does not
  start again" (CBRD-27966) was to be filed when no duplicate existed. It fails only with `first_log_pageid` in a
  debug build; with the default start page 0 of 69 kills failed, and CBRD-28582 already tracks the flaky TC.
- **Rule, the existing fix leaves a shape unfixed:** when the other person's open fix PR, built and run, still fails a
  shape of the same cause, that shape and the smallest change that covers it go to their issue as one comment that
  proposes extending their PR; no second issue or PR is opened beside theirs. Recommend this.
- **Case (2026-12-21):** dev-pscan-assert found CBRD-29150 (sohee jung, PR #9333 draft) with the same cause; #9333
  fixed the NULL shapes and the partition assert but not `c0 IN (e, c0 + ?)` with an ENUM element. Offered: comment
  on CBRD-29150 (recommended), a separate CBRD and PR, or report only. The user chose the comment.

## A scope question on an optimizer cost issue is answered after seeing how Oracle handles it

- **Rule:** when the assignee of an optimizer issue I reported proposes to narrow its completion condition or split
  it because one cost setting cannot serve two workloads, the reply is not chosen at once: a session first analyzes
  how Oracle handles the same trade-off (observed plans and statistics on Oracle Free, public documents), compares
  what CUBRID has, and drafts the reply with a recommendation for the user to approve.
- **Case (2026-12-21):** CBRD-28459 (shpark, 4781849): re-miss price ×4 fixes TPC-H Q9 but slows JOB 19c, and Q3/Q7
  cold stay; he asked to adjust the completion condition or split the issue. Offered: split (recommended), adjust
  only, keep open. The user: "이거 오라클에서는 어떤지 분석하는 세션 열어서 답장 준비하자".
- **Rule, the reported symptom stays a completion condition:** when such an issue is split, the symptom I reported
  (here SF10 12G Q3/Q7 cold) goes into the new issue's completion condition, even when the analysis shows the new
  issue's first mechanism does not fix it; the new issue then has to cover that mechanism too. Recommend keeping it.
- **Case (2026-12-21):** the Oracle analysis (clustering factor) recommended splitting CBRD-28459 and leaving Q3/Q7
  12G cold out of the new issue until the clustering factor lands (recommended). The user posted the reply but chose
  "완료 조건에 남김".
- **Rule, the assignee's measured verdict ends it:** when the assignee, after testing the remaining directions on
  their own issue, judges with numbers that the reported symptom is not a plan problem and proposes dropping it from
  the AC, the proposal is accepted with a short agreeing comment; the rule above binds a split we propose, not the
  assignee's conclusion from their own experiments. Recommend accepting.
- **Case (2026-12-21):** CBRD-28459 (shpark, 4781891/4781894): read-ahead 64→256/1024 and a runtime-filter hash
  cost both rejected on JOB regressions; Q3/Q7 12G cold judged device cost (NL and hash both ~270MB/s); clustering
  factor moved to CBRD-27283. Recommended moving the item to CBRD-27283's AC (QAHome device); the user: "shpark 제안
  그대로 수락". Posted 4781896.

## CAS fold keeps develop's behavior

- **Rule:** in CAS fold work (map #618) admission, authentication, security and wire protocols stay as develop
  has them. Tightening one or adding a new mechanism is a separate decision outside the fold, even when an
  earlier locked line of a ticket said otherwise. A fold question of this kind is answered by measuring develop
  and matching it; the spec-change list of the final gate (#662) records only what the fold cannot keep.
- **Cases (2026-12-08):** #682 Q1, remote admission: develop's address trust kept, replacing the ticket's locked
  "로그인은 비밀번호 검사". #682 Q3: the password travels in the driver protocol as is (plaintext without SSL), no
  new challenge proof. Asked for the principle, the user chose "fold는 develop 동작 그대로".
- **Rule, operator interfaces:** what an operator ran on develop to see or control the CASes (`cubrid broker
  status`, its `-f` lines, its column names and status strings) keeps working in the fold under the same command
  and the same output shape, now over the server's sessions. A new utility or new query columns that would show the
  same thing under another name are not offered; a column that loses its meaning keeps its place in the format.
- **Case (2026-12-10):** #679 I11. Offered a new `cubrid sessionlist` shaped like `broker status -f` and five new
  `SHOW SESSION STATUS` columns (status, running SQL, three times). The user: "broker status로 볼수있게 해줌안돼?",
  "그거 broker status로 볼수잇게해줘".
  Then, on `SHOW SESSION STATUS` itself (a fold-only statement from B2, absent on develop): "show session status도
  없는거 추가하는거아냐? 안하면안됨?" — it is removed; a fold-only view of what develop showed elsewhere is not kept.
  Then #677's per-session `broker_changer <broker> <DB>:<session id>` (chosen 12-09) became develop's
  `broker_changer <broker> <N> SQL_LOG <mode>` once N (the SQL log file number = the ID column) named one session;
  the `<DB>:` prefix kept as an extra form was dropped: "develop 문법만둬".
- **Rule, when the fold cannot keep a develop behavior yet:** if keeping it needs a new design, the current
  ticket closes that path with the fold's existing "not supported" message. A new ticket that restores develop's
  behavior blocks #662 and gets its own grilling. Neither of these is taken instead: an earlier accepted spec
  change that would now expose more than develop did, or a narrower stopgap such as DBA-only. Recommend this.
- **Case (2026-12-08):** #682 after U2. U2's server opens the data files of `loaddb` and `unloaddb` (ADR 0083
  decision 23). With remote admission by password from any address (decision 43), that would let a remote
  non-DBA read and write any path on the server host. The user chose "새 티켓으로 분리": #682 refuses remote
  `loaddb`/`unloaddb`, and a new ticket carries the tool-side files over the connection. Rejected: DBA-only
  remote within #682 (a spec-change line), and file transfer within #682 (re-grilling).
- **Rule, output on a failure path:** a line develop prints when a utility fails (a summary such as loaddb's
  `Total N object(s) inserted, N object(s) failed.`) is kept, with a count the tool really holds; the fold's
  internal reason for losing it (the server ran the work, the request was abandoned) does not make it a
  spec-change line. A repetition that only echoes develop's internals (the same error once per failed request)
  need not be copied. Recommend printing the line.
- **Case (2026-12-09):** #693, a remote `loaddb` stopped (SIGSTOP) and `killtran`ed: develop prints the total line
  and "Server no longer responding." three times, the fold only the message once; both exit 3. Recommended to
  accept it as a #662 spec-change line; the user: "줄 출력하게 ㄱㄱ".
- **Rule, a session cut by force:** when an operator cut a client's session by force (`killtran`, a dropped
  connection) while the server lives, the error text, error code and exit code the client shows next match
  develop only when the fix is cheap: inside the client's own error path, with a signal it already has. When it
  needs a server change, a new protocol message or a new probe, it is not fixed and becomes a #662 spec-change line
  (no data effect). A summary line the tool holds is still printed (the rule above). Other failure-path output
  keeps develop's.
- **Case (2026-12-20):** #750 D, a thin csql `killtran -f`ed mid-script: develop prints -224 on the next statement
  and goes on (rc 0), the fold -111 twice and "Exiting ..." (rc 1). Sent as a fix; the user: "이거 이렇게
  안고쳐도되긴하는데, 작업량 많으면 관둬", and asked for its reach: "세션이 강제로 끊긴 경우만".
- **Rule, a wait develop spread over its CASes:** when matching develop's unbounded wait would make one stalled
  server hold a broker thread that every new connection of that broker shares, the fold bounds the wait by
  `connection_timeout` (`-1` keeps it unbounded) and records the difference as a #662 spec-change line; a
  per-connection wait that keeps develop's behavior is not built for it. Recommend this.
- **Case (2026-12-09):** #696, broker HANDOFF_ACK wait. A server stopped longer than `connection_timeout` and woken
  before the driver's connectTimeout: develop's already-attached CAS connects, the fold's broker has dropped the
  channel and the driver gets a closed connection. Offered (A) keep the bounded wait (an unbounded one blocks the
  broker's dispatch thread for all new connections), (B) unbounded HANDOFF wait. The user: "A로".

## Parallel fold lanes: selective unit gate per commit, full suite at ticket end
- **Rule:** in parallel CAS fold lanes (map #618), each commit runs `just unit-select <base>` alone — the tool and the
  CMake labels pick the items from the diff (build graph and labels for test files, coverage for engine functions, one
  item per label for a boot-path function; cubrid-unit-test `SELECT.md`) — and the ticket's last commit runs the whole
  fold unit suite once; the shell chain and CTP run only at the #662 final gate, and ctest port-slot `RESOURCE_LOCK`
  replaces `gate.lock`.
- **Case (2026-12-10, #697 / #698):** the earlier serialized `gate.lock` shell chain took 1.5–2 h per rebase (5,314 s);
  after #697 landed the fold harness as GoogleTest items (`unit_tests/fold/`), the fold unit suite (172 items) runs
  in minutes, `tla_paths` (62 items) in 7.8 s, and `unit-select` in 1.5–2.7 s with 0 misses over 3 reverted OOS fixes.

## Measure locally first, perf servers later

- **Rule:** work never waits for the perf servers' hours (13:00–22:00 KST). A question that needs a number gets
  one now on this host: `instructions:u` for serial work, a local YCSB or benchmark run with the host load
  recorded for concurrent work, and the report says it is this host's number. The perf-server measurement is
  done later and does not hold a ticket's other steps; a ticket whose verdict is a performance number stays
  open for it with that one item. No landing or merge readiness waits for the perf servers, a change whose only
  purpose is performance included: when this host's measurement shows no regression outside its noise, the
  change lands on the fork or goes to 머지 준비 완료 (the merge still takes the user's yes); the perf-server run
  follows as confirmation, and a regression it finds is fixed inside the same ticket or PR.
- **Cases (2026-12-08):** "성능은 나중에 재고 다음티켓 진행해" (#668 U2), "684 그거 로컬기준으로 재서 성공했는지 봐"
  (#684), "일단 instruction 기준으로 분석하던가" (CBRD-28345 JOB 10c/19d). Asked for the principle, the user chose
  "로컬로 먼저, 서버는 나중".
- **Case (2026-12-08):** #684 class-lock fastpath, local YCSB C +2.0% median inside 4.3% noise (fastpath used,
  class-lock share 3.1% → 0.87%): "성능 서버 결과를 보고 정한다" (superseded 2026-12-17, below).
- **Case (2026-12-17):** #727's YCSB C p99 split was held overnight for the 13:00 window. The user: "성능 서버 말고
  이 환경에서는 측정못하나? 일 미루려는것처럼 보이네". A p99 or a cause split is also measured here first
  (SKILL.md P50).
- **Case (2026-12-17):** the local split showed no build raising p99 outside the range (node p99 +20% unexplained,
  its tail not reproduced here), and the orchestrator held the landing for the 13:00 node run. The user: "13시까지
  기다리지말고 착지하자". Asked for the principle among fold-only / everything / this case only, the user chose
  "전부 안 기다림".
- **Wider (2026-12-22, PR 9330 final A/B):** a repeated measurement on this host is the final number, not a stand-in
  for one: no perf-server confirmation is owed after it, and a high host load is no reason to put it off. The builds
  alternate, the rounds are enough for the difference to stand clear of the spread (three at least, more under
  load), and the report gives the median, the spread and the load. perf-node0/1 were unreachable that day; the user:
  "성능서버말고 이 환경 반복측정해. 어차피 shell perf도 부하빡센데서 도니까."

## Concurrency over a few percent of performance

- **Rule:** an optimization that holds a page (or another shared resource) longer, so that another session's DML
  waits or a wait cycle becomes possible, is given up for the few percent it gains. The fix that removes the
  hold is taken even when another fix would also break the cycle and keep the gain; the gain is looked for again
  by a way that holds nothing. Recommend by this.
- **Case (2026-12-08):** CBRD-28689, a LIMIT-stopped hash join worker holding a heap page deadlocks with an
  UPDATE. Offered (b) release at the wave barrier (keeps CBRD-28627's keep, JOB 3a/3b/3c −4~7%), (a) revert the
  keep, (c) both. The user chose (c). Asked for the principle: "동시성 > 몇 % 성능".
- **Case (2026-12-08, later):** measured per item, CBRD-28627's JOB gain came 100% from the parallel-worker
  decision and the #4812 waits 100% from the serial one. Offered D (revert only the serial decision, keep the whole
  JOB gain, workers still hold within one OID batch) against A (revert all). The user chose A, although A does not
  make workers hold nothing either (their inner heap scan already holds across rows). A narrow residual hold does
  not buy back a few percent.
- **Scope (user 2026-12-10):** the rule is about a page held across rows by a random heap fetch (an index
  lookup's OID). A heap scan and a bitmap heap scan read one page's rows in order and are expected to hold that
  page (fixed or cached scan); that hold is develop's own design and is left as it is, and a place that reads such
  a scan row by row with a fix per row is the anomaly to look for. Case: CBRD-28689 per-path table (rows 6–9:
  fixed heap scan serial/worker, bitmap heap scan serial/worker) — the user: "손대지 않음", and "index scan
  lookup에서 페이지 놓는건 이해가 가는데, 그냥 heap scan이나 bitmap heap scan에서 fixed/cached scan 안하는건
  이해가 안가거든? 이걸 안지키는(그게 해시빌드건 뭐건) 곳이 있는지 조사해와봐".
  The survey's answers (same day): index-lookup heap fetches keep releasing per row and their JOB regression
  (19d, 10c, 3a/3b/3c) is accepted — "C: 아무것도 안 함" over a no-hold page copy; a bitmap heap step that fixes
  per row gets a cached (page-copy) path like CBRD-27041 — "예, 새 CBRD 이슈로"; the UPDATE/DELETE target heap
  scan that fixes per row since 2014 is left — "손대지 않음".

- **Rule, when the fold succeeds where develop failed:** a difference that comes from the fold's structure, where a
  case that failed on develop now works and nothing that worked stops working, is kept and recorded as one
  spec-change line of #662; no dependency is added only to reproduce develop's failure. Before recommending this,
  measure that the bypassed part carried nothing else (queuing, admission, limits) that the fold loses.
  Recommend keeping it.
- **Case (2026-12-09):** #695 Q1, `cub_master` stopped (SIGSTOP), local `csql -u dba` / `cubrid lockdb`: develop
  fails after 5.0 s (rc 1), the fold connects at once because its local connection goes to the server's unix
  socket. The user first asked "master를 안거쳐서 혹시 큐잉이안되나..?"; a burst of 200 and 500 local csql
  (with and without a 2 s server stop) gave 0 failures on both. Then: "추천대로 ㄱ".

## A design question too unclear to call: the easiest to build, provisional

- **Rule:** when a design trade-off is too unclear for the user to judge, the option easiest to implement is
  taken as provisional, recorded with "잠정: 구현 뒤 담당자와 협의", and the owner of that area is consulted after
  the implementation. Recommend that option when the rules give no answer and the trade-off has no measurable
  side; do not record its rationale as a firm principle.
- **Cases (2026-12-08):** #669 U3 Q2, a receiver/applier thread that ignores a stop for 60 s: the user rejected
  "it lingers until the server stops" and kept "cub_master SIGKILLs the server" after seeing its cost. Asked for
  the principle: "그 부분은 너무 애매해서 일단 구현하기 쉬운쪽으로 가고 나중에 담당자랑 협의하려고".

## Costs that follow from a locked decision are accepted

- **Rule:** a consequence that follows mechanically from a decision the user already locked is accepted; the
  question is still brought up once with "예" recommended, and the cost goes into the ticket's accepted costs.
- **Cases (2026-12-08):** #669 U3 Q1 (no log receiving while the slave server is down, from "the receiver is a
  server thread") and Q3 (`ha_apply_max_mem_size` measures the applier session's memory): both yes.

## An unmet expectation is fixed where it was found

- **Rule:** when the user's expectation of a change is not met (it should be faster, it should reach the
  target), the fix goes into the same ticket or PR, not a follow-up issue. The exception is a fix that greatly
  enlarges the author's burden and the review's scope: that part becomes its own issue with an assignee.
- **Cases:** #668 U2 (2026-12-07): "직접 읽으면 더 빨라져야 하는 거 아냐?" → session-thread extraction inside U2.
  PR 8906 (2026-12-07): "후속이슈가 아니라 여기서 해결하게 리뷰달아"; then the sort-output pipelining, which
  would greatly enlarge the PR, went to CBRD-28697 (cubrid-dev4).
- **Case (2026-12-08):** PR 7799 (CBRD-27187, another author's PR, already approved by us). Its author proposed
  closing it unmerged. Measurement found shapes where join GROUP BY skip without LIMIT is 1.2–2.3× faster, but the
  PR cannot pick them (cost) and gives wrong group counts under parallel skip joins. The user chose "닫지 말고 이
  PR에서 고치자" over closing it or a follow-up issue, even though the fix spans the executor and the cost model.

- **Case (2026-12-09):** #685 (fold sessions hold the request pool's concurrency slot). The cap worked and p99 fell
  below develop, but fold throughput dropped 28% (YCSB C 57K → 41K ops/s, 100 clients over 48 slots) because every
  request slept for a slot and was woken (voluntary context switches 7K → 249K per second). Offered (A) push and
  record the cost, leaving it to the thread-reuse ticket #672, (B) cut the wake cost in this ticket, (C) defer.
  The orchestrator recommended (A); the user: "이거 개선해야지. 왜 이러는데?" → (B). A measured cost the change
  itself adds is this rule's case even when the result still beats develop: recommend fixing it in the ticket,
  and report the cause broken down, not only its total.
- **Rule, throughput against tail latency in the fold:** when a fold change trades the two, getting throughput back
  to the level before the change comes first; p99 at or below develop is not a gate on its own. Recommend the
  option with the higher throughput, and record its p99 next to develop's and the pre-change value.
- **Case (2026-12-09):** #685 after (B). Measured on perf-node1 (100 clients, 48 slots): (A) 2000 µs pre-wait C
  49.3–49.6K, p99 16.5–17.9 ms (≤ develop 18 ms); (B) wake-and-retry C 53.2–54.0K, p99 33–35 ms (pre-slot 57–58.5K,
  41–56 ms). The orchestrator relayed (A) as recommended; the user: "685 - B로 진행", and asked for the principle,
  "폴드에서는 처리량을 slot 도입 전 수준으로 되돌리는 것이 p99를 develop 이하로 맞추는 것보다 우선이다".
- **How far "back to the level before" goes:** the rule asks to remove the cost of how the change works (a
  handoff, a wake, a context switch), not the cost of the limit the change exists to impose. A gap that measurements
  trace to that limit itself (the cap, shown by lifting it) is accepted as it is, and changing the limit is not this
  ticket's work.
- **Case (2026-12-09):** #685 final build on perf-node0: C 55.4K (92 % of pre-slot 60.0K, p99 34–36 ms), A 33.2K (84 %
  of 39.7K); with the cap lifted to 100, A was 37.0–37.6K, so the A gap is cap 48 itself. The orchestrator
  recommended landing as is; the user: "추천: 이대로 착지."

## A TC workaround travels with the engine behavior it works around

- **Rule:** when TCs were changed to work around an engine behavior (an open or merged TC PR), a later engine
  change that touches that behavior revises those TCs in its own work: each candidate fix states what happens to
  them, and its TC PR carries the revision. They are never left to break again or to keep a workaround the
  engine no longer needs.
- **Case (2026-12-08):** cubrid-testcases#4812 wrapped `sleep()` of 12 isolation TCs in a correlated subquery,
  because CBRD-28627 holds the heap page while a row sleeps. CBRD-28689 (a LIMIT worker holds that page) was
  opened the same day. The user: "28689에서 뭔가 바꿀거라면, #4812 여기서 바꾼것들도 같이 바꿔야해."

## A measurement that cannot show its effect is not required

- **Rule:** an acceptance criterion asking for a measurement whose expected effect is inside the measurement's
  noise is dropped by a ticket-body edit with the reason, not run.
- **Case (2026-12-07):** #683, the per-item cumulative-build YCSB table: five items together were C +5.2% /
  A +3.6%, one item within two runs' noise → dropped.

## A claim that my change made something slower is checked

- **Rule:** a report on my issue that names a slowdown of my change and asks for a check is checked on the code
  and the traces and answered on the issue, even when no code change follows (cubrid-orchestrate P8).
- **Case (2026-12-08):** Junseok Lee's JOB report on CBRD-28345 (10c, 19d): "확인은 해야해. 실제 코드수정까지
  이어지진 않더라도."
- **Case (2026-12-08):** zionyun reported on CBRD-28627 that 7 isolation TCs fail since 87306c1 and asked
  whether the TC fix matches the intent. The answer was posted with the two-build wait measurements and the 5
  more TCs that break the same way. It also corrected our own design.md 2절, which was wrong for single-table
  click counters, in the comment itself; the attachment of the Resolved issue stayed. The user chose
  "초안대로 게시".

## A new cause goes to the issue that owns the symptom

- **Rule:** a newly found cause of a symptom an open issue already covers goes to that issue as a comment
  addressed to its owner, not into a new issue. An issue whose premise a measurement contradicts is not filed.
- **Cases (2026-12-07/08):** the histogram FK NDV overestimate behind the SF100 NL plans → a comment on
  CBRD-28459 for shpark ("아니 이슈에 댓글 ㄱ"). The "read-ahead has no effect" split issue → not filed after the
  on/off measurement showed hints halve the cold time.

- **A locked design line that breaks a develop configuration is re-asked with the measurement:** when a session's
  develop measurement shows that a locked ADR line would turn a configuration that works on develop into refused
  connections, the line is brought back to the user with the measured example before code is written on it.
- **Case (2026-12-14):** #672 I4, ADR 0084 decision 1 ("양보하고 쉬는 세션도 max_clients 자리를 쥔다"): two AUTO
  brokers with MAX_NUM_APPL_SERVER=4, max_clients=10 and pools of 8×2 attach all 16 on develop; the locked line
  would refuse from the 11th (-669). The user chose "보관 세션은 자리 안 쥠" (develop's counting).

- **Old drivers are out of scope:** "keeps develop's behavior" is measured with the drivers of the same release.
  A driver of an earlier release connecting to a fold server is not supported: no compatibility code is written
  for it, however small, and #662 says so in one line. Recommend dropping old-driver handling.
- **Case (2026-12-14):** #674 I7, an old JDBC over SSL reached a second database on develop, which the fold cannot
  do without the broker terminating TLS. The user: "옛드라이버로 새 버전서버에 접속할일은 없다고 생각하고 진행. 너무
  큰 변경이라 호환안됨." Asked whether that meant only large changes, the user chose "옛 드라이버 호환 전부 안 함";
  #725 (a different error code for pre-9.1 drivers, a small fix) was closed as not planned.

- **How "develop's behavior" is measured for a permission:** the whole develop path a request took counts: the
  tool's own login (`util_restart_as_dba` and the user `db_restart_ex` gets), the client-side checks, and the server's
  request table. The fold moved the tool into the server, so a check develop made on the client side has to be made
  in the fold as well. Matching the server-side table alone is not matching develop.
- **Case (2026-12-13):** #705 RemoteAdmit. The orchestrator answered "match develop's CHECK_AUTHORIZATION table" and
  the blanket DBA check of `cas_csql.cpp` was removed (adfa6bdae9). The independent review (fold-review, #712, B-1)
  then showed that develop's tools log in as DBA (`util_restart_as_dba`; loaddb and unloaddb are the exceptions).
  ws-712 reproduced it: a remote `public` raw client got the TDE master keys in plain text and changed the key file
  through `util:tde`, and also ran cleanfiledb, plandump, acldb, tranlist and flashback. The user: "저거 다 고쳐".

## A spec question in another author's PR goes to that author

- **Rule:** when another author's PR changes a behavior and whether the new behavior is the right spec is
  unclear, it is not Blocking: the review event stays, and a reply asks the author to reconsider the spec. Only a
  clearly wrong spec is Blocking.
- **Rule:** a pre-existing develop behavior found in the very area the PR changes (here, comparing a constant
  with a column of another type) is raised in that PR's review, asking its author to decide the spec, instead of
  a new CBRD issue. A pre-existing defect outside that area stays out of the review.
- **Case (2026-12-08):** PR 8855 (CBRD-28449) r4. Binds now overflow like literals (`i = ? and i * i > 0`, 2e9:
  develop 1 row with setBigDecimal/setDouble/setString, PR overflow error): the user, "이건 애매한데", chose to
  keep the r3 Approve and ask the author to reconsider whether it is the right spec. The develop defect
  `i = '1.5'` / setString("1.5") returning the row `i = 2` went into the same reply as a spec decision for the
  author, not a new issue. Asked for the principles, the user chose "같은 영역 스펙은 PR 저자에게" and wrote the
  first rule down as a principle.

## A shorthand form answers as the form it is defined by

- **Rule:** a SQL shorthand (NATURAL JOIN, USING, and the like) gives the same result, and the same semantic
  error, as the explicit form it is defined by. A develop result that differs from the explicit form, or that
  changes with the plan, has nothing to keep: the fix aligns the shorthand, and a statement that develop ran
  but the explicit form already rejects becomes that same error.
- **Case (2026-12-08):** CBRD-28680 (regression from CBRD-28345: NATURAL JOIN's generated column references had
  no data_type, so the streaming hash join read NUMERIC keys as NUMERIC(40,0)). Giving them the bound type also
  gives them their collation. Q1, `utf8_en_ci` natural join `utf8_bin`: develop 1 row, ON join and fix 2 rows.
  Q1b, `utf8_en_ci` natural join `utf8_ko_cs`: develop 2 rows (NL) or 1 row (hash), ON join and fix the error
  `'=' requires arguments with compatible collations`. The user: "Q1Q2 추천대로"; Q1b was taken as following
  from Q1.

## An incremental review waits for the author's whole round

- **Rule:** when the author of a PR I review reports some fixes and names more commits still to come in the same
  PR, without re-requesting my review, no review session is opened: the round starts when the author re-requests
  or says the remaining items are up. Recommend waiting.
- **Case (2026-12-08):** PR 8906 (CBRD-28360) comment 7515087828: fixes in e36fa3fd22, and "이 PR에서 이어서 올릴
  것" (loser tree + offset-value code, fixed-length keys, window rebuild, 3-column window). The user: "전부추천대로".

## A handover between other people on my issue needs nothing from me

- **Rule:** on my issue, a triager's comment proposing to hand it to another owner and asking that owner to
  confirm needs no action from me: nothing is posted or changed, and the assignee change, when it comes, arrives
  through the notifier. Recommend waiting.
- **Case (2026-12-08):** CBRD-28704, shpark (asked by the user to triage) → "[~mhoh] 2팀에서 수정중인 applylogdb등과
  관련이 있어보여 이관하는 것이 좋아보입니다." The user: "전부추천대로".

## The manual is not ours to write or to promise

- **Rule:** this team does not write the manual. A reply never promises manual content, a manual task is never
  kept as pending work or brought to the user as an open question, and a promise already posted is not tracked as
  owed. (My reading: the posted comment itself is left as it is unless the user asks to correct it.)
- **Case (2026-12-09):** CBRD-28133, reply 4780397 (12-05) said sections A~H would go into the manual; the
  orchestrator listed it as an open item. The user: "28133 매뉴얼은 우리가 안써. 약속할 필요없고".

## A new test form is adopted everywhere in one pass

- **Rule:** when the user adopts a new form of verification (a test framework, a way of deriving tests), the ticket
  that adopts it converts every existing harness and spec of the work it serves in the same pass, one format for
  all, and the skills that produce such checks are changed to produce the new form from then on. A pilot followed
  by a later conversion ticket is not offered, and the conversion does not wait for the skill or for a pilot: the
  sessions that convert and the session that writes the skill (and fixes the method on a first target) run at the
  same time, read each other's worktrees, and settle a format split by a 확인 요청.
- **How to apply:** the conversion ticket lists every harness script and every spec it covers in its mapping
  table; anything not converted carries its reason there (a perf measurement, a JDBC-only driver behavior).
- **Case (2026-12-10):** after the unit-test ban was lifted, the orchestrator proposed a separate later ticket for
  deriving GoogleTests from TLA+ specs, with `CBRD-27430-reqend` as a pilot. The user: "아니 이번에 전부
  형식통일해서 하네스 전부 googletest로 옮기면서 tla 스펙도 같이 unit test화하고 tla 만들면 unittest도
  추가하게 스킬도 고쳐." → #697 (all fold harnesses + 24 fold specs to GoogleTest) and #698 (skill,
  `cubrid-tla` / `grill-with-tla` rule) widened. The orchestrator then had #697 wait for #698's skill and slot
  pilot (blocked-by); the user: "아니 이번에 같이 만들라고." → the block was removed and both write code at once.

## Unit tests only in the CAS fold program; no TLA+ path tests anywhere

- **Rule:** unit tests are written only for a large program that already carries its own unit-test suite (the CAS
  fold map #618: `unit_tests/fold`). Any other change — a CBRD fix or improvement, even one grilled with TLA+ —
  keeps its verified model, is verified by builds, smoke, CTP and the memory check, and ends with CTP testcases
  (`cubrid-tc-author`); no unit test or unit-test framework goes into its PR. No change carries TLA+ path tests: a
  verified model stays in `docs/tla/<key>/` (cubrid-unit-test P9). This narrows "a new test form is adopted
  everywhere in one pass" to the program that adopted it.
- **Case (2026-12-10):** the orchestrator answered CBRD-28805's question (port the path-test framework into the
  public PR, or defer) with "port it now" by the one-pass principle. The user: "그 cas fold 같이 큰 일이 아니면
  tla - unittest 만들지마. 그냥 tc 만들고 끝내. 적어둬."
- **Case (2026-12-20):** PR 7837 carried `unit_tests/tla_paths` at 1,354 files and +1,531,585 lines. The user:
  "PR 7837 << 이거 왜 tla path 까지 테스트로 올라가있냐? 무슨 200만줄을 추가해? 다지워. 필요한 테스트만 남겨" — the
  path tests were retired in the fold program too.

## A form my fix missed reopens my issue

- **Rule:** when QA reports that a resolved issue of mine still fails in another form of the same defect (the
  original form fixed, a nearby form crashing on the fix's builds), the issue is reopened and the missed form is
  fixed by another PR under the same key, not filed as a new issue.
- **Case (2026-12-10):** CBRD-28247, kimhak comment 4780944: a twice-referenced CTE inside a derived table still
  stops the server on the second run (nested `run_jobs` over the reserved workers) from the first fixed nightly to
  develop f3cf601; QA asked reopen or new issue. The orchestrator recommended a new issue; the user: "이 이슈 재오픈".

## A missing regression TC on another team's PR is asked for when it guards a wrong result in my program

- **Rule:** cubrid-pr-review P19 (no process asks to other teams) stands, except when the PR is a sub-task of my
  own parent issue and the asked TC case is the only regression check that would catch a wrong result the review
  found: then the review proposes the case on the TC PR as a COMMENT with the repro SQL and the counts.
- **Case (2026-12-10):** PR 7799 (CBRD-27187, sub-task of CBRD-27182) r4: TC #3358's cases do not run in
  parallel, so reverting the r3 #1 fix (parallel skip join + heap inner, 49,913~49,924 groups instead of 50,001)
  would pass. The user: "요청한다". Posted as TC #3358 COMMENT 6276816524.

## A lifetime bug is fixed at the owner, not at the missed path

- **Rule:** when a resource outlives its statement because one clear path skipped it, the fix gives the resource
  to an owner that always ends (the root deletes what it created), instead of patching the path that missed it.
- **Case (2026-12-10):** CBRD-28247 reopened: a CTE body's child parallel executor survived the statement because
  the job-end parallel clear reset the block and the statement-end clear skipped reset blocks. Offered A (the root
  executor owns and deletes every child executor and clears the pointers) or B (also delete in the CTE_PROC clear
  branch); #8556 had blocked one path and missed this one. The user: A, "이거로 가".

## A mutant masked by other code leaves the model (superseded 2026-12-20)

- **Rule:** a path-test mutant that survives because other code already does the same work (a second guard, a
  layer that rebuilds the same result) is removed from the TLA+ model; the claim stays as an invariant of the
  head model, and MAP.md names every guard that keeps it (file:line). A mutant that survives because the model
  allows a step the code cannot take is a model fix instead (cubrid-unit-test P12), and a mutant of a call order
  that the test itself produces is recorded with the guarding code and probed once by a planted build (Q5).
- **Case (2026-12-11):** #703 A3: `no_abort_victim_waits` / `hint_victim_locks` survived because the develop lock
  manager refuses a wait of an aborted group (lock_manager.c:2881, CBRD-26793) besides the fold boundary's
  rollback. The user: "모델에서 뺀다". Applied by the same rule to stream `commit_in_upload` (three refusal
  layers) and `drop_unilat_code` (CAS builds the reply code from the thread error).
- **Case (2026-12-20):** superseded with the TLA+ path tests the user retired (cubrid-unit-test P9); a model
  mutant that survives TLC because a second protection holds follows cubrid-tla P74.

## A path-test situation is built by fault injection before any planted-build probe (superseded 2026-12-20)

- **Rule:** a step or mutant whose situation other threads, timing or an error would normally bring (a deadlock
  victim, a server error inside a callback) is driven deterministically through the path test's own fault
  injection (`UNIT_TEST_STEP` / `UNIT_TEST_CHOICE` sites, `model_path::scheduler::inject` setting the error or
  state at the site) and becomes a path item. A planted-build probe stands in only after the session shows the
  situation cannot be built that way, and MAP.md's table says why.
- **Case (2026-12-11):** #704 A7 `TVictim` (the dispatch's rollback that unfixes every page under an outer fix).
  The orchestrator had allowed "a planted build once" if the victim could not be made deterministic; the user:
  "fault-injection 방식이나 unit test 로 그 상황 구현할수있지않아?". ws-704 already drives it by injecting
  `ER_DB_NO_MODIFICATIONS` at the callback query's `query.out` site.
- **Case (2026-12-20):** superseded with the TLA+ path tests the user retired (cubrid-unit-test P9); a fold unit
  test builds such a situation by the order of cubrid-unit-test "Timing-dependent cases" (a hook, an environment
  parameter or fault injection id, a crash in a forked child) before any planted build.

## My issue with a fix PR its reporter already opened: review it and hand the issue over

- **Rule:** when a new assignment of mine already has a fix PR by another author (the reporter), no second PR is
  written and the PR is not taken over: a session reviews it with `cubrid-pr-review` (the grilling stops; its
  open questions become review criteria, spec questions go to that author), and the JIRA assignee moves to the
  PR's author, status and body untouched.
- **Case (2026-12-11):** CBRD-28837 (outer scan not parallel under a correlated hash join; cause our CBRD-28345),
  PR #9157 by HyunukLee (draft). The user: "리뷰 하면서 jira assignee를 hu lee 에게 넘겨."

## A same-line develop defect whose fix only changes a failing statement's error joins the ticket

- **Rule:** a pre-existing develop defect on the very line the fix changes, whose fix only turns a System error
  into the proper error of statements that never succeeded, joins the ticket through one line in the JIRA body;
  recommend including it.
- **Case (2026-12-11):** CBRD-27838 Q3, `set @v = 2; select id from t where id in @v` (index column: System error;
  no index: "Invalid data type referenced"). The user: "포함".

## A develop defect the fold work finds and fixes gets no CBRD

- **Rule:** a defect that develop also has, found and fixed inside CAS fold work, is not filed as a CBRD issue: it
  is recorded in #662 (and the ticket's MAP or comment with develop's file:line), and develop receives the fix when
  the fold merges. Recommend not filing.
- **Cases:** 2026-12-12 #707, unloaddb log NULL fprintf (develop unload_object.c:2802): "내지 않음". 2026-12-13
  #716, LOGWR wake without flush_start_mutex (develop server_support.c:2991, net_server_wakeup_workers): "내지 않음".
- **When it does get a CBRD (user 2026-12-14):** a develop defect found in fold work is filed as a CBRD only
  when it is visible to users and grave for operating the server (the server dies with a segfault, the database
  cannot be recovered), likely to happen, and reachable from a workload users run often. An error message, or a
  helper or CAS process that dies and works when run again, is not grave. The assignee follows "Who gets a new CBRD
  issue". Recommend by this; a filing the user asks for directly is done as asked.
- **Case (2026-12-14):** #718, CUBRID Manager's SA helpers (`cub_jobsa`, `cub_sainfo`) die with SIGPIPE when run back
  to back on a stopped DB (`close (2)` hands fd 2 to the PL server socket). The orchestrator first answered
  "no CBRD" by the rule above; the user asked to file it with `cubrid-jira-issue-write` (fold fix kept), assignee
  "cubrid todo", and when asked for the criterion: "사용자에게 보이고, 서버 운영에 지대한 결함일때 (뭐 오류 발생
  이런거 말고, cas 죽는거는 다시키면되니(develop에선) 상관없고, 서버가 segfault로 죽거나, 복구가 안되거나 하는
  운영에 지대한 결함이고 발생할 확률이 높고 사용자들이 자주쓰는 워크로드에서 발생 가능한거면 보고)". This case
  itself falls short of the criterion and was filed on the direct request.
- **A develop feature that never worked is revived, not matched:** when develop's feature is broken outright
  (it never produces its output), the fold fixes it and implements it the intended way; the golden is written by
  develop plus the one-line fix, and the defect goes to #662 without a CBRD. Recommend reviving.
- **Case (2026-12-14):** #717, broker SQL_LOG2: develop's cas_sql_log2.c:58-64 prefixes the SQL log directory to an
  absolute path since 2009 (f14525914c), so no plan log file was ever created. The orchestrator recommended
  matching develop (no file); the user chose "경로를 고쳐 살림".

## A develop feature that only the deleted client library reached is moved, not dropped

- **Rule:** when a CAS fold stage deletes the CS client library (`libcubridcs`) and a develop feature reaches the
  server only through it — a public API or a shipped tool's DB work — the feature is moved onto a supported path
  (the fold session, or CCI for a tool outside the engine) in a map ticket of its own that blocks #662; until that
  ticket lands, the feature may fail on the fork, and the server-side handlers it needs stay. Only what ADR 0083
  decision 6(b) already accepted (external `dbi.h` `db_*` programs) breaks. Recommend moving.
- **Cases:** 2026-12-14 #670 U4: CUBRID Manager's `libcmdep` DB tasks (`cm_dep_tasks.c` `db_login`/`db_restart`) →
  "CCI로 옮김"; the CDC API (`cubrid_log.h`, `api/cubrid_log.c`, `NET_SERVER_CDC_*`) → "폴드 세션으로 옮김".

## A moved feature keeps develop's reach; a develop permission bypass is not carried

- **Rule:** when a feature is moved onto a fold path (see "moved, not dropped"), the path that keeps what develop
  could reach is chosen over the smaller one: a tool that reached the local server without a broker keeps doing so
  (the fold's local direct connect), even at a few hundred lines more. What develop granted by switching the
  permission check off (`AU_SAVE_AND_DISABLE` in a client-side task) is not carried: the moved task gets the
  server's SQL permission checks, a DBA login's output stays develop's, and the narrowing goes to #662's spec-change
  list with the measured example. Recommend both.
- **Cases (2026-12-14, #718 cmdep):** brokerless local direct connect inside cmdep over CCI through a running RW broker
  → "cmdep 안에 로컬 직결"; develop let a non-DBA CM login list every grant and move another user between groups
  (SQL refuses the same as non-owner) → "서버 권한을 따름".

## A library is named for what it holds, not revived under an old name for link compatibility

- **Rule:** when a moved feature needs a library of its own and the library that carried it in develop is gone
  (or holds something else now), the new library gets a name that says what it holds; the old name is not
  revived to keep users' link lines, and the changed link line goes to #662's spec-change list with the TC diff.
  Recommend the new name.
- **Case (2026-12-14, #719 CDC API):** the orchestrator recommended reviving a thin `libcubridcs` holding only
  `cubrid_log.c` so the 93 `-lcubridcs` link lines kept working. The user first asked what `libcubridcs` had been
  (the CS-mode client library: cub_cas used its client half, brokers and master only its base and connection
  parts, which U4 moved into the static `libcubridcommon`), then chose "새 이름 라이브러리" (`libcubridcdc`).

## A performance issue of ours is compared with other engines before it is filed

- **Rule:** before a CBRD issue is filed for a cost our engine pays (a measured slowdown of our own feature), the
  same situation is checked in PostgreSQL (source and a run) and in the commercial engine of the private
  comparison program (auto-memory names it; findings only under `.git_ignored_dir/`): whether they avoid the cost
  or pay it too.
  The issue is filed when ours is the expensive one, and its title names the general condition and the result
  ("a few outer rows per run still pay the batch setup"); a benchmark query (TPC-H Q2) is the measured example in
  the body, not the title. Recommend this order.
- **Case (2026-12-14):** perf-q2-batch measured the batched nested-loop join on develop e0cedd8243 (perf-node0,
  TPC-H Q2 warm 108.0 vs 97.7 ms with batching off, 10/10 rounds) and proposed a title naming Q2. The user: "TPCH
  Q2는 이슈 안쪽에 언급하고, 바깥 행수가 적은데 배치 준비 비용을 내는 문제가 있다고 적어야하는데, pg나 […]은
  저 비용이 없는지 […] 분석해보고 … 분석 먼저 해보고 이슈 만들다".

## A limit an existing parameter already sets gets no new parameter

- **Rule:** when a fold design needs a limit or a pool size and an existing parameter already bounds the same
  thing (`max_clients` for connections and the threads they hold; `max_request_concurrency` for running
  requests), the existing one is used and no new parameter is added, even when a locked design text named one.
  Recommend dropping the new parameter.
- **Case (2026-12-14):** #672 I4 Q6 proposed `max_concurrent_connections` (default `max_clients`) and
  `min_concurrent_connections` (default 10) from ADR 0084 decision 1's "동시에 실행 스레드를 쥘 수 있는 수와 미리
  만들어 두는 스레드의 수를 설정으로 둔다"; the orchestrator answered yes. The user: "이거 왜만듬? … max clients 로
  하면 되는거아냐?" → both dropped; threads are made on demand and reused, bounded by `max_clients`.

## A regression fix on my PR keeps every gain the PR brought

- **Rule:** when a review finds that my PR is slower than develop for some queries, the fix that removes the
  regression and keeps the PR's gain everywhere else (deciding by cost) is chosen over a narrower rule that gives
  part of the gain back, even when it widens the change; the user's choice is the approval of the wider scope.
  Recommend the option that keeps every gain, with its size stated.
- **Case (2026-12-14):** PR 9188 (CBRD-28841), jihyekim-0's PERF finding: merging the key node's partition dropped
  develop's cross-join plan (R1 develop 0.088 s, PR 11.4 s). Offered A (merge only a key node alone in its
  partition, +16/-9, R3 back to develop's 1.5 s from the PR's 0.1 s), B (plan the merged and unmerged partitions and
  keep the cheaper, larger planner change), C (leave it). The orchestrator answered A by "scope grows only by an
  approved body edit"; the user: "B로 진행".


## A PR's engine branch carries develop before every push that a CI run tests, a TC branch only when it needs it

- **Rule:** even though gha-ci `/run` merges the latest develop into the PR and its `tc/pr-<N>` branches for the
  test (CUBRIDQA-1741, from 2026-12-15), the engine branch is synced with develop (`cubrid-pr-sync`) right before
  every `/run all`, and right before every push that follows a failed run: an engine fix is committed on the synced
  engine branch and pushed with the sync (then `/run all`); a TC-side fix (our TC's answer, a temporary exclusion)
  goes onto `tc/pr-<N>` after the sync, then `/run rerun <id>` when the sync left the engine head where
  it was, `/run all` when it moved it. Recommend the sync, never "CI merges anyway, skip it".
  A `tc/pr-<N>` takes its develop only on a conflict or when this PR must change or exclude a newer TC.
- **Case (2026-12-22), the TC part narrowed:** the team rulebooks merged that day (cubrid-testcases#5279,
  private-ex#6037) say so for TC branches; offered to follow them there and keep the engine sync, the user: "응 바꿔".
- **Case (2026-12-14):** asked whether the routine three-repo sync could stop now that `/run` tests the merge with
  develop (recommendation: sync only on a conflict, per repository). The user: "run all 하기전에 무조건 3레포 sync를
  맞추고, 그 run이 실패했을때 엔진쪽에 커밋을 넣고 push하기전에 무조건 sync를 3레포 맞추고 push하게끔 … tc쪽 수정은
  sync 후에 수정넣어서 run all 혹은 run rerun".
  Then: "temp 제외할때 sync 맞추고 run all/ run rerun 하고 엔진 머지 전에 그 커밋 빼야해" — the TEMP commit
  goes on after the sync and is reverted before the engine merge (ADR 0076 as before).
  Then (Q3, after the bot merges TC PRs): a TC PR that conflicts with TC develop at the merge gate after the green
  run gets the three-repo sync and a new `/run all`, not a TC-only 'Update branch' that keeps the engine green —
  the user: "b로 해." Only after the engine merge, when the bot's TC merge stops on a conflict, is TC develop merged
  into `tc/pr-<N>` alone (the engine is already in develop).

## Our TC PRs get their reviewer when the engine PR leaves draft

- **Rule:** the bot merges TC PRs itself after the engine PR (CUBRIDQA-1742, from 2026-12-16) and opens them as drafts
  (engine #9301, from 2026-12-17), so each TC PR of ours with changed files is marked ready and gets `shparkcubrid` requested in the same step that takes the engine PR out of draft
  (`ci-test-result-handle` on green); the engine merge still needs only the engine PR's approval, and every human
  inline comment on a TC PR is answered before it (cubrid-pr-merge P10). Recommend that timing.
- **Case (2026-12-14):** asked when TC PRs get a reviewer now that they never leave draft by our hand (options: with
  the engine PR's ready, at the first TC push, CODEOWNERS only, wait for TC approval). The user: "응 그렇게 하자"
  (with the engine PR's ready).

## A transition rule is deleted the moment the new mode is seen

- **Rule:** when an outside change (gha-ci, a bot) makes a skill carry two rule sets — the old one until the switch
  and the new one after — the old set and its switch condition are deleted from every skill, PITFALLS case kept,
  as soon as the new mode is first observed, so the skills hold only the rules in force. For CUBRIDQA-1741 the
  sign is a gha-ci check description reading `merged develop <commit>`; for CUBRIDQA-1742 it is PR CUBRID/cubrid#9130
  merged or a TC PR merged by the tc-sync-bot. A session that sees the sign reports it, and the orchestrator has the
  old rules removed at once without asking.
- **Case (2026-12-14):** while the skills were being rewritten for gha-ci merged runs with state-keyed
  transition rules, the user: "merged develop << 이걸 발견하는 순간, 예전 원칙들은 지우고 skill을 깔끔하게 유지하라".

## A fold design item develop never had is dropped when other decisions already serve its purpose

- **Rule:** a "new" mechanism the fold design (ADR 0084) lists but develop never had — a new admission limit, a new
  allocation area, a new reserve — is dropped, and ADR 0084 corrected, when the purpose it serves is already met by
  an existing develop parameter or by a decision of the same ticket; "the whole design before merge" covers the
  design's goals, not every mechanism it named. Recommend dropping it, with the parameter or decision that covers it.
- **Case (2026-12-14):** #675 I3 Q5, the per-DB connections-per-second limit: one DB's burst no longer blocks
  another through per-DB dispatch lanes (Q1) and a per-DB JOB_QUEUE_SIZE bound (Q4), and per-DB connection counts
  are each server's `max_clients`. The user: "만들지 않음".

## Operator configuration keeps develop's source of truth

- **Rule:** a setting an operator writes in develop's conf (cubrid_broker.conf, cubrid.conf) keeps working from
  that conf in the fold; a fold design that moved it to a new parameter, so that a develop conf silently stops
  applying it (security above all), is reversed to read develop's conf, and the new parameter is removed. Recommend
  develop's conf as the only source.
- **Case (2026-12-14):** #675 I3 Q6: ADR 0061 had moved access control to server parameters `cas_access_control*`;
  a probe showed a develop broker conf with ACCESS_CONTROL=ON rejects an unlisted IP (-10018) on develop and lets it
  in on the fold. The user: "develop 브로커 conf로".

## A performance switch follows the reference engine's mechanism, not a tuned heuristic

- **Rule:** when my PR's on/off rule for an optimization regresses a case, and the private comparison's
  decompile shows how the commercial engine switches the same mechanism, the fix adopts that engine's switching
  rule (what turns it on, what never turns it off), even when a counter-based hysteresis measures as close; the
  structural cost that rule leaves on our side is named in the PR. Recommend the reference engine's rule when the
  decompile shows one.
- **Case (2026-12-15):** PR 9217 (CBRD-28887), cold +3.1% after the review fix because one accidental all-hit run
  turned batching off. The decompile: once a join waited for I/O, batching stays on for the statement across
  re-executions. Offered A (keep the review fix), B (off only after 4 all-hit batches in a row, recommended), C
  (after one miss, on until the statement ends). The user: "C: 한 번 miss 뒤 문장 끝까지 켬".
  Then C measured +19.5% on a cold-to-long-warm NL (eager copy of every outer row while on); the reference
  engine copies only on a miss. The user: "miss때만 복사로 고침" — adopt the reference's copy point too, not only
  its switch.

## A review's regression check may time on this host when the perf servers are closed

- **Rule:** when a review session needs wall time to confirm a regression it found and the perf servers are
  outside their hours, it measures on this host instead of waiting: host load recorded before and after, base and
  head alternated, three repetitions each (more under a high load), the median compared against the spread.
- **Case (2026-12-15):** PR 8848 review found +33% / +28% instructions regressions and planned to wait for the
  13:00 perf servers. The user: "여기 부하 괜찮으면 이 환경 3회 반복측정으로 답해도돼".

## A review the user orders on another author's PR is posted, after adding the user as reviewer

- **Rule:** when the user asks for a review or design comparison of another author's PR that never requested
  them, the orchestrator adds `xmilex-git` as a reviewer (`gh pr edit <N> --add-reviewer xmilex-git`) and hands the
  PR to a `cubrid-pr-review` session that posts; a research report made first (an agy comparison) is its input,
  verified finding by finding before anything is posted. "No review request came to us" is not a reason to stop
  at a private report once the user asked.
- **Case (2026-12-15):** CBRD-28848 / PR 9229 (soheejung-cs): the agy allocator comparison ended in a private
  report and the orchestrator said a posted review would need a request first. The user: "아냐 내 자신을 리뷰어로
  추가해서 리뷰 올려."

## A research report the user tells us to post is posted as it stands, by the session that wrote it

- **Rule:** when the user tells us to post a review whose findings a research session (agy) already wrote, that
  same kind of session posts it, rendered in the voice guide, without a second verification round and without
  moving it to a Claude review session; a comparison the user asks for per spec item goes in the same review. The
  commercial engine is named "상용 엔진" there, with public documentation as its only cited source (AGENTS.md:
  no name, function or address in public text). Recommend posting as written.
- **Case (2026-12-15):** CBRD-28848 / PR 9229: after the agy comparison report, the orchestrator opened a Claude
  `cubrid-pr-review` session to verify each finding before posting. The user: "야 왜 agy 시켜야지; 그리고 이미
  리뷰 내용 나온거를 왜 다시검증해 걍 올려. 그리고 그 pr에 스펙이 좀 자세히 적혀있는데 매 항목마다 pg,oracle 과의
  차이점 대조해서 올리게 해."

## Everything down goes through hc send

- **Rule:** whatever the orchestrator puts into a session — a handoff block, an answer, a routed notification, a
  slash command — goes in by `hc send` after the session is up (`hc wait`), never as the first message of
  `hc run`, even where the hc manual recommends the launch task: one channel down, read back the same way every
  time (`hc read`). A choice between a tool's recommended shortcut and one uniform channel is answered with the
  uniform channel.
- **Case (2026-12-15):** the herdr → hc migration grilling, Q7. The orchestrator recommended putting the handoff
  block into `hc run` as its task (the manual's advice, since a send to a booting agent can be dropped) and `hc
  send` for the rest; the user changed it to `hc send` for everything, with `hc run --bg` started without a
  first message.

## A shell TC forces engine state and timing by fault injection first, gdb -p only where none reaches

- **Rule:** a shell TC forces internal state and timing with the engine's fault injection; only where no fault
  injection reaches (a code point without FI, a thread ordering before CBRD-28909's sync points) may it attach
  `gdb -p`, with no function call inside gdb and NOK when gdb fails. strace and ltrace stay banned,
  and pstack/gstack/gcore follow the `gdb -p` rule since they are gdb attach scripts. On a release build a fault
  injection TC checks without the fault and says what it checks in its description (cbrd_28061). A review of another author's
  TC or TC rules holds them to the same rule.
- **How to apply:** `cubrid-tc-author` P20 and `references/judge.md`, re-synced with the private-ex#5842 rulebook text
  when it merges; a review that meets a ptrace tool in a TC asks first whether fault injection reaches that point.
- **Answers it came from:** 2026-12-15 on private-ex#5842 (CUBRIDQA-1686): "금지하고 Fault injection으로만
  테스트하게 정정 인정. 우리쪽 규칙도 바꾸자" (all ptrace tools banned). 2026-12-21, after the r4 review found
  VM daily running cbrd_27494's `gdb -p` on cub_master 30/30 OK on 17 machines (12-03..12-19, qaresu) and fault
  injection missing at log_commit_local and #5870 cases 7-12: the user accepted tw-kang's conditional gdb (:74).
  The 12-15 total ban is superseded.

## A design point may be met by an existing mechanism instead of the design's new protocol

- **Rule:** when the fold design (`docs/research/cbrd-27430-2tier-thin-client-design-2026-11-23.md`, "all of it before
  the merge") calls for a new wire frame or driver change, and an existing server mechanism gives the same effect to
  the drivers as they are (here: closing idle sessions of a rejected type so that altHosts moves them), the existing
  mechanism wins; the departure from the design is written into #662's spec-change list and an ADR with its example.
  It is still the user's call each time it departs from the design's text.
- **How to apply:** bring such a departure to the user with the develop / fold-now / proposal example; recommend the
  existing mechanism when it needs no driver change and no new frame.
- **Answers it came from (2026-12-15):** #680 I12 grill Q1–Q3 (ws-680): HA notification by closing idle sessions of a
  rejected type through `handle_reset`, no redirect (ADR 0078 ack-slot rejection + altHosts instead), sessions in a
  transaction reset at its end as on develop — the user chose "B: 유휴 연결 닫기".

## A statement develop accepts but can never run may fail at compile time

- **Rule:** in CAS fold work, when keeping develop's behavior would let a statement crash the whole server at compile
  time (the fold compiles inside `cub_server`), an existing limit that develop already applies at execution
  (`max_recursion_sql_depth`, -1137) is applied at compile time instead; a statement develop accepts but can never
  execute (a view, a prepared statement) then fails when it is created, with develop's error code. A higher fixed
  constant that only rescues unexecutable objects is not taken. Recommend applying the existing limit, with a line
  in the owning ADR, `GLOSSARY.md` and the #662 spec-change list.
- **Case (2026-12-16):** #736, a set-operation chain of more than 400 arms: develop creates `CREATE VIEW v AS select 0
  a union all ... select 499` and prepares `PREPARE s FROM '...500 arms...'`, and both fail with -1137 when run; the
  fold's server died compiling them. The user approved rejecting them at creation with -1137 ("승인").

## A faster format an option already gives stays an option

- **Rule:** when a measurement shows that a non-default format or mode develop already offers is much faster (unloaddb `--data-format 1/2` from CBRD-27239), the default stays as it is and every existing choice stays supported; no default change, no new issue to speed up the default path, unless the user asks for one. Recommend leaving it.
- **Case (2026-12-16):** #668, binary unload cut loaddb workers by 42–46% and unloaddb by 60% at 1M rows. Asked whether to make LZ4 the default or to speed up text parsing, the user: "CBRD-27239 여기서 만든거네, 그냥 0,1,2 다 지원하게 하는게 맞겠네 그냥".

## A new tooling script is bash

- **Rule:** a script a session adds to this repo (tools/, skill scripts) is bash, built from the host's tools
  (readelf, nm, awk, sort, comm, /usr/bin/grep -E); Python only where shell gets convoluted (JSON parsing,
  persistent state), with the reason on its first comment line. The existing Python tools stay. The rule line is
  in `.agents/AGENTS.md`.
- **Case (2026-12-17):** ws-746 wrote `tools/fold-v2/statics-census.py` for the develop-merge static census. The
  user: "py 말고 sh 스크립트로 ㄱㄱ". Asked for the scope (new tools sh by default / no exceptions / this one
  only), the user chose "새 도구는 sh 기본". ws-746 rewrote it as `statics-census.sh` with diff 0 lines against
  the Python output.

## In a relayed grill round, a question the user's answer leaves out takes the recommendation

- **Rule:** when the user answers a grill round relayed from a work session and names only some of its questions,
  every question left out is settled as its recommended answer, an explicit approval: the session is sent the
  whole list of settled answers (the named ones verbatim, the left-out ones as "권고대로"), and none of them is asked
  again. A question the user answers with a question of their own is not left out: it goes back to the session
  for facts and a re-ask.
- **Case (2026-12-17):** CBRD-28848 (agy session cbrd-28848, the user's own runtime-memory design) round 3 asked
  Q3 and Q5–Q10. The user: "언급없는건 추천대로 명시적 승인으로간주. Q3 - malloc들도 질의에 귀속되면 런타임으로
  최대한 보내야지". Q5–Q10 went down as settled by recommendation, Q3 as the user's wider reading.

## A defect the fix's session finds in the same feature is fixed in the same ticket

- **Rule:** when the session fixing a CBRD issue finds another defect of the same feature and kind (the same
  statement shape, here a trigger action, gives a different result from the same statement run directly), it fixes
  it inside the same ticket: the issue body, design.md, test.md and the TC widen to cover it; no separate JIRA. The
  "develop defect gets no CBRD" criterion (grave, likely, frequent) is for defects fold work finds outside the
  ticket's feature, not for this.
- **Case (2026-12-17):** CBRD-29057 (trigger action INSERT ... SELECT over a set operation whose branches are all
  constant false fails CREATE TRIGGER, -526). The session found that a MERGE trigger action whose USING table is
  constant false fails when it fires ("No error message available"), while the same MERGE run as a statement
  affects 0 rows. The orchestrator answered "no separate JIRA, record only" by the fold criterion; the user: "merge 도
  해결해야하는거아님?" — the MERGE defect went into CBRD-29057.
- **Case (2026-12-18):** CBRD-29127 (a PEEK record read again after an old-representation fetch let its page go).
  The session filed checkdb's unique-index check, the same defect already on develop, as workspace #749 under
  AGENTS.md's "pre-existing develop defects are out of scope"; the orchestrator sent it back into the ticket by this
  rule (fixed as 02350cfc9d) and AGENTS.md now names this case.

## A refactoring that merges two mechanisms keeps its goal when they differ in an edge case

- **Rule:** when a refactoring issue's goal is to keep one of two mechanisms that do the same job, and the session
  finds they differ in some case (another thread's wait, a mode), the goal stands: the session designs the merged
  mechanism and brings the user which behavior the one mechanism keeps (with what each choice changes for users and
  for performance). The orchestrator does not settle "both stay, no engine change" on that finding; dropping the
  goal is the user's call.
- **Case (2026-12-17):** CBRD-29037 (count data page disk reads in one counter instead of `Num_data_page_ioreads` and
  the per-thread batch join counter). The session showed in SERVER mode the per-thread counter also counts waits on
  another thread's read (2 sessions: 4,276 vs 3,297 reads, 979 waits) and that every single counter breaks either
  statdump's value or the batch join signal; the orchestrator answered Q1 "(a) keep both, no change". The user:
  "같은게 2개인거아냐?" then "아니 같은역할이 2개니까 하나로 줄이자고" — the session was reopened to grill how to merge.

## A change kept only for performance that measures no gain is dropped, not merged as a cleanup

- **Rule:** when a change's remaining purpose is performance (its first goal fell away or it never had another) and
  its wall-time measurement shows no gain outside the noise, it does not go on as "구조 정리" that adds code: the
  orchestrator brings the stop to the user at the measurement report, before CI, ready or a reviewer request. On
  the user's yes the PR and its TC PRs are closed with one line and the JIRA issue gets the reason with the numbers
  and is resolved `Won't Do` (transition "Resolve without fix"); prototype branches are archived under
  `.git_ignored_dir/patches/` and deleted.
- **Case (2026-12-18):** CBRD-29037. Merging the two read counters was impossible, so the PR (#9331) kept only
  "count watched reads in the thread entry, sum at statdump". It measured −1.3%~+1.1% wall time (95% intervals all
  across 0) and still went through CI, ready and a reviewer request. Asked "9331저거 근데 굳이 안해도 되는상황이야?",
  the orchestrator recommended closing; the user: "닫아 그냥 하지말자. 이슈에 안하는 이유적고 닫아".

## Per-thread engine state lives under thread_p, not in thread_local

- **Rule:** a per-thread counter, cache or flag a session adds to the server goes into `THREAD_ENTRY` (reached through
  the `thread_p` the path already carries, or one `thread_get_thread_entry_info` lookup kept in a local), never into a
  `thread_local`/TLS variable: the user measured TLS as slow, and cpp-perf-rules GLOB-05/A24 keeps thread_local
  lookups off hot paths. Its release on worker retire and entry teardown sits on the THREAD_ENTRY side.
- **Case (2026-12-17):** CBRD-29037, the user: "저거 pgbuf_io_read_cnt << 이거 tls 변수 말고 thread_p 밑에 모듈변수로
  만들어서 관리해. tls 많이 느리더라". The same day CBRD-28848 added two one-slot TLS caches (spare 512 KiB query_ctx
  segment, workmem buffer) to cut minor faults; the orchestrator had them moved under thread_p before the ABBA rerun.

## A PR I approved is looked at again on a re-request, and only narrowly when its behavior changed

- **Rule:** after I approve another author's PR, I review it again only when the author re-requests me or names me.
  The one exception is an engine PR whose code after my approval changes the behavior I approved (logic on the paths
  I reviewed): it gets an incremental review that looks only for critical defects (a wrong result, a crash, data
  loss, a hang, a large regression), conservatively, and posts nothing when it finds none. Fixes for other
  reviewers' findings, comment and TC edits, and develop merges get nothing.
- **Case (2026-12-18):** TC #5134, #5145, #5146, #5165 and engine #9212 each got the author's fixes for another
  reviewer after my approval. Asked whether to look again, the user: "다시요청받을때만 보되, 우리가 승인한 범위에서
  동작이 크게바뀐 경우에만 한정적,보수적으로 증분리뷰(최대한 안하지만 critical 한거만 리뷰하는느낌)".

## A per-query structure is always made, from the freed ones; an abort is seen at the interrupt poll

- **Rule:** a control structure every query needs (a query memory context, its account) is created for every
  query, taken from a per-thread list of freed ones without initializing it again (only the fields that must
  change are written; a registration it carries stays while it waits on the list), instead of a lazy path that
  creates it only when needed. A flag that stops a query (a memory hard-limit abort) is checked where the engine
  already polls interrupts (the page fix and scan loops), never on the allocation path. Recommend by this when a
  hot-path cost comes from per-query setup.
- **Case (2026-12-18):** CBRD-28848 perf-server A/B, OLTP-C +1.78% and ALLOC +3.28%; the session's fixes were a
  lazy query context and an inlined abort counter. The user: "질의중단여부는 우리는 fix에서 생각하기로했는데 alloc이랑
  먼상관임? 질의 메모리 관리구조는 항상 만들고, 재사용하면 되자나, 초기화해서쓰는게아니라 걍 free한거 갖다쓰면되자나".
  The code already checked the abort only in `logtb_is_interrupted_tdes` (the ALLOC benchmark polls it often);
  the lazy context was reverted for reuse of freed contexts with their account registration kept.

## A gap in the user's Oracle-modelled runtime-memory spec is settled by Oracle's actual mechanism

- **Rule:** when a defect in CBRD-28848's runtime memory (the user's own design, modelled on the commercial
  engine's private memory areas) needs a spec choice, the option that does what that engine actually does goes
  first as the recommendation, after its mechanism is studied exactly (observed on Oracle Free; internals only in
  private notes under `.git_ignored_dir/oracle-rea/`), rather than a narrower guard or a new refusal of our own.
  The question still goes to the user (that ticket's spec rounds are theirs).
- **Case (2026-12-20):** the self-review of PR 9330 found Stage 2 aborting unrelated queries while an idle
  session's variables held the excess. Offered A (guard only), B (refuse the unaccounted allocation, recommended)
  and C (the PGA_AGGREGATE_LIMIT way: abort the top untunable consumer's call, then terminate its session), the
  user: "C로 가되 정확히 구현 어캐되어있는지 잘 보고 구현해".
- **Case (2026-12-20, round 2):** the termination grace after the call abort (Oracle Free: about 33 s). The user:
  "30초가 코드 안에 적혀있는걸 디컴파일로 확인한다면 30초" — a measured number is taken only once the engine's
  code shows it; the private decompile notes are the proof, the public text cites the measurement.
- **Case (2026-12-21, round 3, shparkcubrid's review):** the parameter rules. Q1 off value: Oracle's explicit
  `pga_aggregate_limit=0` = no limit, unset = automatic → chosen over shpark's `-1`. Q2 floors: offered target ≥ 10M
  with limit ≥ 64M (recommended, so CI can still hit the hard limit) or Oracle as is; the user chose "Oracle 그대로
  (limit≥2G)". Q3 limit below target: rejected like Oracle (recommended, chosen). Oracle's observed rule wins even
  where it costs a TC its CI run; the TC then proves what it can and the rest is checked locally and said so.

## An abort for a resource limit reports the engine's existing error for that resource

- **Rule:** when the engine stops a call because a resource limit is exceeded, the call gets CUBRID's existing
  error for that resource (memory: `ER_OUT_OF_VIRTUAL_MEMORY` -3), not the generic interrupt (-4) and not a new
  error code. Recommend by this; a new catalog entry is offered only when no existing code names the cause.
- **Case (2026-12-20):** PR 9330 option C asked whether the call abort keeps -4 (reuse) or gets a new code like
  ORA-04036. The user: "OOM 쪽 에러코드 우리도 있을걸?" — develop has -3 "Out of virtual memory: unable to
  allocate %1$zu memory bytes."

## The fold's companion PRs wait for PR 7837 to leave draft

- **Rule:** what map #618 owes outside the engine repository (the APIS issue, the CUBRID/cubrid-jdbc,
  cubrid-cci and cubrid-manager-server PRs) is opened only when PR 7837 leaves draft; until then it stays on the
  fork branches, kept current with each repository's develop. A session reaching that step records it as waiting
  for 7837's ready, not done, and asks nothing.
- **Case (2026-12-20):** after `/run all` #9 of #662, ws-662 asked to open the APIS issue and three PRs (options:
  now as draft, now ready, hold). The user: "PR 7837이 draft를 벗어날 때까지 보류".

## An agy session that runs out of quota moves to a Claude session

- **Rule:** when an agy work session stops on its quota ("Individual quota reached"), its work moves at once to a
  Claude work session of the same route that reads the agy session's state file and continues from it; the
  orchestrator does not wait for the reset or switch the agy session's model. Other agy sessions that have no work
  before the reset are left alone, and a line routed to one of them is held until the reset.
- **Case (2026-12-20):** ws-658 (#658 harnesses, agy) hit its quota with H4/H5 and the TSan triage left, reset in
  1h42m. Offered: wait for the reset (recommended), switch agy's model, or move to Claude. The user: "Claude 세션으로
  옮김".

## A PR of the user's that shparkcubrid was asked to review merges only after his review

- **Rule:** when `shparkcubrid` is among the requested reviewers of the user's engine PR, the PR is not brought to
  the user as mergeable until he has reviewed it, even when CI is green and another reviewer approved; the session
  closes as waiting for approval (P6) and the notifier's review line reopens it.
- **Case (2026-12-20):** PR 9330 (CBRD-28848): CI green at b90e7f5360, hornetmj APPROVED, TC PRs approved, perf A/B
  passed; asked "PR 9330 머지할까요?", the user: "shpark 리뷰전에는 머지안한다".

## An incremental review waits for the part the last round withheld approval on

- **Rule:** when the author's answer to my review names the one item my last round withheld approval on (TCs, a
  measurement) as still coming, and the engine head has not moved, no review session is opened: the round would end
  unapproved again. The hold goes into `orchestrate-pending.md` with what ends it (the TC PRs carrying files, or the
  author's next comment, which the notifier reports).
- **Case (2026-12-21):** PR 9333 (CBRD-29150, soheejung-cs): round 1 COMMENT 6435958865 said "approve when the TCs
  land"; the author's 7904215627 fixed the body at the same head 557e26c03b and said the TCs come after a SQLancer
  campaign. Orchestrator's own decision.

## A review that carries nothing to answer does not wake a session

- **Rule:** an APPROVED review with an empty body and no inline comments, on a PR whose session is idle or closed,
  is not sent down: it is recorded in `orchestrate-pending.md` and passed with the next line that does wake that
  session (its CI result), so the session's merge-readiness check reads it then.
- **Case (2026-12-21):** Hamkua approved TC private-ex #5970 and engine PR 9349 at 39650db5a3 with empty bodies
  while cbrd-29127 sat idle on `CI 대기`; both were held and the session read them when `/ci-test-result-handle 9349`
  went down. Orchestrator's own decision.

## A reply on my PR tags the reviewer it answers

- **Rule:** every reply on the user's own PR opens with `@<login>` of the reviewer it answers, so the reviewer
  learns the answer is there; a session reporting "no mentions" as a check is corrected. Untagged replies already
  posted get one PR comment tagging each reviewer who has not reviewed since (edits notify nobody). Rule text:
  cubrid-pr-review P68.
- **Case (2026-12-21):** PR 9330 / 9349 replies went out untagged; the user: "리뷰 답변할때 리뷰한사람 태그해서
  답변해야지 저렇게하면 누가아냐". Orchestrator tagged shparkcubrid on both (7906505458, 7906506043).

## Work the user runs without the assignee's go-ahead leaves JIRA as it is and lands on the fork

- **Rule:** when the user starts work on an issue nobody has approved (another assignee's issue or EPIC done on
  the user's own initiative), the JIRA side gets progress comments only — no status, assignee, body or attachment
  change, no `jira-phase.sh` — and the result is pushed to the user's fork (`xmilex-git/cubrid`) alone: no PR on
  `CUBRID/cubrid`, no TC PR. Every commit names the issue it was made for in its subject (`[CBRD-<n>] ...`).
  Sub-issues the user asks for "in order" run one session at a time in the order of the EPIC's dependency graph,
  each on the same fork branch as the one before; the next opens when the previous reports `완료`.
- **Case (2026-12-21):** CBRD-28929 (query executor refactor EPIC, assignee cubrid-dev4); the user: "하위이슈 한번에
  하나씩 M0 부터 순서대로 진행해줘 ... 허락받고 진행하는건 아니니 jira 상태는 바꾸지말고 댓글로 진행상황만 남기면서
  진행해. 완성물은 내 fork에만 올려. 커밋에 무슨 이슈를 진행하며 한 커밋인지 써놓고." M0 order from the EPIC
  design.md graph (orchestrator): 28982 → 28930 → 28931 → 28932 → 28984 → 28962 → 28983 → 28963 → 28985. The EPIC's
  `unit_tests/exec` counts as a large program's own suite (cubrid-unit-test P9); its `unit_tests/tla_paths` stays
  retired.

## A sub-task design older than an accepted ADR on the same mechanism follows the ADR

- **Rule:** when a work session implements a design draft (an EPIC sub-task's design.md) that predates an
  accepted ADR owning the same mechanism, the ADR wins: the session builds only what the ADR leaves to it, behind
  an adapter when the ADR's code is not on its base yet, and does not merge the other ticket's unmerged PR into its
  branch; the departure is written in the ticket's progress comment.
- **Case (2026-12-22):** CBRD-28932 design.md (12-15) planned an independent server-wide work-memory pool to avoid
  closed PR #9229's allocator coupling; ADR 0099 (12-17, CBRD-28848 = PR 9330) later split the allocator from the
  work memory manager and gave it the server-wide pre-reservation, global bound and shrink. Orchestrator's own
  decision: EXEC_MEM_MGR is the executor-side interface only, with existing per-operator parameters as ceilings on
  the develop-based fork until CBRD-28848 lands.

## A sub-issue of the executor EPIC is designed from Oracle's own code, not from a summary of it

- **Rule:** every handoff of a CBRD-28929 sub-issue tells the session to read the primary Oracle material (the
  private decompile, not only the reference notes) before it settles its design, and to report a comparison per
  design point: Oracle's way, ours, and the reason where they differ. A difference needs a reason that comes from
  CUBRID (an existing mechanism, an accepted ADR, the storage format); "the operator does not exist yet" defers the
  point to a named sub-issue. The comparison stays under `.git_ignored_dir/` and in the report.
- **Case (2026-12-22):** six M0 sub-issues had read only the reference notes, one of which cited a wrong address; the
  user: "28983 그거 오라클은 어캐했는지 잘 보고 만들라해. 지금 진행된것들 오라클과 유사하게 작업 되고있어?"
- **Wider (2026-12-22, PR 9330 plan-clone heap):** the same holds for any engine memory or cache design taken from
  Oracle, not the EPIC alone, and the only evidence is the decompile: no web page, blog or recollection; what was not
  read is written as unknown. User: "오라클에서 참고할만한 부분 (무조건 웹 말고 디컴파일 기반으로) 참고해서 구현해".

## Several sessions on one PR write code only; one session verifies the merged result serially

- **Rule:** when more than two sessions work on the same PR, each writes its code to a local commit with a syntax check
  of the changed files and hands over a note (commits, checks still to run with their scripts and pass lines, models,
  drafts); builds, tests, TLA+ and measurements run once, on the merged commits, in one session, one heavy job at a
  time. A session keeps one small server of its own only for a question the code cannot answer.
  The sql, medium and shell suites of that session run on the PR by `/run all` after the short local checks (scenarios,
  memory check, result comparison) pass, not by local CTP; locally CTP runs only a new TC on the pre-fix build, which
  the CI cannot show (user 12-22: "shell, sql, medium 테스트는 pr에 올려서 run all 로 검증하자").
  A subset of "related" directories counts too: a session that ran dozens of them after a rebuild was stopped on the
  user's question ("rtmem 쟤 왜 CTP 돌리냐? run all 로 하기로하지않았니"). The handoff says so in these words.
- **Case (2026-12-22, PR 9330):** five sessions built, measured and model-checked side by side at load 250-650; builds
  crawled at -j 2, wall time spread 25-45% and a 30 s client timeout could not be told from starvation. The user:
  "세션들이 많잖아 ... 다 머지한다음에 대상 테스트? tla? 그런거 한 세션이 몰아서 직렬로 하는건 어때? 아니 이게 부하가 심해서
  뭐 하나 제대로 도는게 없네".

## A mechanism the PR replaces is removed in the same PR, and the final measurement runs without it

- **Rule:** when a PR's new mechanism takes over what an older one was for, the PR removes the older one, above all
  while its public parameters are unreleased: the build that is measured and gated is the one without it. A check that
  fails is answered by moving the source it exposes, not by putting the old mechanism back; if that does not close it,
  the numbers go to the user.
- **Applies too:** an engine defect of the same kind found on the way (memory the server never gives up) is fixed in
  that PR on the user's word, without a new issue, after its nearest related issue was read for whether it solved it.
- **Case (2026-12-22, PR 9330):** the plan waited for proof that the periodic malloc_trim (PR 9278) was unneeded. The
  user: "지금 거의 다 rtmem으로 바꾸고 있으니, malloc trim 제거를 다시 검토해봐. 난 revert 해야한다는 의견이야"; and on the
  domain cache of set values: "이거 만들지말고, 해결해 9330에서 ... CBRD-29076 << 여기서 해결안된건지 한번 판단하고 ㄱ".
- **Rule, what the removal uncovers is fixed at its source:** when the measurement without the old mechanism shows
  memory (or time) it used to hide, the places that produce it are found and fixed; keeping the mechanism is not
  offered as an option. Large producers go into the same PR, small scattered ones onto a list for when they matter.
- **Case (2026-12-22):** PR 9330 without the periodic trim kept 1,542 MB after a 10-minute load, first suspect the
  histogram samples of UPDATE STATISTICS. Told that the removal might have to be reconsidered if many small users
  remained, the user: "이런부분들 찾아서 고쳐야하는거아니니; trim을 없애고, 나중에 메모리 뛴다하면 고쳐야지 어캐 malloc
  trim을 유지하니;".

## Work that completes an open PR's purpose goes into that PR, approvals notwithstanding

- **Rule:** when follow-up work finishes what the user's own open PR set out to do (the last users of the allocator
  it replaces, a daemon it makes unneeded), it lands in that PR under the PR's own issue: no separate PR, no new
  JIRA issue, and the approvals already given are no reason to split. The work is held on local branches until each
  part is gated, the orchestrator gives the push turns, one `/run all` covers all of it, and one PR comment tags the
  reviewers with what changed after their approval.
- **Case (2026-12-22):** PR 9330 (CBRD-28848), approved by two reviewers: the orchestrator planned the removal of
  the periodic malloc_trim (PR 9278) and of `src/heaplayers` as separate PRs after the merge; the user: "아니 지금
  작업중인 두개 전부 리뷰중인 pr에 넣을거야".
- **Wider (user 2026-12-23, PR 9330):** a gain counts too, not only a regression repaired. Reusing the result buffer of
  per-row strings (how often memory is taken) was planned for the executor EPIC because it only makes develop faster and
  the PR is large; the user: "이득이 확인되면 9330에 넣어야지뭔소리야". The size of the PR is no reason to move work
  about its own subject elsewhere; a measured gain decides.

## One allocator everywhere beats a shorter diff

- **Rule:** when code moves off an old allocator, it goes to the engine's own runtime memory allocator, the client
  library included, even where plain `malloc` measures the same with less code; the extra work the allocator needs for
  it (long-lived heaps, a build without the server's accounting) is done, and the move passes only when memory does
  not grow against the old one.
- **Case (2026-12-22):** PR 9330, workspace heap of CAS and clients (`quick_fit.c`): the session and the orchestrator
  recommended `malloc` (7.3 MB per CAS against 7.3 MB, instructions within 0.3%); the user chose "새 할당기(rtmem)".

## The row order of a result without ORDER BY is not kept as a requirement

- **Rule:** a change is free to give the rows of a statement without ORDER BY in another order; "the same order as
  develop" is never put on a design as a condition, and an answer file that differs only so gets an ORDER BY or a new
  answer. Results are compared sorted, with the count of duplicates. What stays is an order a plan relies on (a sort
  skipped because an index or an outer scan gives it).
- **Case (2026-12-22, PR 9330):** memoize was to store a key once; the orchestrator told the session to replay the inner
  rows in develop's order. The user: "순서는 안같아도 될걸? 그거 순서 같아야하는게 db 스펙이 아니야".

## An issue is filed only with a reproduction that ran

- **Rule:** the orchestrator files a session's draft only when the defect was reproduced by running it and the body
  has steps another person can follow (`cubrid-jira-issue-write` P6); "confirmed in code" is a lead that stays with
  its session until it reproduces. The check sits in the filing script, not in the reader's memory.
- **Case (2026-12-22):** drafts from several sessions; the orchestrator had allowed code-only findings to be filed with a
  reason; the user: "재현하고 재현방안 있으면 등록해야한다."

## A server death is never accepted because develop dies too

- **Rule:** when a test of our change shows the server dying, the pass line is that it does not die: short of memory it
  spills, then ends that one statement with an error, and the session and the server go on. "develop dies there too" or
  "outside the pass condition" is no reason to leave it; it is fixed in the PR the test belongs to.
  The one exception is a condition under which Oracle, run the same way, dies too: no defence Oracle does not have is
  built for it.
- **Case (2026-12-22, PR 9330):** 96 sessions under the manual policy in 2 GB killed the server; the orchestrator set
  "where develop survives, ours survives". The user: "아니 여기서 죽는것도 oracle처럼 안죽게 처리하고 가는게 맞지". Oracle was
  then run in the same 2 GB with 96 sessions and went down as a whole; the user dropped the extra hard line that was
  being built: "오라클의 마지막선은 넣지마, 오라클이 죽으면 우리도 죽어도 돼".

## A new failure of a shared function: every caller is audited and fixed (user 2026-12-23)

- **Rule:** when a change makes a shared function fail where it practically never failed before (an allocator that
  returns NULL for a limit), the failure stays where it happens and travels by the existing error returns: every caller,
  through the wrappers that pass the NULL on, is counted in a table (a large audit runs in parallel, the edits and the
  build in one session) and fixed in the same PR. The sites are not each tested by a forced failure: optdebug trackers
  assert that a failed statement gave everything back, and a core they raise on develop later is fixed then. The design is not changed to hide the failure from the callers, and no non-local exit is added.
- **Case:** PR 9330 refused blocks over `runtime_memory_limit`: a copy became NULL without an error (hornetmj), a
  parallel `JSON_ARRAYAGG` crashed the server (own review), then `CAST (json AS VARCHAR)` did (soheejung-cs). The
  orchestrator had settled on an allocator that never returns NULL for the limit; the user: "기존 오류타고 나가는 부분 전부
  전수조사해서 바꾸는방향유지하자".

## Memory kept for speed gives way to the simpler Oracle-like rule when only a rare large-value statement gains

- **Rule:** in the runtime memory work, a rule of our own that keeps more memory between requests is not built to win
  back the time of short statements that read values over 1 MB; the rule that behaves like Oracle stays, and the slower
  large-value statement is written down as a known difference. "Not slower than develop" still binds ordinary values,
  long statements and throughput under many sessions. Before a rule of our own is offered, say that it departs from Oracle.
- **Case (2026-12-23, PR 9330):** keeping only 1 MiB at the end of a request cost short large-value SELECTs; the user first
  chose "keep what the last request used", which worked only as "the most of the last eight requests". Asked whether that
  was Oracle's way and told no, the user: "oracle대로가자 그냥. 큰값읽는거 굳이 빨라야하나."

## On the runtime memory PR thread safety is proved by reading, not by TLC or Apalache

- **Rule:** no TLC or Apalache run for CBRD-28848 (PR 9330). The session that wrote a concurrent change writes `threads.md`
  (each shared variable with its readers, writers and guard; the interleavings tried against each property, with line
  numbers; every way out: error, interrupt, failed allocation, disconnect, shutdown, recovery), and the session that
  merges it reads the code for a breaking order before it opens that file. A run cut short is never called verified.
  Other work keeps ADR 0082 until the user says otherwise.
- **Case (2026-12-23):** the host stood at load 505 while model runs of two sessions went on. The user: "저 rtmem 관련한 tla
  검사 전부 중단시켜, 너무 부하가 심해. 그냥 ai 모델이 멀티스레드 안전성 철저하게 보는식으로 해."

## A plan is judged by reading from disk, not by a warm buffer

- **Rule:** the optimizer prices pages as read from disk, as Oracle's does, so whether it picked the right plan is judged
  on cold runs. A plan that loses warm and wins cold is right: its cost formula is not changed for the warm loss, and the
  answer to a report made on warm runs says so with cold numbers beside the warm ones. The cold numbers are measured
  first; the answer never hides the warm slowdown.
- **Case (2026-12-23, CBRD-29235):** QA reported a bitmap heap scan 1.27 times slower at one marked row a page, measured
  warm. Warm, key order was 2.15 times cheaper; the first cold runs pointed the other way. The user: "디스크에서 읽는다는
  기준으로 옵티마이저가 동작해야해. 오라클은 그렇게 하고있어. ... 성능 또한 cold 기준으로 재야한다는식으로 답할수있겠네."

## Memory holds what is owed; what lasts becomes guidance

- **Rule:** a fact, rule or decision that outlives one piece of work is written into the guidance (AGENTS.md, a skill,
  `principles.md`, `docs/agents/dev-host.md`, `GLOSSARY.md`) and leaves auto-memory; finished records go to
  `.git_ignored_dir/archive/`, not into memory. When a later decision of the user replaces a rule, the rule itself is
  rewritten the same day, and an outside event that ends a rule (a merged PR that removes an option) is looked for in
  the guidance when it is reported.
- **Case (2026-12-23):** an audit the user asked for found 617 KB of memory in 69 files, three weeks of finished sessions
  listed as running, a promised follow-up missed on the day its PR merged, and AGENTS.md naming a loaddb option removed that
  day. The user: "메모리 거의 다 없애고 지침화해."
