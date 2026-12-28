# PR #8630 코드 리뷰 보고서 (4차, 증분)

**PR:** [CUBRID/cubrid#8630](https://github.com/CUBRID/cubrid/pull/8630)
**제목:** [CBRD-28184] Move EXPR_COMPILE to the trace's plan section, show the page batch per expression and in the default trace, and the hash merge's decision instead of its group estimate
**작성자:** soheejung-cs
**HEAD SHA:** `1d18d6a2a5` (develop merge-base `b702ce4075`; 승인 시점 `fd0351a45f`, 3차 `886eba42fc`)
**JIRA:** CBRD-28184 (Confirmed, assignee soheejung) / 연관: 없음
**TC PR:** CUBRID/cubrid-testcases#4323 (`b065675444`) / CUBRID/cubrid-testcases-private-ex#5012 (`b02de941bc`)
**리뷰 일시:** 2026-12-22
**리뷰 결정:** 엔진 #8630 Approve / TC PR 두 개는 게시 없음(기존 Approve 유지, 재요청은 엔진 PR만)

> **TL;DR** (Non-blocking): 승인 뒤 PR 고유 변경은 trace 문구, `HASHJOIN_PROC` case 삭제, hash merge 사유 한 곳뿐이다. 병합에서 빠지거나 겹친 줄은 없다. 결함 없음.

## Summary

- **변경 요약**: 커밋 4개(+16/-14)와 develop 병합 충돌 해결 4건
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## 문제 판정

실제 문제. 1~3차 판정을 그대로 쓴다. 이번 증분은 판정 대상을 바꾸지 않아 다시 재현하지 않았다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| `;plan detail` plan 절에 노드별 `EXPR_COMPILE` | `HASHJOIN_PROC` 이 develop 에서 없어진 뒤 build 쪽은 `HASHBUILD_PROC` 으로 aptr 목록에 달린다. `HAVE_SUBQUERY_PROC` 이 이를 포함하고, 실행에서도 `HASH BUILD` 아래에 나온다 | 충족 |
| 나머지 항목(식별 batch 여부, 기본 trace, hash merge 결정, 결과 불변) | 3차와 같음 | 충족 |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| batch 거절·폴백 사유 | 긴 문장 | 짧은 명사구 | 필요(PR 의 표기 규칙) |
| 워커가 GROUP BY 목록을 못 읽어 정렬로 넘기는 분기 | 사유 없음 | `hash merge: no (the sort takes workers)` | 필요 |

질의 실행 경로를 바꾸는 줄은 증분에 없다.

### 병합 확인

- 두 head 의 PR 고유 +/- 줄(각 merge-base 기준)을 전부 비교했다. `fd0351a45f`, `886eba42fc` 양쪽 모두 head 와의 차이는 위 변경뿐이다.
- `px_scan_task.cpp` 의 `thread_ref.trace_plan_detail = m_parent_thread_p->trace_plan_detail` 은 PR diff 에서 빠졌지만 코드에는 있다(head 103행). develop 의 CBRD-28748(#9170)이 같은 줄을 넣었다.
- `git show --remerge-diff` 로 본 충돌 해결: `0071ac29e6`(query_executor.c), `c58da5233c`(expr_batch.c, scan_manager.c), `f2280ab818`(px_scan_task.cpp 주석), `1d18d6a2a5`(expr_batch.c). 네 건 모두 develop 의 구조를 따르고 PR 의 문구를 얹었다. 조건이나 분기를 바꾼 곳은 없다.
- 없어진 runtime filter 사유 세 개는 develop 이 `eb_build_rtf_leaf ()` 를 다시 쓰면서 사라진 자리다.
- head 의 `eb_decline`·`eb_fallback`·`batch_why_not` 문구에 줄이지 않은 문장은 남지 않았다. merge-base 뒤 develop(`origin/develop`)에 새로 들어온 사유도 없고, 지금 develop 과 충돌하지 않는다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| #4323 답안 264개 | PR trace 조각을 걷어내면 TC develop `c00ecafa4f` 과 0줄 차이(`r4/tc-norm.txt`) | 통과 |
| #5012 3차 이후 | 바뀐 PR 고유 줄은 trace 줄과, trace 를 읽는 `cbrd_27041.sh`·`cbrd_27661.sh` 의 추출식. 실수로 넣은 실행 산출물 5개는 `b02de941bc` 가 지움 | 통과 |
| `cbrd_28184`, `cbrd_27041`, `cbrd_27215_expr_program` | run 50994696458 에서 OK (TC ref 는 위 두 head) | 통과 |

## TLA+ Verification

해당 없음(증분). 바뀐 줄은 trace 문자열과 trace 출력용 순회의 case 하나다. 스레드가 공유하는 상태나 순서를 바꾸는 줄이 없다. 1~3차 모델 `.claude/review/PR-8630/tla/plan-detail/` 은 다시 돌리지 않았다.

## Runtime Verification

- 새 실행: CI 가 만든 optdebug 빌드 `d918178` (head + develop `116119d9ce`, `libcubrid.so` sha256 `1c785326ff75...`), CS 서버 하나, 직접 만든 테이블 3개(20000/5000/50행). `use_hash` 2테이블 GROUP BY, 3테이블, left join 세 질의의 `;plan detail` + `;trace on` 에서 build 쪽 data filter 프로그램이 `HASH BUILD` 아래에 한 번씩 나온다(`r4/hj.sql`, `r4/hj.out`). 서버 에러 로그에 ERROR/assert 0건.
- 새 빌드와 로컬 CTP 는 하지 않음(호스트 부하 지시, 같은 head 의 CI 결과 재사용).
- run 50994696458 의 실패 4건은 PR 과 무관: `cbrd_28792`(트리거 원문 출력 차이, 다른 PR run 에서도 반복), `cbrd_27594`(다른 PR run 에서도 반복), `cbrd_27494`(6번 gdb 시간 초과, 다른 run 3개에서도 실패), `bug_bts_7621`(로케일 빌드 케이스, 내부 검사 3개 OK 뒤 timeout 표시, trace 를 쓰지 않음. 최근 150개 run 에서 이 run 한 번뿐).

## Existing Comments

| # | 코멘트 | 상태 |
|---|---|---|
| 1 | xmilex-git 4688704978 (재작성 PR 도 꼬리를 맞추게 됨) | 답 없음. 3차 결정대로 다시 올리지 않음 |
| 2 | xmilex-git 4688705256 NIT `xasl.h` 190자 줄 (지금 1302행) | 미반영. 다시 올리지 않음 |
