# PR #8440 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8440](https://github.com/CUBRID/cubrid/pull/8440) (draft)
**제목:** [CBRD-27351] Share one materialization when the same view is referenced multiple times in a query
**작성자:** jihyekim-0
**HEAD SHA:** `8da46dcc038d23cb45df043cf63410b874d69f48` (develop merge-base `953e83256`)
**JIRA:** CBRD-27351 (Improve, Analysis, 첨부 없음) / 연관: oracle-gap #33 (비공개, TPC-H q15)
**TC PR:** CUBRID/cubrid-testcases#4075 (`tc/pr-8440` 5bf0ec7b9, draft, 케이스 4개) / CUBRID/cubrid-testcases-private-ex#4781 (draft, 변경 없음)
**리뷰 일시:** 2026-11-16
**리뷰 결정:** (grill 전)

> **TL;DR** (작성자 확인 필요): 방향은 맞다. q15의 "같은 뷰를 두 번 계산" 문제를 CTE와 같은 실체화 공유로 푼다. Oracle이 q15에서 쓰는 변환(집계 부질의를 윈도 함수로 바꾸기)과는 방식이 다르지만, q15에서 lineitem 스캔을 한 번으로 줄이는 결과는 같다. 공유가 일어난 10개 모양과 병렬 워커 경로에서 develop과 결과가 같았다. 남은 것은 다음 두 가지다. 다른 스레드가 실패했을 때 기다리던 쪽이 `ER_QPROC_INVALID_XASLNODE`를 내는 에러 경로(질문). 그리고 11-16 커밋 4개를 반영하지 못한 PR 본문.

## Summary

- **변경 요약**: 머징되지 않는 뷰를 한 문장에서 여러 번 참조하면, 대표 참조 하나가 뷰를 한 번 실행한다. 다른 참조(멤버)는 그 임시 결과를 읽는다. 실행기는 그룹 잠금 아래에서 "처음 필요한 쪽이 만든다".
- **주요 이슈**: 다른 스레드가 실패한 뒤 기다리던 쪽이 클라이언트 재컴파일 에러를 낸다(질문). PR 본문이 head와 다르다.
- **확인 필요 사항**: 실패 전파 방식, 대표 선택 규칙(컬럼이 적은 참조가 먼저면 공유가 꺼짐)

---

## Findings

### Non-blocking (should consider)

1. PR 본문이 11-16 커밋 4개(172a742c4, 3e136cb9d, 3a5db2c7c, 8da46dcc0) 전의 설계를 적고 있다. 지금 head와 맞지 않는 문장은 다음과 같다.
   - "서버의 실행 코드는 바꾸지 않았습니다": `query_executor.c`가 +300줄이고 그룹 잠금과 `qexec_execute_shared_view ()`가 들어왔다.
   - "대표는 최상위 FROM 절의 첫 번째 참조": 지금은 XASL을 먼저 만드는 참조다.
   - "상관 서브쿼리 안의 참조는 공유하지 않는다"와 `NO_PARALLEL_SCAN` 힌트: 3a5db2c7c에서 제거됐다.
   - Remarks의 QUERY_CACHE 집합 연산 조건: 8da46dcc0에서 바뀌었다.
   - 성능 표는 `b2b22fa7b` 기준이고, head에서는 다시 재지 않았다.

### Questions for the author

2. `src/query/query_executor.c:21578-21585` (`qexec_execute_shared_view`) - 다른 스레드(병렬 스캔 워커나 메인)가 뷰 실행에 실패하면 `orig->status`가 `XASL_FAILURE`로 남는다. 그 뒤 이 그룹을 읽는 스레드는 자기 스레드 에러가 없으므로 `ER_QPROC_INVALID_XASLNODE`를 세운다.
   ```c
   if (orig->status != XASL_SUCCESS) { ...
       if (er_errid () == NO_ERROR) er_set (..., ER_QPROC_INVALID_XASLNODE, 0);
   ```
   이 코드는 클라이언트가 xasl_id를 버리고 다시 컴파일하는 신호다(`db_vdb.c:1969`, 3407). 그래서 실제 에러(인터럽트, 임시 공간 부족 등) 대신 재실행이 일어날 수 있다. 실패한 스레드의 에러를 그룹에 남겨 두었다가 읽는 쪽이 같은 에러를 내는 방식은 어떤가. 이 경로는 재현하지 않았다.
3. `src/parser/view_transform.c:10353` - 대표는 XASL을 먼저 만드는 참조다. 대표에 없는 컬럼을 쓰는 참조는 멤버가 되지 못한다. 그런데 파생 테이블은 참조가 쓰는 컬럼만 남긴다. 그래서 먼저 만들어지는 참조가 컬럼을 덜 쓰면 공유가 통째로 꺼진다. 예: `from pv a, px t where a.k = t.k and t.x <= (select max(b.c) ... from pv b)`에서 `a`는 `k`만 써서 `b`가 공유되지 않았다(실측, plan). 앞에 오는 참조 중 다른 참조들의 컬럼을 모두 가진 참조를 대표로 고르는 방법은 검토했는지 묻는다. q15는 FROM 참조가 두 컬럼을 다 써서 해당하지 않는다.

## Direction vs Oracle (사용자 질문)

- **Oracle의 q15 처리**: oracle-gap #33에 기록한 대로 실행 계획에서 뷰를 한 번만 계산한다(`HASH GROUP BY` -> `WINDOW BUFFER` -> `VIEW REVENUE0`). 스칼라 부질의 `max(total_revenue)`가 같은 뷰 위의 윈도 함수 `max() over ()`로 바뀌고, 바깥에서 그 값으로 거른다. 공개 문헌은 Bellamkonda 외, VLDB 2009 "subquery removal using window functions"다. 원문은 아직 확인하지 않았다.
- **이 PR의 방식**: 뷰를 한 번 실체화하고 두 참조가 임시 결과를 읽는다. CUBRID CTE, PostgreSQL 다중 참조 CTE와 같은 방식이다. Oracle 방식은 아니다.
- **q15에서의 차이**: 두 방식 모두 lineitem 스캔과 GROUP BY를 한 번만 한다. 차이는 임시 결과 1만 행을 쓰고 두 번 읽는 비용뿐이다. #33 실측(SF1 직렬, 서버 사용자 명령어)은 원문 6.57G, `WITH` 재작성 3.19G, Oracle 2.91G다. 이 PR은 `WITH` 경로를 쓰므로 3.19G 쪽에 해당한다(head에서는 재지 않음). 남는 0.28G는 #23(GROUP BY)과 #12(스캔)의 몫으로 분류되어 있다. 그래서 #33이 적은 "작은 쪽" 방향과 맞고, q15에 대해서는 충분하다.
- **Oracle 방식이 더 가는 곳 (이 PR 범위 밖, 후속 항목 후보)**:
  - (1) 뷰가 아닌 반복 블록: 인라인 뷰는 JIRA 댓글(park se hun, 09-17)에서 제외됐다.
  - (2) 집계 부질의가 바깥과 같은 테이블과 조건을 보는 상관 부질의: TPC-H q17의 `l_quantity < (select 0.2*avg(l_quantity) ... where l_partkey = p_partkey)`, q2, q20 형태. 이 PR로는 공유되지 않는다. 하나는 상관 부질의이고, 다른 하나는 뷰 참조가 아니라서다.
  - (3) 참조 하나에라도 술어가 내려가면 공유를 끈다.

## JIRA -> Engine PR

JIRA에 design.md / test.md 첨부가 없어 본문의 Acceptance Criteria로 판정한다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Q15(뷰 원문) lineitem 스캔 1회, 결과 불변 | 축소 Q15 형태에서 멤버가 자기 plan 없이 공유됨(plan), 결과가 develop과 같음. 병렬에서도 뷰 본문 스캔 1회(trace) | 충족 |
| 실행 시간이 CTE 수준(-35% 이상) | PR 본문 SF10 5.53 -> 2.59초(`b2b22fa7b`). head 미측정 | 부분 (1번) |
| 참조별 술어가 내려가는 경우 공유 안 함 | `PT_SPEC_FLAG_PRED_PUSHED`, pushdown은 `mq_rewrite` 안에서 공유 판정 전에 끝남. `u.k = r.k and u.k = 3` 재현에서 공유 안 함, 결과 0행(develop과 같음) | 충족 |
| 단일 참조 뷰 플랜 불변 | `info.n_specs < 2`면 반환 | 충족 (코드) |
| TPC-H 22종 결과 정합 | 근거 없음 | 미확인 |

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 공유 발동(Q15형) | `cbrd_27351_shared` | 통과 |
| 공유 안 함(pushdown, 비결정 식, BENCHMARK 등) | `cbrd_27351_not_shared` | 통과 |
| ORDER BY 뷰, 병렬 서브쿼리/스캔(R1-R4) | `cbrd_27351_wrong_result` | 통과 |
| 다른 스레드 실패 시 에러(2번) | 없음 | 해당 시 추가 |

TC 파일과 answer는 읽기만 했고, CTP는 돌리지 않았다(사용자 지시). private-ex#4781은 변경이 없다.

## TLA+ Verification

미완. 규칙상 필수인 단계다. 이 PR은 그룹 잠금, 워커 사본과 원본 사이의 결과 넘겨주기, 상태 전이를 새로 넣었다. 모델은 아직 만들지 않았다(사용자 결정 대기).

## Runtime Verification

- **빌드**: PR head `8da46dcc0` optdebug (`~/optdebug/CUBRID-pr8440`, libcubrid sha256 `eafd3d5d82bce3c3`). 기준은 develop optdebug `4bf2b2e32`다. merge-base `953e83256`보다 새 빌드다.
- **SA**: 뷰 `rv`(그룹 10개)로 10개 모양을 돌렸다. UNION 양쪽 가지, SELECT 목록 서브쿼리, 상관 서브쿼리 안 파생 테이블, EXISTS, 참조 3개, IN, pushdown 경우가 포함된다. develop과의 출력 diff 0줄이다. 공유 여부는 plan 블록 수로 확인했고, 6개가 공유됐다.
- **CS 병렬** (parallel(4), 포트 1708): 뷰 `pv`(px 474,552행, 2000그룹)로 질의 8개를 각 3회 돌렸고, develop SA 기준값과의 diff 0줄이다. 워커 경로(상관 서브쿼리 멤버)는 trace로 확인했다. 뷰 본문 스캔은 1회이고, 워커는 공유된 결과(temp)를 읽는다. 서버 로그에 assert나 core는 없다.
- **하지 않은 것**: CTP(사용자 지시), head 성능 측정, 2번 재현, TPC-H 22종, `use_system_malloc` 메모리 점검.

## Existing Comments

greptile P1(BENCHMARK 공유)은 작성자가 b2b22fa7b에서 고치고 답했다. 남은 미답 코멘트는 없다.
