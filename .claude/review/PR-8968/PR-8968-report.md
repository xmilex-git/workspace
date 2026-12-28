# PR #8968 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8968](https://github.com/CUBRID/cubrid/pull/8968)
**제목:** [CBRD-28602] Parallel workers take the XASL their main thread executes, not one found again through the main thread's unpack info or the XASL_ID
**작성자:** soheejung-cs
**HEAD SHA:** `4cdc9ff553` (develop merge-base `cad1c980b0`)
**JIRA:** CBRD-28602 (Correct Error, Confirmed) / CBRD-28655 (Correct Error, Confirmed) / 연관: CBRD-25447, CBRD-26722 (워커 조회를 넣은 이슈), CBRD-28654·28656·28657·28659·28661 (재컴파일 원인, 같은 결함 아님)
**TC PR:** CUBRID/cubrid-testcases#4746 (`tc/pr-8968` `68c3632f07`, 변경 없는 draft) / CUBRID/cubrid-testcases-private-ex#5475 (`8537b9ea0e`, 변경 없는 draft)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** 엔진 PR Approve 게시 (review 6237444962 at `4cdc9ff553`, 인라인 4838465749 `xasl_cache.c:1451`, 4838465771 `xasl_cache.c:329`) / TC PR #4746, #5475 게시 없음 (변경 없는 draft)

> **TL;DR** (Non-blocking): 두 결함 모두 고쳐진다. 같은 계측 optdebug 실행에서 develop 은 28655 오답(180000) 4/4, 28602 강제 겹침 assert abort 3/3 이고, PR head 는 28655 162000 5/5, 28602 정답 4/4, assert 없음. TLA+ 모델(mutant cfg 11, trace cfg 14)도 통과. 남은 것은 `cubrid plandump` Fix 통계 누락과 선언 순서 NIT 2건.

## Summary

- **변경 요약**: 병렬 워커(px_scan, 해시 조인 p2·exchange)가 XASL 을 복제할 원본을 메인 스레드의 `xasl_unpack_info_ptr`(한 번짜리 XASL)나 XASL_ID 재조회(캐시된 XASL) 대신 질의 엔트리의 `xasl_unpack_info` 와 메인 스레드가 fix 한 `xasl_ent` 로 바꾼다.
- **주요 이슈**: 없음 (NIT 2건).
- **확인 필요 사항**: CBRD-28602 본문의 원인 서술(리더 해제 뒤 늦은 워커)이 실제 원인(프루닝 중 포인터 교체)과 다르다 -> 작성자에게 JIRA 본문 수정 요청.

---

## Findings

### Non-blocking (should consider)
- `src/query/xasl_cache.c:1451` — `xcache_clone_fixed_entry ()` 의 CAS fix+1 뒤에 `XCACHE_STAT_INC (thread_p, fix)` 가 없다. lookup 경로는 `xcache_compare_key ()` 에서 `fix` 를 세고, 워커의 `xcache_unfix ()` 는 `unfix` 를 센다 -> `cubrid plandump` 의 Fix 와 Unfix 가 워커 수만큼 더 벌어진다. 워커 4개 캐시 실행 1회: develop Fix +7 / Unfix +8, PR Fix +3 / Unfix +8. (NIT)
- `src/query/xasl_cache.c:329` — `xcache_get_clone ()` 선언이 `xcache_entry_mark_deleted ()` 선언 뒤에 있으나 정의는 앞(1345 vs 1580). 정적 선언 블록은 정의 순서를 따른다(P8). (NIT)

## JIRA -> Engine PR

기준: Expected Result 가 JIRA 재현 조건에서 성립하고, design.md 변경·미정 항목이 반영된다. design.md / test.md 첨부는 두 이슈 모두 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 28602 Expected Result: 워커가 리더 질의 수명 안의 XASL 만 복제, 서버가 죽지 않음 | 워커가 `QMGR_QUERY_ENTRY.xasl_unpack_info` 를 읽음. 강제 겹침에서 develop abort 3/3, PR 정상 3/3 (+ 무장 없이 1/1) | 충족 |
| 28655 Expected Result: 세션 S 의 `COUNT(*)` 162000 | 워커가 `xasl_ent` 를 fix 해 복제. develop 180000 x3, PR 162000 x3 | 충족 |
| 28655 보충: `max_plan_cache_clones=0` 도 같은 결함 | develop 180000, PR 162000 | 충족 |
| 28655 보충: 해시 조인 워커 두 곳 | `hjoin_p2_worker_task`: PR 실행에서 새 경로(`WFix` 14건), 결과 develop 과 같음. `hjoin_exch_worker_task`: 같은 코드, 실행으로는 안 탐 | 충족 (exch 는 코드 확인) |
| 28602 본문의 원인 서술 | 본문: 리더 해제 뒤 늦은 워커. 코드: `push_task ()` 가 push 시점에 세고 `wait_workers ()` 가 모든 retire 를 기다림 -> 그 순서 불가. PR 원인(프루닝 포인터 교체)이 재현됨 | 부분 (JIRA 본문 수정 요청) |

연관 이슈 CBRD-28654/28656/28657/28659/28661 은 재컴파일을 일으키는 경로들이다. 이 PR 뒤로는 어느 경로의 재컴파일도 실행 중인 워커의 계획을 바꾸지 않는다.

## TC PRs

기준: PR 검증표의 행과 JIRA test.md 시나리오가 test.md 나 TC PR 에 있다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| PR 검증 1: 28655 재현 (S 의 `COUNT(*)`) | TC 없음 (PR: gdb 로 구간을 넓혀야 해서 제외) | 미충족 (TC 불가, 게시 안 함 권고) |
| PR 검증 2: 병렬 해시 조인·병렬 스캔 캐시 계획 2 세션 x3 | TC 없음 | 미충족 (같음) |

두 TC PR 은 변경이 없어 따로 볼 파일이 없다. 경합은 디버거나 계측 없이는 결정적으로 열 수 없다(JIRA 의 무계측 실험: 4,300 회 중 6 회).

## TLA+ Verification

```
TLA+ 검증: 통과 — .claude/review/PR-8968/tla/px-clone-source (PxCloneSource)
- 속성: C1 safety(워커는 메인 스레드가 실행하는 항목만 복제) TLC 통과, IndInv 귀납성 Apalache (CBRD-28655 Expected, PR 설명)
        C2 safety(한 번짜리 워커는 질의의 스트림만 풂) TLC 통과, Apalache (CBRD-28602 Expected, PR 설명)
        C3 safety(해제된 항목·info·스트림 접근 없음, NULL 역참조 없음) TLC 통과, Apalache (CBRD-28602 "서버가 죽지 않는다")
        C4 safety(fix 한 번에 unfix 한 번, 실패 시 함수 안에서 unfix) TLC 통과, Apalache (PR 설명 자기 리뷰)
        C5 safety(종료 시 fix 0, 표시된 항목 삭제, info 해제) TLC 통과, Apalache (정확성)
        C6 safety(추가된 assert 두 개) TLC 통과, Apalache (diff)
        C7 liveness(질의가 끝남) TLC 통과 (정확성; 워커 약한 공정성)
        C8 safety(메인은 push 한 워커가 모두 끝난 뒤 info 해제·unfix) TLC 통과, Apalache (PR 설명)
        TLAPS 요청 없음
- 결함: 없음
- mutant: cfg 11개(mutant 10종) 모두 위반 검출(lookup=develop 28655, threadptr=develop 28602, count_at_start, no_join, null_before_join, info_after_push, no_unfix_on_err(FixBalance, NoLeakAtEnd 두 cfg), entry_before_clone, no_worker_fix, lost_pop) / 살아남은 mutant: 없음
- 경계: 워커 2, 프루닝 1회, D 표시 2회, 재컴파일 1회, 두 질의 종류; scale 워커 3; IndInv 귀납성은 Apalache 로 MaxPrune 전 범위(워커 집합 크기 2 고정); liveness 는 TLC 경계 안에서만
- trace validation: 수용 10건(head 8: 28655 4, 28602 4 / develop 2: 각각 lookup·threadptr mutant 모델), 거부 4건(develop 2건을 head 모델이, 손상 실행 2건)
- 반례: 없음 (Apalache 첫 CTI 1건은 도달 불가 상태 -> IndInv 보강, 모델 오류 아님)
- 다루지 않음: 해시 조인 exchange 워커는 같은 함수지만 기록된 실행 없음; OOM·중단 fault 분기는 TLC 만
RESULT: OK  (run dir .git_ignored_dir/scratch/tla/px-clone-source-20261208-181111-1646618, scale 4,033,446 states, Apalache 303s)
```

## Runtime Verification

빌드: 계측 optdebug 두 개(계측 diff 는 줄 추가만, 삭제 0줄). PR head `4cdc9ff553` libcubrid sha256 `c4504d5e...`, merge-base `cad1c980b0` `f5eb3cf1...`. CS 서버, `parallelism=4`, `parallel_scan_page_threshold=16`, `data_buffer_size=512M`. 경합 창은 env 로 켜는 지연으로 넓혔다(워커 `clone_xasl ()` 진입 5초 대기 / 메인 Swap 중 워커 복제 맞춤).

| 실행 | develop | PR head |
|---|---|---|
| 28655: 캐시 계획, 워커 hold 중 R 재컴파일 (c1~c3) | 180000 x3 (워커가 E2 fix) | 162000 x3 (워커가 WAS_RECOMPILED E1 fix) |
| 위 + `cubrid plandump -d` (d1) | 워커 조회 실패 -> `ER_QPROC_INVALID_XASLNODE` -> 클라이언트 재컴파일·재실행, 162000, 10.06초 | MARK_DELETED E1 복제, 162000, 5.02초, 메인 unfix 가 E1 삭제 |
| 위 + `max_plan_cache_clones=0` (z1) | 180000 | 162000 |
| 28602: 한 번짜리 XASL + 행 단위 프루닝 중 복제 (p2~p4, 강제) | abort 3/3, `stx_build_buildvalue_proc` assert in `clone_xasl ()` | 240000 / 24120000 x3 |
| 28602 같은 질의, 무장 없음 (p1) | 240000 / 24120000 | 같음 (메인 Swap 이 워커 복제 사이에 끼는 것 trace 로 확인) |
| 병렬 해시 조인 (스캔 워커 4, 빌드 워커 3) | 2160000 / 55080000 x2 | 같음 x3 (캐시 2, 한 번짜리 1) |

CI (run 47995979920, head `4cdc9ff553`): build debug/release, test_sql, test_medium, test_sql_by_cci 통과, test_shell 진행 중(기다리지 않음, P40).
