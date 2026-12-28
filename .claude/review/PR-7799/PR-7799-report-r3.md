# PR #7799 코드 리뷰 보고서 (3차)

- 대상: CUBRID/cubrid#7799 head `d10bb7d5b249fc89ef18fc6c0c1da9c4164a37b1` (draft, 11-03 커밋). r2 Approve 5731827269는 584db050fe에 서 있다.
- 계기: 작성자가 JIRA 댓글 4780615에서 머지하지 않고 닫자고 제안했다. 사용자 결정(2026-12-08): 닫지 말고 이 PR에서 고친다.
- 근거 자료: `cbrd27187-skip-1208/report.md`(측정, 원인 후보). 원본은 perf-node0 run `20261208-140836-248`(`~/perf-run-out/20261208-140836-248/`)이다.

## TL;DR

Request changes. develop `328cd2326e`에 merge한 빌드에서 LIMIT 없는 병렬 skip 조인이 틀린 결과를 낸다. 안쪽이 heap 조회일 때 그룹 수가 적게 나오고 실행마다 다르다. 빠른 꼴(o2, l1)은 있지만 PR의 비용 계산은 그 꼴을 고르지 못한다.

## Findings

### Blocking
1. **병렬 skip 조인 + heap inner에서 그룹 수가 틀린다.**
   - 재현(SF10, parallelism=4):

     | 쿼리 | PR 결과 | 정답 | 맞게 나오는 경우 |
     |---|---|---|---|
     | dheap | 1,999,804 / 1,999,840 / 1,999,840 | 2,000,000 | NO_PARALLEL_SCAN, LIMIT, develop |
     | ps1skip | 305,242~305,245 | 305,247 | 같음 |
     | lp1skip | 305,083~305,085 | 305,085 | 같음 |

   - SUM은 맞다. 안쪽이 covered(pk_nation)인 o2와 l1은 맞다.
   - 원인 후보(계측 빌드로 확정하지 않음): `qexec_nl_batch_arm_worker`가 `qexec_nl_batch_arm`의 group-by-skip 예외를 건너뛴다(`outer_is_root=false`). 이 배치 조인은 CBRD-28032(#8627, develop 11-26)에서 들어왔고, PR head에는 없다(static 확인). r1, r2의 adhoc 13 cases가 맞았던 이유이기도 하다.
   - inline: `src/optimizer/query_planner.c:13345` (RIGHT).

### Non-blocking이지만 이 PR에서 다룰 것 (사용자 결정)
2. **skip 조인 비용**: 병렬 할인과 정렬 비용이 빠져 있다.
   - p4: 정렬 계획은 ÷2된다. skip 조인은 outer가 iscan이라 `qo_scan_runs_parallel`(PR head 5844)이 false를 돌려줘서 할인을 받지 못한다.
   - GROUP BY 정렬은 15M 행에 52,153으로 매겨진다(CBRD-27728).
   - 결과: o2는 PR 비용으로 2,138,231(정렬) 대 3,975,002(skip)인데, 실측은 4.46초 대 1.96초다.
   - inline: Note `query_planner.c:5366-5368`.
3. **p1에서도 skip을 고르지 않는다.** PR 자신의 비용으로 skip이 더 싼데도 정렬 계획을 고른다.

   | 쿼리 | 정렬 계획 비용 | skip 계획 비용 |
   |---|---|---|
   | o2 | 4,224,306 | 3,975,002 |
   | l1 | 16,969,499 | 15,896,306 |
   | q2 | 428,313 | 397,502 |

   - 원인은 보지 않았다. 질문으로 남긴다.

## 측정 (perf-node0, 한 벌, warm, 결과 같음)

| 쿼리 | p4 develop → 강제 skip | p1 develop → 강제 skip |
|---|---|---|
| o2 | 4.46 → 1.96 | 15.53 → 8.77 |
| l1 | 19.39 → 16.21 | 58.68 → 46.86 |
| q2 | 0.83 → 1.30 (skip 직렬) | 1.63 → 1.43 |

- Q13:
  - 기본 계획: develop 5.96, PR 6.06.
  - USE_NL NO_PARALLEL_SCAN 힌트: develop 32.20, PR skip 28.02.
  - q13skip: 27.96.
- 빌드:
  - develop 328cd2326e (libcubrid ef59168d3681)
  - PR = local merge e7f9621262 (libcubrid 90ed1abd45ca). merge 충돌은 `qo_search_planner`의 `groupby_skip_join` 블록과 develop CBRD-28111 블록 사이에서 났다.

## 게시

- engine PR: REQUEST_CHANGES, inline 2건. 본문은 `PR-7799-comments-r3.md`.
- TC PR #3358, private-ex #3995: 이번 라운드에는 올리지 않는다(오케스트레이터 지시 범위 밖).
- JIRA 답글: `CBRD-27187-reply-r3.md`.
