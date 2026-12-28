# PR #4812 코드 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases#4812](https://github.com/CUBRID/cubrid-testcases/pull/4812)
**제목:** [CBRD-28627] Revise 7 isolation TCs to run sleep() in a correlated subquery so DML does not wait for a held heap page
**작성자:** zionyun
**HEAD SHA:** `015c3e8269` (develop merge-base `ce80ba8367` = 현재 origin/develop)
**JIRA:** CBRD-28627 (Improve, Resolved, 엔진 PR CUBRID/cubrid#8960 `87306c1252` 12-07 머지) / 연관: CBRD-28426, CBRD-28031 (같은 꼴 선례 cubrid-testcases#4320)
**TC PR:** TC 전용 PR (isolation `.ctl` 7개, answer 변경 없음). 엔진 PR 의 봇 TC PR(`tc/pr-8960`)과는 별개
**리뷰 일시:** 2026-12-08
**리뷰 결정:** #4812 COMMENT (7개 변경은 맞음, 같은 꼴 5개를 이 PR 에 넣어 달라는 요청을 측정표와 함께 top-level 본문에, 인라인 없음). CBRD-28627 답글은 사용자 확인 대기

> **TL;DR** (Non-blocking): 87306c1 부터 가장 안쪽 인덱스 조회가 OID 묶음을 읽는 동안 heap 페이지를 쥔 채 sleep 하는 것은 설계대로이고, 상관 부질의로 감싸면 그 블록은 행마다 페이지를 놓아 TC 의 "기다리지 않음" 시나리오가 87306c1 이전과 같이 돌아옵니다. 87306c1 빌드에서 원래 문장은 DML 이 1.7~29.0초 기다리고 PR 문장은 0.0초이며, 결과 값과 인덱스 접근은 같습니다. 같은 꼴로 87306c1 에서 DML 이 스캔 끝까지 기다리는 TC 가 5개 더 있어(answer 순서가 경쟁으로 정해짐) 이 PR 에 함께 넣기를 제안합니다.

## Summary

- **변경 요약**: isolation TC 7개의 `sleep(N)` 을 `(select sleep(N) from db_root where coalesce(<바깥 열>, 0) is not null)` 상관 부질의로 감쌈 (select_delete_01/02 는 ON 절에서 WHERE 로 옮김), 문장 위에 이유 주석 2줄
- **주요 이슈**: 없음
- **확인 필요 사항**: 같은 꼴 TC 5개(Non-blocking 1)를 이 PR 에 넣어 달라고 요청함

---

## Findings

### Non-blocking (should consider)

1. 같은 꼴 TC 5개가 87306c1 에서 DML 을 SELECT 의 스캔 끝까지 기다리게 합니다 (이 PR 의 diff 밖). `_01_ReadCommitted/` 아래 `function/information_function/insert_insert_lastinsertid_03`, `index_column/common_index/basic_sql/update_select_11`, `update_select_13`, `primary_key_column/basic_sql/update_select_11`, `update_select_13` 입니다. 87306c1 에서 원래 문장의 DML 대기는 1.7 / 28.0 / 28.0 / 28.0 / 10.0초이고, 87306c1^ 와 상관 부질의 형태는 모두 0.0초입니다. 그 결과 DML 이 SELECT 가 끝나는 시점과 거의 같이 끝나 answer 순서(ctltool 은 클라이언트 출력이 도착한 순서로 씀)가 경쟁으로 정해지고, 헤더의 "C1: update, commit after C2's query start" 시나리오는 돌지 않습니다. QA isolation 은 실패 TC 를 4번 다시 돌립니다 (`CTP/conf/isolation.conf` `testcase_retry_num=4`).
   ```
   C2: select *, sleep(5) from t1 where id>0 order by id;   -- update_select_11, 6행, idx(id)
   MC: sleep 2;
   C1: update t1 set col='aaa' where id=6;                  -- 87306c1: 28.0초 대기
   ```

## JIRA -> Engine PR

기준: 이 TC PR 이 기대는 CBRD-28627 Specification 문장이 87306c1 빌드에서 그대로 성립하는지.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Spec: 조인 없는 블록의 인덱스 스캔도 가장 안쪽 스캔이라 OID 묶음 동안 heap 페이지를 쥠 | update_select_22 원래 문장: 87306c1 trace `fetch` 120 -> 96, 다른 세션 UPDATE 29.0초 대기 (87306c1^ 0.0초) | 충족 |
| Spec: 상관 부질의가 있는 블록의 조회는 행마다 놓음 (`qexec_block_waits_per_row ()` 의 `dptr_list`) | PR 문장 7개 모두 87306c1 에서 DML 대기 0.0초, trace `fetch` 87306c1^ 와 같음 | 충족 |
| `regu_opcode_may_wait ()`: SLEEP, INCR/DECR 는 기다리는 연산이 아님 | 단일 테이블 click counter (`QEXEC_SEL_UPD_USE_REEVALUATION`) 원래 문장도 87306c1 에서 1.7초, 3.7초 대기 | 충족 |

연관: CBRD-28426 (상관 부질의 블록이 페이지를 놓는 규칙의 출처, 래치 교착 방지 규칙). CBRD-28031 의 cubrid-testcases#4320 은 covered index 리프를 쥔 채 sleep 하는 같은 꼴을 derived table 로 우회했습니다.

## TC PRs

기준: 7개 TC 가 87306c1 이후 빌드에서 원래 시나리오(SELECT 가 행마다 sleep 하며 읽는 도중 다른 세션의 DML) 그대로 기다림 없이 돌고, answer 와 값이 같으면 통과.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| select_delete_01 (RC, join, C2 DELETE id=1) | 87306c1 원래 2.0초 대기 -> PR 0.0초, 값 차이 0줄, 인덱스 조회 2개 그대로 | 통과 |
| select_delete_02 (RC, join, 겹치는 DELETE) | 원래 1.7초 -> PR 0.0초, 값 차이 0줄 | 통과 |
| select_delete_03 (RR, join, 겹치는 DELETE) | 원래 1.7초 -> PR 0.0초, 값 차이 0줄 | 통과 |
| select_delete_09 (RR, RIGHT JOIN) | 원래 1.7초 -> PR 0.0초, 값 차이 0줄 | 통과 |
| update_select_22 (RC, C2 커밋이 C3 에 안 보임) | 원래 29.0초 -> PR 0.0초, C3 는 id=5 를 C2 커밋 뒤에 읽고 `'opq'` | 통과 |
| select_select_incrdecr_09_3 (RC, DECR 두 개) | 원래 1.7초 -> PR 0.0초, 값 차이 0줄 | 통과 |
| select_update_incrdecr_05_1 (RC, DECR 중 UPDATE) | 원래 3.7초 -> PR 0.0초, 값 차이 0줄 | 통과 |

TC 파일 검토: answer 는 바뀌지 않았고 바뀐 열 값(0)도 같습니다. 추가 주석 2줄에 `;` 이 없고, ctltool `parse.c` 는 여러 줄 `/* */` 주석을 건너뜁니다. SLEEP 은 `pt_check_reuse_unsafe_expr ()` 에서 결과 재사용 금지라 부질의 결과 캐시가 걸리지 않아 행마다 돕니다. 판정: **통과**.

## TLA+ Verification

해당 없음 -- 엔진 변경이 없는 TC 전용 PR 입니다. diff 는 `isolation/**/*.ctl` 7개의 SELECT 문장과 주석뿐입니다.

## Runtime Verification

- 빌드 (gha-ci develop tarball, debug 슬롯 = optdebug):
  - 87306c1^ `087079f43b` (11.5.0.3256-087079f, `libcubrid.so` sha256 `f70547e86d3b...`)
  - 87306c1 `87306c1252` (11.5.0.3257-87306c1, `libcubrid.so` sha256 `1b3e4af1fdeb...`)
  - 87306c1..origin/develop 16커밋 중 `scan_manager.c`, `query_executor.c`, `regu_var.hpp`, `heap_file.c`, `parallel/` 을 바꾼 커밋 없음
- 두 세션 스모크 (CS, 각 빌드 1개 서버, `data_buffer_size=512M`, 그 외 기본값, `scratch/pr4812/smoke/`): TC 의 준비 문장 -> sleep 문장 백그라운드 -> TC 의 지연 뒤 다른 세션 DML 시간 측정. 87306c1^ 는 원래/PR 문장 모두 0.0초, 87306c1 은 원래 1.7~29.0초 / PR 0.0초. 결과 값 비교 7건 모두 차이 0줄.
- 힙 스캔 대조군 (update_select_22 에서 `idx` 를 빼 heap 순차 스캔): 원래 문장은 87306c1^ 와 87306c1 모두 6.0초 대기, PR 형태는 둘 다 0.0초. sleep 중 페이지를 쥐는 것은 87306c1 전부터 heap 스캔의 동작입니다.
- trace (`sleep(0)`, 같은 문장): 인덱스 접근 줄이 원래/PR 문장 같음, PR 문장에 `SUBQUERY (correlated)` 와 `db_root` 스캔만 추가 (readrows = 바깥 행 수).
- 같은 꼴 센서스 (`scratch/pr4812/census/`): develop isolation `.ctl` 7188개 중 sleep 이 든 SELECT/INSERT...SELECT 뒤 그 클라이언트를 기다리기 전에 다른 클라이언트가 DML 을 보내는 171쌍(161파일). 앞선 문장을 한 세션에서 재현하고 sleep 을 행당 1초로 바꿔 두 빌드에서 각 1회 측정 (DML 0.3초 뒤 시작, 0.5초 이상 늘면 표시). 87306c1 에서만 대기 12쌍 = 이 PR 의 7개 + 5개, 두 빌드 모두 대기 8쌍 (`no_index_column` heap 스캔 등, 87306c1 과 무관), 대기 없음 151쌍. 5개는 TC 실제 값으로 다시 재어 Non-blocking 1 의 숫자를 얻음.
- 센서스 2차: sleep 이 UPDATE/DELETE 안 부질의에 있고 뒤에 다른 클라이언트 DML 이 오는 96쌍 (대상 스캔은 `COMPOSITE_LOCK` 이라 쥐기 대상이 아님). 두 빌드 모두 대기 0쌍.
- 이 PR 의 isolation 러너(ctltool) 실행은 하지 않았습니다: `just ctp` 에 isolation 스위트가 없고 호스트 `ctp.sh` 는 금지. 작성자 결과(WSL release, 3266 에서 7개 3/3 OK, 3235 에서 OK)를 인용합니다.
