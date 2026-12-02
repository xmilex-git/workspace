# PR #8663 코드 리뷰 보고서 (2차)

**PR:** [CUBRID/cubrid#8663](https://github.com/CUBRID/cubrid/pull/8663)
**제목:** [CBRD-28181] Fold a hash GROUP BY's evicted groups by partition instead of sorting them, skip the group sort where its order cannot reach the result, and count a sort GROUP BY's DISTINCT values in memory
**작성자:** shparkcubrid
**HEAD SHA:** `615d10946b` (develop merge-base `030b650ff7`; 1차 리뷰 `1d41976a2f`)
**JIRA:** CBRD-28181 (Improve Function/Performance, 첨부 v2: `design_v2.md`, `test_v2.md`) / 연관: CBRD-28183
**TC PR:** CUBRID/cubrid-testcases#4359 (`tc/pr-8663` `73b50708d`) / CUBRID/cubrid-testcases-private-ex#5053 (`133e2cba3`)
**리뷰 일시:** 2026-11-24
**리뷰 범위:** 1차처럼 넘침(spill)과 파티션 접기를 깊게 보고, 1차 뒤의 커밋 `615d10946`(접기 순서)과 TC 두 PR 을 본다. g_order_free, COUNT(DISTINCT) 메모리 경로, 병렬 merge 보완은 CI 와 다른 리뷰(beyondykk9 Approve 1d41976a2, HyunukLee Approve 615d10946)에 기댄다.
**리뷰 결정:** 엔진 #8663 Approve, testcases #4359 Approve, private-ex #5053 Approve (본문 없음)

> **TL;DR** (Non-blocking): 1차 뒤 HyunukLee 가 찾은 첫 행 차이(활성화 전 퇴출분이 파티션 목록 뒤에 붙음)를 `615d10946` 이 고쳤다. 활성화 전 퇴출분을 먼저 나누고 파티션 목록을 `qfile_connect_list ()` 로 그 뒤에 잇는다. 양쪽 목록 모두 `QFILE_FLAG_NO_MEMBUF` 로 열려 연결의 전제를 지키고, 9,000 행 실행에서 파티션 경로의 첫 행 합이 develop 과 같았다.

## Summary

- **변경 요약 (1차 뒤)**: `615d10946` — 접기에서 활성화 전 퇴출분을 새 목록으로 먼저 나누고, 파티션의 rows/partials 목록을 `qexec_gby_spill_link ()` 로 뒤에 잇는다. 함수 헤더 주석 세 곳을 제자리로 옮겼다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## JIRA -> Engine PR

기준: `design_v2.md` S1 과 `test_v2.md`(11-23). 범위 밖 항목(S2, S3, 병렬 merge)은 1차와 같이 CI 에 기댄다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| S1: 퇴출분이 되돌아올 때만 64개 파티션에 쓰고 파티션마다 접음 | `qexec_gby_spill_check`/`group`/`table`, trace `r9000` (Activate, Spill 427, Link 64) | 충족 |
| S1: 켜기 전 퇴출분은 파티션으로 나눠 넣음 | `615d10946` 이 먼저 나눈다(`SplitLeft` 1,024 partial) | 충족 |
| 결과(그룹·집계)가 develop 과 같음 | CI sql·shell, 9,000·200,000 행 비교(아래) | 충족 |
| 그룹의 첫 행이 develop 과 같음 | `615d10946`, private-ex Case 6, TLA+ `FirstTuple` | 충족 |
| 1차 측정(포기 검사 develop 그대로) | 1차 COMMENT 6016760867, 작성자가 v2 "넣지 않은 것" 표에 반영 | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| ORDER BY 가 CAST 된 키인 경우(1차 xasl_generation 지적) | #4359 Case 13 | 통과 |
| LIMIT 이 있으면 그룹 순서 유지(HyunukLee: 문턱이 커서 0행) | #4359 `73b50708d`: Case 6 문턱 1130 (6806행), Case 12 문턱 1100 + `sum(id)` (2069행) | 통과 |
| 로컬 `csql.err` 커밋(HyunukLee) | `73b50708d` 에서 지움 | 통과 |
| 파티션 접기 뒤 그룹의 첫 행 | #5053 Case 6 (32K, 직렬, 첫 행 합 = 그룹별 `min(id)` 합, `hash merge partitions:` 확인) | 통과 |

파일 검토: #4359 의 기존 답안 5개(`cbrd_27731_*`, `cbrd_27404`, `cbrd_27727`, `cbrd_28031_covered`)는 trace 줄만 바뀐다. #5053 의 `cbrd_27863.sh` 는 develop #5063 과 내용이 같다(develop merge).

## TLA+ Verification

TLA+ 검증: 통과 — `.claude/review/PR-8663/tla/spill-fold/`
- 속성: C1 equivalence(그룹과 집계가 develop 과 같음, PR Purpose) TLC 통과 / C2 equivalence(그룹의 첫 행이 그 키의 첫 행, `615d10946`·HyunukLee 4673340987) TLC 통과. IndInv 귀납성: TLC inductive(상태가 입력 재생과 같음, Apalache 는 `Seq` 를 받지 않음). TLAPS 요청 없음.
- 결함: 없음
- mutant: 3개 모두 위반 검출(partitions-first = 1차 head `1d41976a2`, table-first, drop-leftovers) / 살아남은 mutant: 없음
- 경계: 6행·3키·표 2그룹·첫 재생성에 켬; scale 7행·4키·두 번째 재생성; 파티션 2개(코드 64개는 키를 더 흩을 뿐). 모델 범위는 직렬 spill 과 접기 순서다.
- trace validation: 수용 1건(9,000행 2,954 사건: 퇴출 1,024 -> Activate -> 파티션 퇴출 154·표 그룹 -> SplitLeft -> Link 64, 이어 두 번째 문장의 해시 GROUP BY), 거부 3건. `615d10946b` + TLATRACE, optdebug, SA, `max_agg_hash_size=32K`.
- 반례: 없음. 첫 기록에서 trace 가 갈라진 자리는 모델의 빈틈이었다: `tuple_count == 0` 인 그룹은 첫 행만 쓰고 partial 항목을 쓰지 않는다(`qexec_gby_spill_group ()`). 사건에 `partial=` 을 더해 다시 기록했다.
- `RESULT: OK` (11 cfgs, run `.git_ignored_dir/scratch/tla/spill-fold-20261124-141228-1823944`)

## Runtime Verification

- CI run 45321972986 (`615d10946b`): build debug·release, sql(`tc/pr-8663` `73b50708d`), medium, sql_by_cci 통과. shell(`133e2cba3`) 실패 1건 `cbrd_27780` (알려진 간헐 실패), `cbrd_28181.sh` 통과.
- develop 대조(merge-base `030b650ff` optdebug 복사본, `max_agg_hash_size=32K`, SA): 9,000행(head 는 계측 빌드)과 200,000행(head 는 CI optdebug 타볼)에서 develop·head 모두 첫 행 합 1942314 / 800그룹. 6,000행은 develop·head 모두 2802270 (파티션이 켜지지 않는 develop 경로라 같다).
