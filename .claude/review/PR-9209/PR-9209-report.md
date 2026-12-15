# PR #9209 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9209](https://github.com/CUBRID/cubrid/pull/9209)
**제목:** [CBRD-28866] Merge long runs already in order instead of sorting them on the normalized key
**작성자:** shparkcubrid
**HEAD SHA:** `73f883eefcd0e89399f9f06799d971187485f527` (develop merge-base `d6a50b19635a`)
**JIRA:** CBRD-28866 (Correct Error, Develop) / 연관: CBRD-28360(회귀 원인), CUBRIDQA-1714(발견 경로)
**TC PR:** CUBRID/cubrid-testcases#5036 (`tc/pr-9209` 5545cb7383) / CUBRID/cubrid-testcases-private-ex#5787 (빈 draft, 변경 없음)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** 엔진 #9209 Approve + Non-blocking 인라인 1건, TC #5036 Approve, private-ex #5787 리뷰 없음(변경 없음)

> **TL;DR** (Non-blocking): 보고자 질의가 develop 대비 instructions 18.6% 줄고 16bb2dccd보다도 5.2% 적으며, 결과와 optdebug 실행에 이상이 없다. `sort_nk_few_runs ()` 주석의 "같은 키는 어느 방향 구간도 끊지 않는다"는 `sort_run_find ()`와 맞지 않아, 같은 키가 이어지는 오름차순 입력(TC Case 3)이 3행짜리 구간 수만 개로 병합된다. 전체 질의 영향은 +0.4~0.7%이다.

## Summary

- **변경 요약**: 정규화 키(normalized key, 정렬 키를 바이트열로 만들어 radix 분배하는 CBRD-28358 정렬) 정렬 전에 이웃 쌍 1024개를 표본으로 비교해, 긴 구간 몇 개로 보이면 그 버퍼를 `sort_run_sort ()`의 구간 병합으로 넘긴다.
- **주요 이슈**: 표본 판정이 같은 키를 세지 않는 근거가 `sort_run_find ()`의 동작과 다르다(Non-blocking 1).
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `src/storage/external_sort.c:3447-3449` - 주석은 같은 키가 어느 방향 구간도 끊지 않는다고 하지만, `sort_run_find ()`는 첫 쌍이 같으면 오름차순으로 정한다.
   ```c
   cmp = (*compare) (start, stop, comp_arg);
   if (cmp > 0) { increasing_order = false; ... }   /* cmp == 0 이면 else: 오름차순 */
   ```
   슬롯에는 레코드가 들어온 역순으로 있다. 그래서 키가 오름차순으로 들어오면서 같은 키가 이어지면, 슬롯에서는 `5,5,5,4,4,4,...`처럼 보인다. 이때 구간마다 첫 쌍이 같은 키여서 오름차순으로 잡히고, 다음 키에서 끝난다. 표본은 내려가는 쌍과 같은 쌍만 보므로(`up == 0`) 긴 구간이라고 판정한다. TC `t_dup`(12만 행, 키당 3행) GROUP BY의 release SA callgrind 결과: head는 `sort_run_find` 37,062회, 비교 함수 646,833회. base는 `sort_nk_sort` 3,851회, 비교 함수 212,411회. 같은 모양을 150만 행(`t_cyc3`, 키 2만 개 x 3행이 25번 반복)으로 키운 release SA instructions:u(2회 동일)는 develop 대비 `GROUP_CONCAT(DISTINCT v)` +0.66%, `ORDER BY k` +0.44%, NO_HASH_AGGREGATE `COUNT(*)` -1.9%이다. 이 수치 때문에 PR 설명의 "develop보다 느려진 질의는 없습니다"는 이 모양에서 맞지 않는다.

## JIRA -> Engine PR

JIRA에 design.md / test.md 첨부는 없다. 기준은 Expected Result 하나다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 정렬 기반 GROUP BY가 16bb2dccd 대비 느려지지 않음 | 보고자 NO_HASH_AGGREGATE COUNT(*) instructions:u: 16bb2dccd 4.761G, develop 5.550G, head 4.515G. 대조 질의(부분 해시): 5.359 / 5.272 / 5.271G. PR 표에서는 GROUP_CONCAT 계열 5개 모두 base 대비 -3.8~-4.1% | 충족 (instructions 기준이고 wall time은 재지 않음) |
| 회귀 원인 CBRD-28360 | PR이 원인 커밋 55ac243fe를 Remarks에 적음 | 충족 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 오름차순 / 내림차순 구간 GROUP BY | #5036 Case 1, 2 (head에서 버퍼 4개 모두 구간 병합으로 넘어감, callgrind) | 통과 |
| 같은 키가 이어지는 구간 | #5036 Case 3 | 통과 |
| 순서 없는 입력(기존 정규화 키 경로) | #5036 Case 4 (head와 base 모두 `sort_nk_sort` 11,337회) | 통과 |
| ORDER BY / DISTINCT / 문자열 키 | #5036 Case 5, 6, 7 | 통과 |

case 1개와 answer 1개가 짝이 맞는다. 헤더 주석에는 `;`가 없다. `evaluate` 문자열 안의 `;`는 answer에 그대로 나오므로 문장 분리와 무관하다. 출력이 정수와 문자열뿐이라 `.answer_cci`가 필요 없다. private-ex #5787은 변경 없는 draft다.

## TLA+ Verification

해당 없음. diff는 `sort_nk_run_sort ()`가 버퍼 하나를 어떻게 정렬할지 고르는 단일 스레드 결정이다. 새로 쓰는 공유 필드는 `sort_param->ovc_tree` 하나다. 병렬 정렬에서는 워커가 자기 `px_sort_param` 복사본에 쓰고, 리더는 `SORT_WAIT_PARALLEL` 뒤에만 OR로 모은다(external_sort.c:4220, 기존 패턴).

## Runtime Verification

- CI 재사용: gha-ci run 49211937808 (head 73f883e, `tc/pr-9209` 5545cb7). sql optdebug에서 `cbrd_28866` ok(5518 ms). sql_by_cci release의 failed.list에도 없다. 실패 목록(plcsql, float_numeric, BINARY charset, shell 5개)에는 정렬 관련 case가 없다.
- 빌드: 모두 gha-ci tarball. head release b0622b57ee47a596, base(d6a50b1963) release f9ecc949d9305927, 16bb2dccd release(run 48707892902) (앞 16자리는 libcubrid.so sha256).
- 경로 확인(callgrind, release SA, head 73f883e 대 base d6a50b1963): 보고자 질의에서 head는 버퍼 47개 모두 구간 병합(`sort_nk_sort` 0회, base 131,795회). TC Case 1, 2, 5, 7도 head에서 `sort_nk_sort` 0회. Case 4는 두 빌드가 같다.
- instructions:u(release SA, parallelism=1, 빌드를 번갈아 2회, 차이 0.05% 이내): 위 JIRA 표와 Finding 1. 전체가 한 방향으로 정렬된 150만 행(키당 3행, 키당 1~7행)은 표본 판정 전 `in_order`로 빠져 head와 base가 같다.
- CS optdebug 서버(head-dbg와 base-dbg, parallelism=8, `parallel workers: 4` 스캔과 `parallel workers: 2` ORDER BY): 정렬 질의 14개(버퍼마다 정렬된 구간과 섞인 구간이 번갈아 오는 40만 행 포함)의 결과 행이 두 빌드에서 0줄 다름. assert와 core 없음. head는 `use_system_malloc=yes`와 `MALLOC_CHECK_=3 MALLOC_PERTURB_=165`로도 같은 결과.
- P53: `just ctp sql _36_guava/cbrd_27801 cbrd_27802 cbrd_27806 cbrd_27807 _37_huckleberry/cbrd_28360`를 head optdebug CI tarball(libcubrid.so sha256 e9799fc8fcada816)과 `PR=9209`로 실행: 6/6 OK, core 0.

## Existing Comments

| 코멘트 | 상태 |
|---|---|
| greptile P2 (4908034859): 고정 간격 표본이 주기적 역전을 놓침 | 73f883eefc에서 쌍 위치를 step 안에서 매번 바꾸도록 고침. 답글은 없음 |
