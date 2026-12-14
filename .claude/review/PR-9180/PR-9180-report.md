# PR #9180 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9180](https://github.com/CUBRID/cubrid/pull/9180)
**제목:** [CBRD-28824] Read the predicate columns of a row again from the record its lock returns
**작성자:** soheejung-cs
**HEAD SHA:** `5a88ebf459` (develop merge-base `6ec6ac955c`)
**JIRA:** CBRD-28824 (Correct Error, Open, 담당 soheejung) / 연관: CBRD-27932 (발견 캠페인, 같은 결함 아님)
**TC PR:** CUBRID/cubrid-testcases#5004 (`tc/pr-9180` d597ae5, 변경 없음 draft) / CUBRID/cubrid-testcases-private-ex#5751 (`3c98abb`, shell TC 1개)
**리뷰 일시:** 2026-12-14
**리뷰 결정:** 엔진 PR Request changes 6327671404 (본문만, 인덱스 경로는 shparkcubrid 인라인 4910578790 과 같아 재게시 안 함), private-ex#5751 Comment 6327671607, testcases#5004 리뷰 없음 (변경 없음)

> **TL;DR** (Blocking): 힙 스캔 경로는 고쳐졌지만, 같은 꼴의 인덱스 조회 경로(`scan_next_index_lookup_heap ()`)는 이 PR 머리에서도 깨진 바이트를 돌려준다. 인덱스가 술어 열이 아닌 다른 열에 있고 `c0` 술어가 데이터 필터로 남는 질의로 재현되며, 같은 helper 호출 한 줄로 고쳐진다. shparkcubrid 가 같은 결함과 수정을 이미 인라인으로 올렸으므로 이 리뷰는 독립 재현 결과와 본문 정정만 더한다.

## Summary

- **변경 요약**: 행을 잠그는 힙 스캔이 락을 얻은 뒤 술어 열을 락이 돌려준 레코드에서 다시 읽는다 (`scan_reread_locked_pred_values ()`).
- **주요 이슈**: 인덱스 조회 경로가 그대로 남아 JIRA Expected Result 가 인덱스 스캔에서 깨진다. PR 본문의 "인덱스 경로는 재현되지 않음", "INT 열을 더하면 develop 도 맞음" 두 문장은 merge-base 빌드 실측과 다르다.
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. (shparkcubrid 리뷰 6327547595 / 인라인 4910578790 과 같음, 독립 재현) `src/query/scan_manager.c:8755` (`scan_next_index_lookup_heap ()`) — 인덱스 조회도 `heap_get_visible_version ()` 이 PEEK 한 레코드로 `eval_data_filter ()` 를 돌린 뒤 `locator_lock_and_get_object_with_evaluation ()` 으로 락을 기다리므로, 술어 열 값이 옛 레코드 바이트를 가리킨 채 결과로 간다.
   - 재현 (UTF-8 DB, 두 세션, 세션 B 의 `delete from t0 where k = 1` 롤백):
     `create table t0 (c0 varchar(10), k int); create index i_k on t0 (k);` / `select c0, hex (c0) from t0 where k > 0 and substr (c0, 1, 6) = c0 using index i_k for update;`
     -> merge-base 와 PR 머리 optdebug 모두 `'가나다'` 가 `A40000EB8298EB8BA4`. 인덱스를 `c1 varchar(10)` 에 둔 표도 같다.
   - PR 본문이 재현을 못 한 시나리오는 인덱스가 `c0` 에 있어 `substr (c0, 1, 6) = c0` 이 key filter (인덱스 키에서 평가하는 필터) 가 된 경우다. 이 경우는 두 빌드 모두 맞다.
   - 락 성공 뒤 `scan_reread_locked_pred_values (thread_p, scan_id, &isidp->scan_pred, &isidp->pred_attrs, &isidp->cls_oid, isidp->curr_oidp, &recdes)` 한 줄을 넣은 머리 기반 optdebug 빌드에서 두 재현이 `EAB080EB8298EB8BA4` 로 나온다 (Runtime Verification).
   - debug 빌드: 값이 열 길이에 가까우면 JIRA 의 `qfile_value_body_size ()` assert 로 서버가 내려간다 (힙 경로와 같은 결과 리스트 경로) / release 빌드: 깨진 바이트가 결과로 나간다.

### Non-blocking (should consider)

2. PR 본문 Remarks 와 TC 헤더의 "INT 열을 더하면 develop 도 맞는 값" — merge-base `6ec6ac955c` optdebug 에서 `t0 (c0 varchar(10), k int)` 힙 스캔도 `A40000EB8298EB8BA4` 로 깨진다 (`t0 (c0, c1 varchar)` 도 같음). 1번을 고치며 본문 문장도 맞추는 것이 좋다.

## JIRA -> Engine PR

기준: Expected Result 가 JIRA 재현 조건에서 성립, design.md 의 변경 구현, 미정 항목 해소. JIRA 에 첨부(design.md, test.md)는 없다.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: FOR UPDATE 가 잠근 행의 값이 최신 버전에서 읽힘 (힙 스캔, JIRA Repro) | 머리에서 `EAB080EB8298EB8BA4`, merge-base 에서 `A40000…` (TC + 프로브 v0) | 충족 |
| 같은 Expected Result, 선택 목록이 `substr`/`nvl`/`case`/`coalesce`/`if`/`trim` 으로 술어 열을 쓰는 경우 | 머리 7/7 맞음, merge-base 6/7 깨짐 (`cast` 만 맞음) | 충족 |
| 같은 Expected Result, 인덱스 조회 경로 (JIRA Additional Information 이 이 호출을 지목) | 머리에서도 깨짐 (Finding 1) | 미충족 |
| 서버가 내려가지 않음 | 힙 경로는 값이 맞으므로 assert 조건이 사라짐. 인덱스 경로는 남음 | 부분 (Finding 1) |
| design.md / 미정 항목 | 첨부 없음 | 해당 없음 |

판정: 미충족 (Finding 1).

## TC PRs

시나리오: 엔진 PR 검증표의 두 행 (기다린 행, 기다리지 않은 행). JIRA test.md 없음.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 기다린 행 `'가나다'` 의 hex | private-ex#5751 케이스 2 | 충족 |
| 기다리지 않은 행 | private-ex#5751 케이스 3, 4 | 충족 |
| (Finding 1 이 고쳐지면) 인덱스 조회 경로의 기다린 행 | 없음 | 미충족 |

- private-ex#5751: `cubrid lockdb` 의 `Wait_for_row` 로 두 세션이 겹친 것을 확인한 뒤 판정한다. 정리(`deletedb`, 로그 삭제) 있음. 본문의 판정(develop NOK 1, PR OK 4) 은 로컬 실행과 같다.
- DESCRIPTION 의 "The table has c0 alone, as the broken bytes show with that record layout" 와 줄바꿈이 깨진 한 줄은 Finding 2 와 함께 고치면 된다.
- testcases#5004: 변경 없는 draft. 시나리오는 모두 private-ex 에 있으므로 리뷰 대상 아님.

판정: 현재 PR 범위는 충족. 인덱스 경로 케이스를 1번 수정과 함께 추가 요청 (Comment).

## TLA+ Verification

해당 없음. diff 는 `locator_lock_and_get_object_with_evaluation ()` 이 돌려준 레코드를 같은 스레드가 한 번 더 디코드하는 호출 하나를 더할 뿐, latch, lock, page fix/unfix 순서, 공유 필드를 바꾸지 않는다 (P39).

## Runtime Verification

- CI 재사용: gha-ci run 48776274194 (머리 `5a88ebf459`, optdebug, `tc/pr-9180` 3c98abb) test_shell shard 37 에서 `cbrd_28824` 포함 78/78 OK.
- fail-before / pass-after (`just ctp shell _06_issues/_26_2h/cbrd_28824`, PR=9180, TC 3c98abb):
  - merge-base `6ec6ac955c` CI optdebug (libcubrid sha256 `04a4a92a…`): NOK 1/4 (케이스 2).
  - 머리 `5a88ebf459` CI optdebug (`cd3643d3…`): OK 4/4.
- 두 세션 프로브 (같은 두 빌드, CS 모드, UTF-8 DB, 매번 `lockdb` 로 A 의 `Wait_for_row` 확인):
  - 힙 경로 v0-v7 (JIRA 재현 + 선택 목록 표현식 7종), `k int` / `c1 varchar` 를 더한 표: 머리 전부 맞음, merge-base `cast` 1건 외 전부 깨짐.
  - 인덱스 경로 i1 (`k` 인덱스), i2 (`c1` 인덱스): 두 빌드 모두 깨짐. i3 (`c0` 인덱스, key filter): 두 빌드 모두 맞음.
  - UPDATE, READ COMMITTED (`set c1 = c0`, `set c0 = concat (c0, '')`, 힙): 두 빌드 모두 맞음.
  - UPDATE, REPEATABLE READ: 힙 `set c1 = c0` 은 merge-base 에서 c1 이 `A40000…` 로 기록, 이 PR 계열 빌드에서 맞음. 인덱스(`i_c1`) `set c0 = c0 || ''` 는 merge-base 에서 깨진 값 기록, 인덱스 패치 빌드에서 맞음 (shparkcubrid 리뷰의 UPDATE 관찰과 같음).
- 인덱스 경로 수정 확인: 머리 + Finding 1 의 한 줄 (로컬 optdebug, libcubrid sha256 `47a98aae…`): i1, i2 모두 `EAB080EB8298EB8BA4` (i1 은 `;plan simple` 로 `Index scan(... i_k ...)` 확인), i3, v0, v2, h1 도 맞음.

## Existing Comments

| 코멘트 | 내용 | 상태 |
|---|---|---|
| shparkcubrid 리뷰 6327547595 (CHANGES_REQUESTED) + 인라인 4910578790 | 인덱스 조회 경로 미수정, RR UPDATE 깨진 값 기록, 같은 한 줄 수정 제안 | 작성자 답 없음. Finding 1 과 같아 재게시하지 않음 |
