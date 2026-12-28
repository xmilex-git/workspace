# PR #8985 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8985](https://github.com/CUBRID/cubrid/pull/8985)
**제목:** [CBRD-28638] End the list cache uses that a main query starts on cached subquery results
**작성자:** youngjinj
**HEAD SHA:** `257f19e567` (develop merge-base `cc83b86d2a`, 그 뒤 develop 의 같은 파일 변경 없음)
**JIRA:** CBRD-28638 (Correct Error, Open, assignee youngjinj) / 연관: CBRD-27406 (회귀 원인), CBRD-28701 (같은 트랜잭션 무효화 뒤 `list_ent` 해제 뒤 사용, develop 결함)
**TC PR:** CUBRID/cubrid-testcases#4765 (`tc/pr-8985` `1b2a737f81`, 변경 없는 draft) / CUBRID/cubrid-testcases-private-ex#5495 (`tc/pr-8985` `0221cd8c2c`, shell `cbrd_28638`)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** 엔진 PR Request changes (게시 6238543680, inline query_executor.c:41731) / private-ex#5495 Approve (게시 6238544109) / testcases#4765 리뷰 없음(변경 없음)

> **TL;DR** (Blocking): 고친 누수(문장이 끝난 뒤 남는 트랜잭션 번호)는 head 에서 없어지지만, 본문 질의가 기록한 엔트리가 다른 보유자에게 해제된 뒤 다시 사용을 끝내는 경로가 새로 생겼다. 두 세션이 캐시 안 된 같은 QUERY_CACHE 서브쿼리를 동시에 처음 실행하고 그 사이 다른 세션이 서브쿼리 테이블을 바꾸면 서버가 SIGSEGV 로 죽는다(head 9회 중 8회, base 9회 중 0회, `MALLOC_PERTURB_=165`).

## Summary

- **변경 요약**: 본문 질의의 서브쿼리 결과 캐시 조회가 트랜잭션 번호를 새로 넣었을 때 그 엔트리를 쿼리 항목(`sub_list_ents`)에 기록하고, 쿼리 항목 해제와 커밋 정리(무효화 전)에서 사용을 끝낸다
- **주요 이슈**: `registered` 만으로는 "번호를 넣은 다른 보유자가 없다"가 보장되지 않는다 — `qfile_update_list_cache_entry` 의 사용 중 분기가 번호 없이 `list_ent` 보유자를 만든다(Blocking 1)
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `src/query/query_executor.c:41731` / `src/query/query_manager.c:490` — 본문 질의의 기록이 다른 보유자가 해제한 엔트리를 가리킨 채 남아, 쿼리 항목 해제가 해제된 엔트리의 사용을 끝낸다(해제 뒤 사용).
   - 정상 흐름: 서브쿼리는 먼저 자기 쿼리(`do_execute_subquery`)로 실행되어 엔트리를 `list_ent` 로 쥐고, 그 쿼리가 끝날 때 트랜잭션 번호를 뺀다. 본문 조회는 번호가 없을 때만(`registered`) 기록한다.
   - 어긋나는 곳: 서브쿼리 조회가 빗나가 결과를 만든 뒤 `qfile_update_list_cache_entry` 가 같은 키의 엔트리를 다른 트랜잭션이 쓰고 있음을 보면 번호를 넣지 않고 돌려주고(list_file.c:7039-7042), `xqmgr_execute_query` 는 그래도 `list_ent` 로 쥔다(query_manager.c:1792). 그 세션의 본문 조회는 번호가 없으니 새로 넣고 기록한다. 클라이언트가 본문 뒤로 미룬 그 서브쿼리 쿼리 종료가 본문이 넣은 번호를 빼고, 그 사이 다른 커밋이 삭제 표시를 세웠으면 엔트리를 해제한다. 이어지는 본문 쿼리 항목 해제가 같은 주소의 사용을 끝낸다.
   - 결과: `qfile_compare_tran_id` (t2=0xa5a5a5a5a5a5a5a5) <- `lfind` <- `qfile_end_use_of_list_cache_entry` <- `qmgr_end_use_of_sub_list_cache_entries` (query_manager.c:490) <- `xqmgr_end_query` 에서 SIGSEGV. `MALLOC_PERTURB_` 없이도 perf probe 로 해제된 주소의 사용 종료와 `qfile_delete_list_cache_entry` 두 번째 호출이 보인다(다른 할당을 덮어쓸 수 있음). develop 은 본문이 기록하지 않아 이 경로가 없다.
   - 수정 방향: 사용 중 분기에서도 번호를 넣으면(조회 적중 경로와 같게) 모든 `list_ent` 보유자가 번호를 쥐고, 본문 조회가 `registered` 를 받지 않아 보유자가 하나로 남는다. TLA+ 후보 수정 cfg 와 IndInv 귀납성 검사가 통과했다.

## JIRA -> Engine PR

기준: JIRA Expected Result 가 재현 조건에서 성립하고, Implementation 의 변경이 모두 구현되며, 미정 항목이 없거나 이유가 있다. design.md, test.md 첨부는 없다(본문 Implementation 절로 판정).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected: INSERT 가 서브쿼리 엔트리를 지우고, 다음 첫 실행이 다시 캐시하고, 나머지는 캐시를 쓴다 | TC case 2: base `cc83b86d2a` NOK(삭제 표시 5), head `257f19e567` OK(0/6/8); JIRA 수정 후 확인 표(hit/miss 114 6, 120 0) | 충족 |
| 번호를 새로 넣은 조회만 본문 쿼리 항목에 기록 | `registered` + `qmgr_add_sub_list_cache_entry` | 충족 |
| 쿼리 종료, 트랜잭션 정리, 쿼리 항목 해제에서 사용 종료 | `qmgr_free_query_entry` | 충족 |
| 이미 번호를 넣은 다른 보유자가 있으면 기록하지 않음(끝내는 쪽 하나) | 번호 없는 `list_ent` 보유자가 있으면 둘이 끝냄 | 부분 (Blocking 1) |
| 커밋 때 무효화 전에 기록한 사용 종료 | `qmgr_clear_trans_wakeup` 선행 루프 | 충족 |
| 알려진 한계: 같은 트랜잭션 두 보유자 — "이 수정은 바꾸지 않는다" | 이 PR 의 기록이 그 한계를 해제 뒤 사용으로 바꿈 | 미충족 (Blocking 1) |

연관 이슈: CBRD-27406 은 회귀 원인(이 PR 이 부수 효과를 되살림). CBRD-28701(같은 트랜잭션의 DDL 무효화 뒤 `list_ent` 사용 종료)은 이 PR 이 고치지 않으며, JDBC·PL/CSQL 재현에서 head 와 base 가 같은 스택으로 죽어 이 PR 과 무관하다(greptile 지적, 작성자 답변과 일치).

## TC PRs

기준: 시나리오는 JIRA 수정 후 확인 표의 행(엔진 PR 에 검증 표 없음, test.md 없음); TC PR 이 다루면 통과.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 단일 세션 Q6 x3 뒤 사용 중 엔트리 0 | #5495 case 1 | 통과 |
| 동시 세션 뒤 INSERT, 새 실행이 다시 캐시 | #5495 case 2 (idle 세션의 INSERT 와 재실행, 삭제 표시 0) | 통과 |
| 동시 세션 8개 x 세 묶음 | 작성자 측정만 | TC 없음 |
| 한 트랜잭션 Q6 150회, `ER_QM_QENTRY_RUNOUT` 0 | 작성자 측정만 | TC 없음 |
| 본문 오류(0 으로 나누기) 뒤, 롤백 뒤 사용 중 엔트리 0 | 작성자 측정만 | TC 없음 |

#5495: shell TC 1개, `cleanup` 의 `deletedb` 는 `< /dev/null` 로 고쳐짐(0221cd8c2c). 본문의 빌드별 결과는 로컬 재실행과 같다. 판정: Approve (TC 없는 세 행은 보고서에만 남김, P19).

## TLA+ Verification

```
TLA+ 검증: 실패 — .claude/review/PR-8985/tla/sub-list-cache
- 속성: C1 safety(NoLeak) head TLC 통과 / C2 safety(NoUafRec) head TLC 실패(H1) / C4, C5 safety(NoLeak) 통과 /
        C6 safety(Protect) 통과 / C7(보유자 하나) head 실패(H1); 후보 수정 변형에서 전부 TLC 통과,
        IndInv 귀납성: Apalache 통과, TLAPS 요청 없음 (출처: JIRA Expected/버린 후보, PR 본문 항목, 커밋 b75efa240c)
- 결함: H1 코드 cfg(SubListCache.cfg) 실패 NoUafRec depth 19; 런타임 재현 head 257f19e567 optdebug 8/9 SIGSEGV,
        base cc83b86d2a 0/9; 후보 수정 cfg(fix-register: 갱신의 사용 중 분기도 번호를 넣음) 통과
- mutant: 6개 모두 위반 검출(base, nopre, unlocked, oomleak, release, always) / 살아남은 mutant: 없음
- 경계: Trans 2, Keys 2, Ents 3, Thr 1(scale 2), MaxRuns 1; IndInv 귀납성은 같은 집합과 MaxRuns 2 고정
- trace validation: 수용 2건(H1 경합 실행 9 이벤트, 6-서브쿼리 실행 40 이벤트), 거부 1건(무효화 뺀 경합 실행);
        CI head 빌드에 perf uprobe 로 기록
- 반례: head 의 NoUafRec 위반 = H1(모든 스텝이 코드에 대응, 런타임 재현) / OpenInval 경계의 위반 2건은 witness
        (같은 트랜잭션 무효화가 열린 쿼리 항목 중에 오는 경로, develop 의 list_ent 도 같음 = CBRD-28701)
```

판정 근거: head 모델이 클레임 C2 를 어기고 그 반례가 실제 빌드에서 재현되었다(`RESULT: FAILED (3)` 전체 실행; 그 중 2건은 `uncovered-ok` 헤더만 고쳐 재실행 통과, 남은 1건이 H1 코드 cfg).

## Runtime Verification

- CI gha-ci run 47994009965 (head `257f19e567`, optdebug, TC `tc/pr-8985`): sql, medium, sql_by_cci 통과; shell 실패 1건 `bug_bts_14565` (CBRD-28653 flake, 다른 PR 들에서도 NOK); `cbrd_28638` OK (TC `202091b9a3`, shard 33).
- 로컬 `just ctp shell _06_issues/_26_2h/cbrd_28638` (PR=8985, TC tip `0221cd8c2c`): base `cc83b86d2a` optdebug NOK, head `257f19e567` optdebug OK. CI tarball libcubrid sha256 head `8703cee5...`, base `b03980a5...`.
- Blocking 1 재현: CS optdebug 서버(max_clients=2000, query_cache_size_in_pages=100, max_query_cache_entries=100, max_plan_cache_entries=5), `MALLOC_PERTURB_=165`. 세션 A/B 가 같은 느린 QUERY_CACHE 서브쿼리를 0.2-1.0초 간격으로 시작, B 본문은 `sleep` 으로 길게, 세션 C 가 6초에 `insert into t2 values (999)`. head: 9회 중 8회 SIGSEGV(8개 코어 모두 위 스택), base: 9회 모두 정상(B 8행). 크래시가 없던 head 1회는 부하로 서브쿼리가 7초 걸려 C 의 INSERT 가 엔트리가 생기기 전에 끝난 실행이다(probe 로 확인). perf probe 이벤트(경합 1회, perturb 없음): B 갱신이 `last_ta_idx=1` 엔트리 반환 -> B 본문 조회 뒤 `qmgr_add_sub_list_cache_entry` -> C 의 marker=1 종료 -> B `list_ent` 종료 뒤 `qfile_delete_list_cache_entry` -> B 기록 종료와 두 번째 `qfile_delete_list_cache_entry` (같은 주소).
- greptile 지적 확인: JDBC 열린 결과 + 같은 연결 `alter table t2 add column x int` + 닫기/커밋, PL/CSQL 커서 + `execute immediate 'alter table ...'`: head 와 base 모두 `xqmgr_end_query` 의 `list_ent` 종료에서 SIGSEGV(query_id 7, 13). 두 경로 모두 `qmgr_add_sub_list_cache_entry` 0회(perf probe). 질의 안의 PL 함수 DDL 은 "Cannot perform DDL inside a query" 로 막히고, 저장 함수를 부르는 문장은 서브쿼리 캐시를 쓰지 않는다(기록 0회).
