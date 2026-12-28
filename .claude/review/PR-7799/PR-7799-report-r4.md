# PR #7799 코드 리뷰 보고서 (4차)

**PR:** [CUBRID/cubrid#7799](https://github.com/CUBRID/cubrid/pull/7799)
**제목:** [CBRD-27187] 조인이 있는 GROUP BY 문장에서 group-by-skip 인덱스 스캔 플랜이 후보가 되지 않는 문제 개선
**작성자:** Hamkua
**HEAD SHA:** `dbdbbed58d7be42b7625cb716c7111193685c7ba` (develop merge-base `dd84074ab8`, 리뷰 시점 develop 끝과 같음)
**JIRA:** CBRD-27187 (Sub-task, Develop) / 연관: CBRD-27182(부모), CBRD-27820(PR Remarks의 기존 결함)
**TC PR:** CUBRID/cubrid-testcases#3358 (`tc/pr-7799` `3c121dd5f7`, 마지막 내용 변경 a086a35b89 10-30) / cubrid-testcases-private-ex#3995 (draft, 변경 파일 없음)
**리뷰 일시:** 2026-12-10
**리뷰 결정:** 엔진 PR Approve(draft라 거절되면 같은 본문 Comment) + 4868030344 답글 / TC PR #3358 Comment(재현 case 추가 제안, 사용자 결정 12-10: P19 예외) / private-ex #3995 리뷰 없음

> **TL;DR** (Non-blocking): r3의 세 지적이 모두 풀렸다. 병렬 skip 조인의 틀린 그룹 수는 SF10 네 꼴과 작은 표 재현에서 고쳐진 것을 확인했고, (1)(2)는 parallelism 4와 1에서, (3)은 1에서 skip을 골라 develop보다 빠르다. TPC-H 21개 쿼리의 계획은 develop과 같다. 남은 것은 틀린 결과를 막는 TC가 없다는 것 하나다.

## Summary

- **변경 요약**: LIMIT 없는 조인 GROUP BY skip을 연다. r3 이후 34b71ff81e(병렬 워커 첫 스캔의 NL 배치를 끔), 4636c9920a(병렬로 도는 skip 인덱스 스캔 비용 나눔), fd155ed621(조인 조건 없는 곱에서 skip 계획을 남김), e1bc5616b6(LIMIT일 때만 worst cost)을 더했다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 작성자가 r3 #2 스레드(4868030344)에서 "정렬 비용을 행 수로 매기는 부분"을 빼도 되는지 묻는다. 측정상 빼도 된다는 답을 준다.

---

## Findings

### Non-blocking (should consider)
1. **TC가 병렬 skip 조인의 heap inner 경우를 다루지 않는다** (`sql/_36_guava/cbrd_27187/cases/join_groupby_skip.sql`).
   - 34b71ff81e가 고친 틀린 결과는 작은 표에서도 재현된다. `ta(id pk, k, bid)` 200,000행(`idx_k(k)`, 그룹당 4행), `tb(id pk, x)` 2,000행.
   - SQL: `SELECT COUNT(*), SUM(cnt) FROM (SELECT /*+ ORDERED USE_NL PARALLEL(4) */ a.k, COUNT(*) cnt FROM ta a FORCE INDEX (idx_k), tb b WHERE b.id = a.bid AND b.x <> 'z' GROUP BY a.k) t;`
   - 서버에 `parallel_scan_page_threshold=32`(CTP test_mode가 서버에 거는 값)만 주면 워커 2개로 돈다. 34b71ff81e를 뺀 release 빌드에서는 49,913 / 49,922 / 49,921 / 49,924 / 49,922로 나온다. 정답은 50,001이다. head release에서는 50,001이다.
   - 지금 TC의 Case 1~8은 병렬로 돌지 않는다. 그래서 이 수정이 되돌려져도 TC는 잡지 못한다.
2. **JIRA 본문이 지금 구현과 다르다.** Implementation에 "실행기와 XASL 생성 경로는 변경하지 않는다"고 적혀 있다. 그런데 이 PR은 `qexec_nl_batch_arm ()`을 바꾸고 skip 스캔 비용에 병렬 할인을 준다. 작성자 JIRA 댓글(12-10)은 1번만 설명한다.

### Questions for the author
- 없음. 작성자가 물은 정렬 비용 질문에는 Step 6에서 답한다. 4636c9920a와 fd155ed621만으로 (1)(2)(3)이 빠른 쪽을 고른다. 정렬 비용을 바꾸면 GROUP BY가 있는 모든 계획이 흔들린다. 그러므로 빼는 데 동의한다.

## JIRA -> Engine PR

기준: Expected Result가 JIRA 재현 조건에서 성립하고, design 변경이 구현되고, 미정 항목이 풀렸는가. JIRA에 첨부(`design.md`/`test.md`)는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1 조인 GROUP BY의 인덱스 순서 계획이 후보로 남고, 고르면 skip GROUP BY와 정렬/temp가 사라짐 | (1)(2) p4/p1, (3) p1에서 `skip GROUP BY`, trace `GROUPBY hash: false, sort: false` | 충족 |
| AC2 순서를 지키지 않는 조인은 후보 없음, outer join 결과 같음 | TC Case 3~7, CTP 73건 OK | 충족 |
| AC3 TPC-H Q01~Q22 결과/계획/wall 회귀 없음 | Q15를 뺀 21개 계획이 p4, p1 모두 develop과 같음(no-execute plan 비교). Q15는 view를 만들어야 해서 공용 DB에서 보지 않음 | 부분(Q15 미확인) |
| Implementation "실행기는 변경하지 않음" | 34b71ff81e가 실행기를 바꿈(사용자 12-08 결정으로 이 PR에서 고침) | 부분(Finding 2) |

## TC PRs

기준: PR 검증 항목과 JIRA 시나리오가 TC PR에 있는가. #3995는 변경이 없어 따로 보지 않는다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 1행 곱 + USING INDEX에서 skip | #3358 Case 1 | 충족 |
| inner join 사슬, left outer join | Case 2, 3 | 충족 |
| hash join, right outer, 파티션/계층 inner, ROWNUM은 정렬 | Case 4~8 | 충족 |
| 힌트 없는 곱에서 비용으로 skip 선택(fd155ed621) | 없음. 작은 표에서는 비용이 달라 TC로 고정하기 어렵다 | 해당 없음 |
| 병렬 skip 조인 + heap inner의 그룹 수(34b71ff81e) | 없음 | 미충족(Finding 1) |

TC 파일: 바뀐 case마다 answer가 있고 header 주석에 `;`가 없다. 판정: 부분.

## TLA+ Verification

해당 없음. 34b71ff81e는 워커가 자기 XASL clone의 `gby_skip_state`를 보고 자기 NL 배치를 켜지 않는 결정이다. 리더나 다른 워커와 함께 쓰는 상태, 순서는 바뀌지 않는다. 나머지 커밋은 optimizer 비용과 계획 선택이다.

## Runtime Verification

- 빌드(로컬, el6 sysroot GCC 4.4.7): PR head release `48764d3bd30e`, develop `dd84074ab8` release `f57171f96f92`, PR head optdebug `0c652718301d`.
- 성능 서버: perf-node0 run `20261210-172037-248`, 표준 conf(`data_buffer_size=12G`), parallelism 4와 1. 다른 노드 예약 없음. 쿼리마다 서버를 새로 띄우고 cold 1 + warm 2. develop/PR을 번갈아 3벌 돌렸다. warm 6번의 중앙값(초)이고, 결과는 모두 develop과 같다.

  | SQL | p4 develop -> PR | p1 develop -> PR |
  |---|---|---|
  | (1) orders o_custkey, 그룹당 15행 | 4.57 -> 1.94 (skip) | 15.76 -> 8.88 (skip) |
  | (2) lineitem l_orderkey, 그룹당 4행 | 19.48 -> 13.03 (skip) | 58.66 -> 41.05 (skip) |
  | (3) customer c_custkey, 그룹당 1행 | 0.83 -> 0.82 (둘 다 정렬) | 1.66 -> 1.43 (skip) |

  (2) develop의 warm 2번째 실행에는 ioread 128~4,840이 있다. GROUP BY 정렬의 temp 읽기이고, ioread 0인 첫 warm과 시간 차이는 1% 안이다.
- 계획 비용(PR, p4): (1) skip 2,010,416 < develop 정렬 2,134,306, (2) 8,042,579 < 8,573,731. p1: (3) skip 402,809 < 427,557.
- 정답(PR, p4, 강제 skip): dheap 2,000,000 x3, ps1skip 305,247 x3, lp1skip 305,085 x2, 3중 조인 dheap3(nation inner도 heap 조회) 2,000,000 x3(develop 2,000,000). 모두 `parallel workers: 4`.
- 작은 표 재현(로컬 CS, Finding 1): 34b71ff81e를 뺀 release는 임계값 1에서 워커 4개, 5/5 틀림(49,911~49,924). 32에서는 워커 2개, 5/5 틀림. head release는 임계값 1에서 5/5 50,001, 32에서 1/1 50,001이다. head optdebug CS는 임계값 1에서 3/3 50,001이고 server err 로그에 assert가 없다.
- CTP: `just ctp sql` 7 dirs(`_36_guava/cbrd_27187, 27664, 27685, 27728, 28032`, `_31_cherry/issue_22162_more_json_functions`, `_33_elderberry/cbrd_24042/cbrd_26263`), PR optdebug, `tc/pr-7799` `3c121dd5f716`, run `sql-20261210T082340Z-1179549`: fail=0 / 73.
- gha-ci: 이 head에 빌드/테스트 run이 없다(P40, 판정 근거 아님).

## Existing Comments

| 스레드 | 내용 | 처리 |
|---|---|---|
| 4837243076 (r3 #1) | 작성자 답 4867982834, 34b71ff81e | 확인함, 답글 불필요 |
| 4837243087 (r3 #2) | 작성자 답 4868030344, 정렬 비용 부분을 빼도 되는지 질문 | 이 스레드에 답글 |
