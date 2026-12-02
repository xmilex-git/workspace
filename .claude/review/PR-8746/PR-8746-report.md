# PR #8746 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8746](https://github.com/CUBRID/cubrid/pull/8746)
**제목:** [CBRD-28215] A nested-loop SEMI/ANTI join, or a join after a SEMI join, whose inner is a class hierarchy (ALL superclass) scans only the last class per outer row
**작성자:** shparkcubrid
**HEAD SHA:** `debc9b9061014ab5403be9a23c4a94ee282d53bc` (develop merge-base `a5819390d35000481e6899bf4910bbf0828dd241`)
**JIRA:** CBRD-28215 (Correct Error, Develop) / 연관: CBRD-27493, CBRD-27866, CBRD-27928
**TC PR:** [CUBRID/cubrid-testcases#4455](https://github.com/CUBRID/cubrid-testcases/pull/4455) (`tc/pr-8746` `fb19633024bcfed9d280d2fd080584e72d2487bd`) / CUBRID/cubrid-testcases-private-ex#5156 (빈 draft `3819b7c01736`)
**리뷰 일시:** 2026-11-26 (Round 2 재리뷰)
**리뷰 결정:** 엔진 PR Approve / TC PR #4455 Approve / #5156 검토 불필요

> **TL;DR** (Approve): `debc9b906`이 추가한 `qexec_start_class_spec_scan`이 `qexec_next_scan_block`의 slow path 진입과 클래스 전환 시 `S_INDX_SCAN` 상태를 `scan_reset_scan_block`으로 초기화해 Round 1의 `SIGABRT`와 행 누락이 사라졌으며, TC #4455 `Case 8`(`fb1963302`)과 Remarks 보완도 일치한다.

## Summary

- **변경 요약**: `XASL` (컴파일된 실행 계획 노드 트리)의 `spec_list` (접근 명세 연결 목록)가 2개 이상인 `ALL` 계층 inner에 대해 바깥 행마다 첫 클래스로 되감고, `qexec_start_class_spec_scan` (`src/query/query_executor.c:11712-11731`)이 `qexec_next_scan_block` (`11838`, `11883`)에서 `S_INDX_SCAN` (B+tree 인덱스 스캔 상태)을 재개할 때마다 `scan_reset_scan_block`을 호출하도록 보완했다.
- **주요 이슈**: 없음 (`optdebug` (assert 활성화 debug 빌드) 로컬 CS 검증, `use_system_malloc=yes` 스트레스, CI `45748441331`, TLA+ `RESULT: OK` 모두 통과).
- **확인 필요 사항**: 없음 (Round 1 Blocking 1건과 Non-blocking 2건 모두 `debc9b906` / `fb1963302` / PR Remarks에서 해소됨).

---

## Findings

없음

## JIRA -> Engine PR

CBRD-28215는 `ALL 상위클래스`가 바깥 행마다 구동되는 NL `SEMI`/`ANTI` 및 `SEMI` 뒤 조인의 inner일 때 첫 클래스로 되감기지 않는 결함을 수정 대상으로 한다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: Case 1 (ALL ANTI -> 0행) | local `cbrd_28215` / CI `45748441331` base(2,4,11) -> head(11) 수정 | 충족 |
| Expected Result: Case 2 (SEMI 뒤 조인 -> 240, trace readrows > 0) | local `cbrd_28215` Case 6(`120`->`240`) 및 `probe_1ab_follow.sql`(`11/11`행) | 충족 |
| Expected Result: 인덱스 inner (`S_INDX_SCAN`) 동작 | `debc9b906` CI `optdebug`에서 커버링 `iso2_1a_hp` 6/6행, 비커버링 `iso2_1c` `SIGABRT` 해소(`5/1`행), TC `Case 8`(`277`/`23`/`2810`/`397`) 통과 | 충족 |
| 관련 이슈 (`CBRD-27493`, `CBRD-27866`, `CBRD-27928`) | 파티션 전용 되감기 및 인덱스 전환 리셋 패턴을 `spec_list`에 적용, `CBRD-27928`(정렬)은 별건 | 충족 |

## TC PRs

`fb1963302`에서 Case 3 설명을 `"few rows, so the plan may read the heap"`으로 바로잡고 `ia`/`ib`/`ic` 각 5000행 기반 `Case 8`(`sql/_36_guava/cbrd_28215/cases/cbrd_28215.sql:131-165`, `--@queryplan` 포함, 주석 `;` 없음, `cbrd_28215.answer` 459줄)을 추가했다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| ANTI / SEMI (`NOT EXISTS`, `NOT IN`, `EXISTS`, `IN`) | #4455 Case 1, 2 (`gha-ci` `45748441331` `sql`/`sql_by_cci` 통과, 로컬 CS 통과) | 통과 |
| 인덱스 inner ANTI / SEMI (`S_INDX_SCAN`) | #4455 Case 8 (`ia`/`ib`/`ic` 5000행 동일 인덱스명 `ix_k`, `(covers)`, `i.v = 3`, `NO_COVERING_IDX` 플랜 및 `277`/`23` 일치) | 통과 |
| 빈 heap / 전체 빈 클래스 / 3단 계층 / `EXCEPT` / DML | #4455 Case 4, 5, 7 (`gha-ci` `45748441331` 및 로컬 `use_system_malloc=yes` 통과; `CREATE TABLE`은 non-NULL `HFID` (힙 파일 식별자) 할당) | 통과 |
| `SEMI` 뒤 `INNER` / `LEFT` 조인 (테이블 & 인덱스 inner) | #4455 Case 6 및 Case 8 (`2810`/`397`, `USE_NL` = `USE_HASH` 일치) | 통과 |
| `SEMI` 뒤 조인 `PARALLEL(4)` | PR 본문 Remarks를 `"inner가 여러 클래스라 병렬 스캔은 꺼지고 직렬 실행"`으로 정정 (`px_scan_checker.cpp:604-608` 일치) | 통과 |

## TLA+ Verification

TLA+ 검증: 통과 - `.claude/review/PR-8746/tla/class-hier-walk` (`RESULT: OK`)
- 속성: C1 `InvNoIndexAssert`, C2 `InvOutputExact`, C3 `InvNoDupEmit`, C4 `InvMemoSound`, C5 `InvReentryIdempotent`, C6 `InvClassOrderAndEmptySkip` 모두 `debc9b906` 모델(`AllowIndex = TRUE, Mutant = "none"`)의 TLC(`295808/256896` states, depth `35`) 및 liveness(`295808/256896` states)와 Apalache `IndInv`(`apalache` `23s`) 통과 (`TLAPS 요청 없음`)
- mutant: 9개(`base`, `memo_each_class`, `no_bts_reset`, `no_cov_reset`, `no_empty_skip`, `no_kl_reset`, `no_latch_clear`, `no_null_reentry_guard`, `r1_no_index_reset`) 모두 위반 검출 / 살아남은 mutant: 없음
- 경계: `NC=2, NR=2, NK=2, NExec=2`, scale `NC=3, NR=2, NK=2, NExec=1` (`1549312/1332352` states, `45s`); `IndInv` 귀납성은 Apalache로 `CInit`(`NC=2, NR=2, NK=2, NExec=1, Mutant="none"`) 검사 통과; liveness는 TLC 경계 안에서만 확인
- trace validation: 수용 6건(`semi`, `anti`, `follow`, `empty`, `reopen`, `index_cov` `20/20` states — `NextBlock(1->2)` `kl=1 cov=0 bts=0` 후 `Match(spec=2)` `3/3`행), 거부 3건(`reject-r1-hole` Round-1 `kl=0` 회귀 거부, `reject-swap`, `reject-empty-enter`); 계측 `optdebug` `debc9b9061014ab5403be9a23c4a94ee282d53bc` (`libcubrid.so.11.5` sha256 `5d1a33296ae77da7c50955b3bd6b96fb5b6190adf4789a783f22287d3e717dc7`). 미도달 분기 `MemoReplayStep`/`MemoDrop`(소규모 테이블 `XASL_NO_MEMOIZE`)과 `hasHeap=FALSE`(`CREATE TABLE` 시 non-NULL `HFID`)는 `MAP.md`에 근거 기록
- 반례: 없음

## Runtime Verification

- **gha-ci (run `45748441331`, PR head `debc9b9061014ab5403be9a23c4a94ee282d53bc`, TC `fb19633024bcfed9d280d2fd080584e72d2487bd`)**: `build (debug)`, `build (release)`, `medium / shard medium 00` 통과. `cbrd_28215.sql`은 `sql / shard sql 09`와 `sql_by_cci / shard sql_by_cci 09`에서 통과했고, 나머지 실패는 Round 1(`9cf692a08`, run `45583367470`)부터 존재한 기존 base skew/flake(`sql`/`sql_by_cci` shard 03/09, `shell` shard 20/36)다.
- **로컬 CS 차분 및 메모리 안전 검증 (`debc9b906` 무수정 CI `optdebug` tarball `libcubrid.so.11.5` sha256 `06b73a948e217237584ef8370bfa67e611c43c917373b9fa398fb2a56a75ca18`)**: `probe_isolated2.sql`(`iso2_1c` 비커버링 `INDEX SCAN` `5`행/`1`행, `SIGABRT` 0건), `probe_234.sql`(커버링 `iso2_1a_hp` `6`행/`6`행), `probe_1ab_follow.sql`(`FOLLOWING JOIN` `11`행), `probes_cmp.sql` 15개 `USE_NL` = `USE_HASH` 쌍 모두 일치. `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`로 TC #4455(`cbrd_28215_r2.sql` Case 1~8)와 `probes_cmp.sql` 오류 0건, 코어덤프 0건 통과.
