# PR #8714 리뷰 보고서 (CBRD-28214)

**리뷰 결정:** 엔진 PR #8714 게시 생략 (코드 결함 0건, Process 항목은 로컬 기록 유지), TC PR #5118에 [TC-1]·[TC-2] 2건 게시 준비 (`REQUEST_CHANGES`), JIRA 정합성 Pass

- 대상 PR: [CUBRID/cubrid#8714](https://github.com/CUBRID/cubrid/pull/8714) (`shparkcubrid`, branch `CBRD-28214` -> `develop`, HEAD `f1aa700021`, merge-base `8e052e99c5`)
- 관련 이슈 및 TC PR: [CBRD-28214](http://jira.cubrid.org/browse/CBRD-28214), [CBRD-27973](http://jira.cubrid.org/browse/CBRD-27973), [cubrid-testcases#4421](https://github.com/CUBRID/cubrid-testcases/pull/4421) (빈 draft), [cubrid-testcases-private-ex#5118](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5118) (`tc/pr-8714`, `2cfcc502f0`)
- 변경 범위: `src/storage/btree.c` (1개 파일, `+213 / -116`)

| 항목 | 판정 | 근거 요약 |
|---|---|---|
| Engine PR `#8714` | 코드 결함 0건 (CI 미실행 확인 필요) | v3/HEAD가 `btree_ovf_find_swap_leftover()`와 `keep_last` 분할 가드로 체인 순회 없이 잔여 객체를 복구하며 TLA+·쉘·트레이스 검증을 모두 통과. 단 `59b5ba78c3`/HEAD에 `gha-ci` 미실행 및 `hornetmj` 승인이 v2 기준임 |
| JIRA -> Engine 정합성 | Pass | `CBRD-28214` 목적(비유니크 overflow 체인의 롤백 vacuum 순회 제거 및 잔여 객체 보장)과 HEAD 구현이 일치 |
| TC PR `#5118` | Changes Requested | `cbrd_28214.sh:82-91` `vacuum_cost()`가 `csql` 종료 후 기준값 `a`를 읽어 `COMMIT` vacuum 선반영에 의한 거짓 NOK 위험을 가짐; `17-18`행 주석이 폐기된 v1 방식을 설명 |

## Findings

### [Engine #8714] 결함 0건 — 설계 및 경계 검증 요약

PR HEAD `f1aa700021`은 CBRD-27973(leaf swap sysop 커밋 직후 크래시 시 B-tree 리프 첫 OID와 교환된 deleted OID `D`가 overflow 첫 페이지에 남는 현상)의 복구 경로로 쓰이던 `btree_ovf_dir_find_oid()` 내 첫 페이지부터 라우팅 페이지 직전까지의 체인 순회를 제거한다. 대신 제거 목적(`DELETE_VACUUM_OBJECT`, `DELETE_UNDO_INSERT`, `DELETE_OBJECT_PHYSICAL(_POSTPONED)` 및 `!BTREE_IS_UNIQUE`)에서는 이미 디렉터리 헤더 확인용으로 고정한 `first_ovf_page`의 마지막 객체만 `btree_ovf_find_swap_leftover()`(`src/storage/btree.c:13906`)로 검사해 `OID`와 `MVCC` 삭제 정보를 함께 대조한다. `D`가 2페이지 separator보다 커서 디렉터리가 첫 페이지를 건너뛰는 동안에도 (1) 일반 삽입은 `D`보다 작은 OID만 첫 페이지 앞쪽에 넣고, (2) `ALTER INDEX ... COMPACT`는 `cur_last_oid <= next_first_oid` 가드로 쌍 병합을 건너뛰며, (3) 다른 swap이 `D`를 리프로 올리면 리프가 먼저 검색되고, (4) `btree_ovf_dir_grow_chain()`(`src/storage/btree.c:15102`)이 `dir_page == dir_head_vpid && dir_idx == 0` 분할에서 `keep_last`로 `D`를 첫 페이지 끝에 유지한다. `split_at = MIN (split_at, num_objects - 2)`와 `lower_record`/`q_record` 분리, 교차 디렉터리 페이지 `btree_ovf_dir_next_separator()`(`src/storage/btree.c:13962`) 모두 경계에서 비지 않는 페이지와 유효한 `sep_oid`를 유지함을 정적 분석과 TLA+(`OvfDirChain.crash-swap-cap2`, `OvfLeftoverInd`)로 확인했다.

- [Process] v1(`f97ac2cfc9`)에서 마지막 `gha-ci`(`45545487868`)가 실행된 뒤 v2(`b5e692101a`, `hornetmj` `APPROVED`)와 v3(`59b5ba78c3`, `btree.c`-only 재설계)/HEAD(`f1aa700021`)에는 `github-checks`(style/cppcheck 등)만 돌고 `gha-ci`가 돌지 않았다. 머지 전 v3/HEAD 기준 CI 실행과 재승인 확인이 필요하다.

### [TC-1 / Minor -> Major] `vacuum_cost()` 기준 카운터 채취 시점 레이스 — `cbrd_28214.sh:82-91` (`cubrid-testcases-private-ex#5118`)

`vacuum_cost()`는 `printf '%s;\n%s;\n' "$1" "$2" | csql -u dba --no-auto-commit $db` 실행이 끝나 커밋 또는 롤백이 완료된 **뒤에** `a` (`ovf_fixes`)로 `Num_bt_fix_ovf_oids` 기준값을 읽는다. `csql` 프로세스가 종료되고 `cubrid statdump`가 실행되기 전에 백그라운드 vacuum 워커가 이미 커밋/롤백 로그 블록을 처리하기 시작하므로, 대조군(`cm_del`, `DELETE ... COMMIT` 2,000행) 측정 시 `a` 채취 시점에 vacuum 처리가 상당 부분(또는 전부) 선반영된다. 실제로 merge-base `8e052e99c5` 로컬 CTP 실행(`evidence/base-28214/feedback.log`)에서 `rb_upd` 종료 직후 `b=1838211`이던 카운터가 `cm_del`의 `a` 채취 순간 이미 `1850891`(+12,680)까지 증가해 측정값 `cm_del`이 `8,000`이 아닌 `1,320`으로 축소되었다. 부하 변동으로 `a` 이전에 vacuum이 전량 끝나면 `cm_del = 0`이 되어 `if [ "$cm_del" -gt 0 ]` 조건(126, 133행)이 수정 빌드에서도 거짓 `NOK`를 낸다. 수정안: DML/롤백 자체(`rb_upd` `+46,927`)도 `Num_bt_fix_ovf_oids`를 올리므로 `a` 채취 위치만 `csql` 앞으로 옮기는 대신, `csql` 실행 직전부터 `a` 채취 직후까지 별도 읽기 전용 `csql` 세션이 스냅샷을 쥐어 vacuum 시작을 세운 뒤 `settle` 직전에 놓아준다.

### [TC-2 / Nit] 폐기된 v1 접근 방식을 기술하는 파일 헤더 주석 — `cbrd_28214.sh:17-18`

`cbrd_28214.sh` 상단 `Fix.` 주석("A vacuum miss walks only in the job that re-runs an interrupted log block")이 v3(`59b5ba78c3`)에서 폐기된 v1(`f97ac2cfc9`) 설계를 그대로 설명한다. PR HEAD의 실제 수정("첫 overflow 페이지 끝에서 swap 잔여 객체를 확인하고 체인 순회를 제거한다")에 맞춰 주석을 갱신해야 한다.

## JIRA & TC Verification

- `CBRD-28214`: 비유니크 인덱스에서 `DELETE`/`UPDATE` 롤백 시 vacuum이 삭제 로그마다 체인을 첫 페이지부터 순회하던 `CBRD-27973` 회귀를 수정하는 티켓. 관련 PR 본문, 성능 수치(객체당 407~428 -> 3 page fix), debug 크래시-분할 주입 결과와 코드 변경이 부합한다.
- `CBRD-27973`: 선행 PR #8432의 원인/재현 자료(`h2_repro.sh`, `tla-evidence-21c6e635d.patch`) 확인 및 본 리뷰의 크래시-재기동·분할 trace 재현 기반으로 활용했다.
- `cubrid-testcases#4421` (`tc/pr-8714`, `628eec9596`): 변경 파일 없는 빈 draft PR(`files: []`).
- `cubrid-testcases-private-ex#5118` (`tc/pr-8714`, `2cfcc502f0`): `shell/_40_guava/cbrd_28214/cases/cbrd_28214.sh` 1개 파일 신규 추가. 30만 행 단일 키 체인에서 `rb_del`/`rb_upd`/`cm_del` 카운터와 `checkdb -C --check-btree`를 검증하나 `[TC-1]`·`[TC-2]` 수정이 필요하다.

## Existing Comments

| 작성자 | 시점/커밋 | 핵심 내용 | 현 HEAD 상태 |
|---|---|---|---|
| `greptile-apps[bot]` | `f97ac2cfc9` (v1) | `SA_MODE` 부분 블록(`RVVAC_START_JOB` 미기록) 크래시 후 서버 재기동 시 잔여 객체 누락 지적 | v3(`59b5ba78c3`)의 첫 페이지 끝 확인 설계로 해소됨 (`greptile-apps` resolved) |
| `hornetmj` | `f97ac2cfc9` -> `b5e692101a` (v2) | 동일 SA 부분 블록 크래시 결함 확인 및 차단 요청 -> v2 확인 후 `APPROVED` | v3/HEAD(`f1aa700021`)로 설계 변경 후 재리뷰·재승인 대기 중 |

## TLA+ Verification

- Model: `.claude/review/PR-8714/tla/leafswap-first-end` (`OvfDirChain.tla`, `OvfOrder.tla`, `OvfLeftoverInd.tla`, `OvfScanResume.tla`, `OvfDirChainTrace.tla`)
- Run (`RESULT: OK`, zero failed configs, zero unexplained dead expressions): `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/leafswap-first-end-20261125-175932-1215675`
- Checked:
  - 안전성(Safety): `OvfDirChain` (정제 `OrderSpec`, `1,064,087` 생성 / `147,845` 고유, depth 33), `OvfDirChain.miss-cost` (`1,178,671 / 147,845`, depth 33, `MissRemove`에서 `walk_on_miss` 0회), `OvfDirChain.crash-swap` (`156,011 / 34,835`), `OvfDirChain.crash-swap-reuse` (OID 재사용 `NVer=2` + `COMPACT` + `MissRemove`, `6,927,095 / 1,197,253`, depth 40), `OvfDirChain.crash-swap-cap2` (`PageCap=2` 경계 `split_at=MIN(..., num_objects-2)=0`, `384,432 / 96,625`, depth 39), `OvfDirChain.scale-crash-swap` (`8,225,427 / 1,487,815`, depth 41), `OvfDirChain.scale-page-cap-3` (`196,027 / 27,511`), `OvfOrder` (`4,498 / 201`) 및 `scale-4-pages` (`167,025 / 3,460`), `OvfScanResume` 기본(`11,102 / 4,274`)·`crash-keep-last`(`3,339,460 / 1,082,922`, depth 44)·`scale-versions`(`3,886,119 / 1,049,627`, depth 30) 모두 반례 없음.
  - 활성(Liveness): `OvfScanResume.liveness` (`ScanFinishes`, `11,102 / 4,274`, depth 23) 통과.
  - 귀납적 불변(Inductive invariant, Apalache): `OvfLeftoverInd.apalache-indinv` (`--cinit=CInit --length=1`, `MaxP = 4`, 비유계 `Int` OID 도메인, 92s) `PASS` (`IndInv /\ Next => IndInv'`).
  - 변이(Mutant) 10건: `mutant-no-keep-last`(`RetryFindable`), `mutant-no-leftover-check`(`RetryFindable`), `mutant-no-min-split-at`(`NoBad`/`empty_q_sep`), `mutant-no-compact-guard`(`InPageSorted`), `mutant-no-catch-all`/`no-step-back`(`Routable`), `mutant-swap-keep`(`Content`), `mutant-merge-base-walk`(`NoBad`/`walk_on_miss`), `OvfScanResume.mutant-anchor-processed`(`ExactlyOnce`), `OvfScanResume.mutant-resume-blocked`(liveness) 10건 모두 기대 위반으로 차단.
  - 증인(Witness) 6건 + Trace 검증 5건: instrumented HEAD CS(port 1707) 실측 trace 2종(`Direct` depth 4: swap->crash->페이지1 왼쪽 객체 검출->`checkdb rc=0`, `Split` depth 47: swap->crash->1,112 삽입/4회 분할 중 `keep_last=1` 3회(`to_low` TRUE 2회, FALSE 1회)->3,030 객체 전체 `KeyDump` 일치) 수용, 변조 trace 3종(`reject-no-crash`, `reject-wrong-page`, `reject-split-no-keep-last`) 거부.
- Bounds: 유한 탐색은 `NOid <= 6`, `PageCap <= 3`, `DirCap = 2`, 단일 리프 슬롯에 한정하나, `OvfLeftoverInd`가 `MaxP = 4` 체인의 비유계 `Int` OID에 대해 귀납 불변을 검증함. 미모델링: I/O 오류 반환, 유니크 인덱스(`!BTREE_IS_UNIQUE` 제외), checkpoint/HA.
- TLA+ Verdict: `Pass` (수정 전제는 모든 주장 C1..C6을 만족하며 설계 결함 없음).

## Runtime Verification

- Build: HEAD `f1aa700021` (`/home/cubrid/dev/cubrid-worktree/pr8714-review`)
  - `optdebug` (`/home/cubrid/optdebug/CUBRID-pr8714`): `libcubrid.so.11.5` sha256 `e16760a1b068aa6d9f92bc1ab4f66124a913c0d18fb1fcb078da85dcab836fb7`
  - `release` (`/home/cubrid/release/CUBRID-pr8714`): `libcubrid.so.11.5` sha256 `73781e3511a2dadfe4da46400f94ec709398f11965db08a24bf6ff888f65ee42`, `libcubridsa.so.11.5` sha256 `ec831ef1244616b961ce3cd66bde09308743bcf3f11ec19f1bfd45ef935a48ef`
- Fail-before (merge-base `8e052e99c5` optdebug CI tarball, `libcubrid.so.11.5` sha256 `c438ff6e0fa724982da080763ef1f4cbd09b8bb64e84ae82e5d482c41822e0b9`):
  - `just ctp shell _40_guava/cbrd_28214`: `[1] OK, [2] NOK (rb_del=888757), [3] NOK (rb_upd=865199), [4] OK (cm_del=1320)`, 코어 0건.
- Pass-after (HEAD `f1aa700021` optdebug, `PR=8714`, 컨테이너 CTP 1 shard):
  - `just ctp shell _40_guava/cbrd_28214 _40_guava/cbrd_27973 _40_guava/cbrd_27972 _40_guava/cbrd_24094 _40_guava/cbrd_27401`: `RESULT: PASSED (fail=0, total=5 over 1 shards)`, 코어 0건 (`cbrd_28214-1..4` 모두 OK, `cbrd_27401-6 : OK Total pages 114 -> 57`).
- Live crash & miss traces (HEAD 계측 optdebug, CS port 1707):
  - Run 1 (`Direct`): `Swap -> CrashAfterSwap -> FindLeftover(found=1, page=0|4739, purpose=10, fixes=1)` -> `checkdb rc=0`, `idx_cnt=heap_cnt=1915`.
  - Run 2 (`Split`): `Swap -> CrashAfterSwap -> 1,112 AppendOvf + 4 Splits (keep_last=1 3회) -> FindLeftover(found=1, page=0|6215, purpose=10, fixes=1)` -> `checkdb rc=0`, `idx_cnt=heap_cnt=3115`.
  - Run 3 (`Miss`): 롤백 vacuum miss 10회 연속 `FindMiss(purpose=10, fixes=3)`.
