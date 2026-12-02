# PR #8440 코드 리뷰 보고서 (5차 최종)

**PR:** [CUBRID/cubrid#8440](https://github.com/CUBRID/cubrid/pull/8440)
**제목:** [CBRD-27351] Share one materialization when the same view is referenced multiple times in a query
**작성자:** jihyekim-0
**HEAD SHA:** `bf4eaa4b25459d74c2e9059954c34c2e07ebf80b` (develop merge-base `ba4bddb8d46e7008abf6b32424124ed770e60acb`, 4차 `aa5caea890` 이후 `8e2d969e0e` + `ea482f3e26` + `bf4eaa4b25` 3커밋 증분)
**JIRA:** [CBRD-27351](https://jira.cubrid.org/browse/CBRD-27351) (Improve Function/Performance, Analysis) / 연관: [CBRD-28390](https://jira.cubrid.org/browse/CBRD-28390) (Correct Error, Open), [CBRD-28489](https://jira.cubrid.org/browse/CBRD-28489) (develop 기원 `px_scan_task` 분리)
**TC PR:** [CUBRID/cubrid-testcases#4075](https://github.com/CUBRID/cubrid-testcases/pull/4075) (`tc/pr-8440` `5a4ed4a343`, OPEN) / [CUBRID/cubrid-testcases-private-ex#4781](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/4781) (`tc/pr-8440` `7e1bbe567b`, OPEN, 4차 승인 유지)
**리뷰 일시:** 2026-11-30 (4차 보고서/코멘트는 `bak/`에 보관)
**리뷰 결정:** 엔진 PR #8440 `APPROVE` ([6107771406](https://github.com/CUBRID/cubrid/pull/8440#pullrequestreview-6107771406), `bf4eaa4b25`), Public TC PR #4075 `APPROVE` ([6107771617](https://github.com/CUBRID/cubrid-testcases/pull/4075#pullrequestreview-6107771617), `5a4ed4a343`), Private TC PR #4781 변경 없음 (4차 `APPROVE` `6104279715` 유지)

> **TL;DR** (Approved): `8e2d969e0e`와 `ea482f3e26`이 4차 리뷰 F1/F2와 `shparkcubrid`의 `gv_cs` 공유 누락을 해소했고, `shparkcubrid`가 보고한 `use_hash` 4중 참조 뷰 크래시(`px_query_executor::run_jobs ()`의 `m_has_job` 미초기화)와 CTE 자식 executor의 워커 에러 전파 누락(`m_interrupt_p`/`m_error_messages_p` 분리)을 `bf4eaa4b25`로 직접 수정·푸시했다. `bf4eaa4b25` 기준 optdebug/release 빌드, `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` CS 스모크, 그리고 `#4075`(`5a4ed4a343`) 대상 컨테이너 CTP `sql`(193/193) 및 `sql_by_cci`(5/5)가 모두 통과했다.

## Summary

- **변경 요약**: `8e2d969e0e`는 `PT_TYPE_OBJECT` + analytic 컬럼 위치 보정과 `ORDER BY` 위치 키 복사 시 `item->next` 분리를 반영했다. `ea482f3e26`은 `mq_share_pass_view ()`를 추가해 단일 파생 테이블만 남는 병합 경로에서 `orig_view`를 넘기도록 했다. `bf4eaa4b25`는 `px_query_executor::run_jobs ()`에서 `m_job` 실행 전 `m_has_job = false; m_job = job ();`을 초기화하고, `m_interrupt_p`/`m_error_messages_p`를 root executor 소유 공유 포인터로 통합하며 root `run_jobs ()` 미실행 오류 시 `~query_executor ()`에서 트랜잭션·PL 세션 인터럽트를 정리하도록 수정했다.
- **주요 이슈**: 없음 (`shparkcubrid` 크래시 `#6106054560` 및 `r4734631802` 모두 해소).
- **확인 필요 사항**: 없음 (develop 인접 충돌 및 CI 재실행은 작성자/리뷰어 측에서 별도 처리).

---

## Findings

없음

## JIRA -> Engine PR

| 기준 (출처) | 근거 (`bf4eaa4b25` vs `ba4bddb8d4`) | 판정 |
|---|---|---|
| 같은 뷰 다중 참조 1회 구체화 및 결과 불변 (`CBRD-27351`) | 4차 F1/F2(`8e2d969e0e`) 및 `gv_cs` 병합 파생 테이블 공유(`ea482f3e26`) 반영, `shparkcubrid` `cv_lj` 4중 참조 및 뷰 없는 동일 형태 모두 optdebug/release에서 2199행 정상 반환(`bf4eaa4b25`), 컨테이너 CTP `sql` 193/193·`sql_by_cci` 5/5 통과 | 충족 |
| pushdown/비결정/부질의 결과캐시 분리 및 메모리·에러 안전성 (`CBRD-27351`) | `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` CS 스모크 `rc=0`, 워커/CTE 에러 전파 프로브 A/B/C/D 모두 `-539` 정상 반환 | 충족 |
| 병렬 스캔 worker의 CTE 오답 수정 (`CBRD-28390`) | 컨테이너 CTP `sql`/`sql_by_cci` `_36_guava/cbrd_28390` 포함 전건 통과(`fail=0, cores=0`) | 충족 |

**판정: 충족**

## TC PRs

| 시나리오 | 근거 (`#4075` `5a4ed4a343`, `#4781` `7e1bbe567b`) | 판정 |
|---|---|---|
| 4차 요청 회귀 TC (`R15`, `S24`) 및 추가 공유/비공유 TC (`S25`-`S30`, `N13`-`N14`) | `#4075` `5a4ed4a343` 변경 5개 디렉터리(`_36_guava/cbrd_27351`, `_36_guava/cbrd_28126`, `_36_guava/cbrd_28390`, `_13_issues/_21_2h`, `_13_issues/_26_2h`) 대상 컨테이너 CTP `sql` 193/193 (`sql-20261130T061136Z-2009878`) 및 `sql_by_cci` 5/5 (`sql_by_cci-20261130T061138Z-2010182`) 모두 `fail=0, cores=0` | 통과 |
| `QUERY_CACHE` shell TC (`CBRD-27351`) | `#4781` `7e1bbe567b` 변경 없음 (4차 리뷰 `6104279715` `APPROVE` 유지) | 통과 |

**판정: `#4075` `APPROVE`, `#4781` 기존 승인 유지**

## TLA+ Verification

- **판정: 건너뜀 (사용자 명시 요청)** -- 이번 5차 증분 리뷰에서는 사용자 지시("tla는 건너뛰어")에 따라 Step 3d 재실행을 생략했다.
- **직전(4차) 기준선**: [ShareGroupProducer/MAP.md](file:///home/cubrid/dev/workspace/.claude/review/PR-8440/tla/share-group-producer/MAP.md) (`share-group-producer-20261130-034634-555760`), [PxScanCteClone/MAP.md](file:///home/cubrid/dev/workspace/.claude/review/PR-8440/tla/px-scan-cte-clone/MAP.md) (`RESULT: OK` 14/14).

## Runtime Verification

- **수정 전 재현 (`ea482f3e26`, optdebug `libcubrid.so.11.5` sha256 `3bc00995c110...`)**:
  - `probe_shpark_crash.sql` (`cv_lj` 4중 참조 + `/*+ use_hash */`): `thread 1914257`·`1914349`의 `xasl : 11` 이중 동시 실행으로 `cub_server` 종료.
  - `probe_worker_err_c.sql` (`CTE_PROC` 자식 executor가 워커 task를 먼저 생성한 뒤 `UNION_PROC` 워커에서 `-539` 발생): 루트 executor가 `-539`를 놓치고 `-4 (Has been interrupted)` 반환 및 `pl_session (interrupted): 3` 잔류.
- **수정 후 빌드 (`bf4eaa4b25`)**:
  - `optdebug`: `libcubrid.so.11.5` sha256 `4c058b5dba8b38d24eabf37cd7729e465113353d3d9285b9725b51c4e1f25a83`, `OPTDEBUG_RC=0`, `astyle` 변경 없음.
  - `release`: `libcubrid.so.11.5` sha256 `106323b5ab35d9b2ce9012048dee8dab3622fb9dd709fe065c5414382d80621c`, `RELEASE_RC=0`.
- **수정 후 라이브 CS 스모크 및 메모리 검증 (`bf4eaa4b25`)**:
  - `optdebug` 일반 및 `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`: `probe_shpark_exec.sql` 각 5/5 `2199`행, `probe_noview_crash.sql` 각 5/5 `2199`행, 워커/CTE 에러 전파 프로브 A/B/C/D 모두 `-539 Attempt to divide by zero` + 후속 질의 `1` 정상, `probe_f1_f2`/`probe_extra` `rc=0` errors=0, 서버 로그 assert/fatal/malloc 오류 0건.
  - `release` CS 스모크: `probe_shpark_exec.sql` 3/3 `2199`행, `probe_noview_crash.sql` 3/3 `2199`행, 프로브 C/D 모두 `-539` + 후속 질의 `1` 정상.
- **컨테이너 CTP (`bf4eaa4b25` optdebug + `tc/pr-8440` `5a4ed4a343b9`)**:
  - `just ctp sql _36_guava/cbrd_27351 _36_guava/cbrd_28126 _36_guava/cbrd_28390 _13_issues/_21_2h _13_issues/_26_2h`: `RESULT: PASSED (fail=0, total=193 over 2 shards)`, `cores=0`, run `sql-20261130T061136Z-2009878`.
  - `just ctp sql_by_cci _36_guava/cbrd_27351 _36_guava/cbrd_28126 _36_guava/cbrd_28390`: `RESULT: PASSED (fail=0, total=5 over 1 shards)`, `cores=0`, run `sql_by_cci-20261130T061138Z-2010182`.
