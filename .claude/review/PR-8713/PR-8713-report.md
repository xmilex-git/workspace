# PR #8713 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8713](https://github.com/CUBRID/cubrid/pull/8713)
**제목:** [CBRD-28244] Re-fetch sort originals with an ordinary page fix instead of pgbuf_simple_fix
**작성자:** shparkcubrid
**HEAD SHA:** `b39d5def74` (develop merge-base `e3bbe664b5`, 이후 develop에 같은 파일 변경 없음)
**JIRA:** CBRD-28244 (Correct Error, Open) / 연관: CBRD-28226 (같은 누수 경로), CBRD-25728, CBRD-26425
**TC PR:** CUBRID/cubrid-testcases#4420 (`tc/pr-8713` `4fe753d3`, 빈 draft) / cubrid-testcases-private-ex#5117 (`bf36a73a`, shell 1건)
**리뷰 일시:** 2026-11-25
**리뷰 결정:** 엔진 PR Approve (top-level 본문만) / private-ex#5117 Approve / cubrid-testcases#4420 리뷰 없음(빈 draft, 머지 때 닫기)

> **TL;DR** (Non-blocking): 정렬 출력이 원본 튜플을 다시 읽을 때 `pgbuf_simple_fix`(래치 없이 fix 수만 올리는 fix) 대신 일반 READ fix를 쓰도록 바꾼 3파일 변경으로, 결함 없음. develop에서 누수가 재현되고(TC NOK 1023 -> 863) PR head에서는 사라지며(CI 1회 + 로컬 3회 OK), TLA+ 모델과 계측 빌드 trace 검증도 통과했다.

## Summary

- **변경 요약**: `qfile_put_next_sort_item ()`의 재조회(정렬 키에 실리지 않은 원본 튜플을 입력 리스트 페이지에서 다시 읽기)를 `qmgr_get_old_page_read_only ()` / `qmgr_free_old_page_and_init ()`로 바꾸고, 쓰지 않게 된 `qmgr_*_simple_fix` 두 함수와 매크로를 지움
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음 (JIRA에 `design.md` / `test.md` 첨부 없음, 아래 표에 기록)

---

## Findings

없음

검토 범위: diff 3파일 전부, `qmgr_get_old_page_read_only ()` / `qmgr_free_old_page ()`(지운 함수와 membuf·interrupt 처리가 같고 fix만 READ 래치로 다름), `pgbuf_fix_release ()`의 direct victim(victim을 기다리는 스레드에 LRU를 거치지 않고 바로 넘겨줄 BCB(버퍼 프레임 하나의 제어 블록)로 찍힌 것) 무효화, `pgbuf_lockfree_fix_ro ()` / `pgbuf_lockfree_unfix_ro ()`, `pgbuf_unlatch_bcb_upon_unfix ()`의 VOID zone(어느 LRU 리스트에도 없어 victim 후보가 되지 못하는 BCB 상태) 복귀(`pgbuf_unlatch_void_zone_bcb ()`), `pgbuf_get_direct_victim ()`, 병렬 정렬 워커의 put 경로(`sort_copy_sort_info ()`로 워커마다 출력 파일 분리, 입력 리스트는 `qfile_close_list ()`로 닫힌 뒤 정렬).
- 이제 재조회가 head 페이지에 READ 래치를 쥔 채 `qfile_add_overflow_tuple_to_list ()`에서 overflow 페이지를 WRITE로 fix한다. overflow 페이지는 자기 head 페이지를 거쳐서만 닿고 출력 파일은 워커 전용이라, head 페이지를 기다리며 다른 페이지를 쥐는 스레드가 없다(순환 없음).
- `pgbuf_simple_fix ()`의 남은 호출자는 `file_sector_map_dealloc_temp ()`, `file_destroy ()` 두 곳이고 둘 다 `need_fix = false`(direct victim이면 NULL 반환, 무효화 안 함)다.
- Step 3b(주석·include·magic number·prototype 순서): 새 주석·새 파일 없음, 해당 없음.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| ER1: 병렬 정렬을 몇 번 해도 버퍼를 다시 채우면 lru1+2+3 이 풀 크기로 돌아옴 | develop(e3bbe664b, optdebug) TC NOK `before=1023 after=863`; PR head CI OK, 로컬 3/3 OK; TLA+ C1 | 충족 |
| ER2: 재조회가 일반 fix와 같은 BCB 프로토콜을 따라 혼용 시 스핀·래치 누수 없음 | 재조회도 `pgbuf_fix`/`pgbuf_unfix`; TLA+ C2(일반 READ·WRITE fix와 혼용, deadlock 검사 포함) 통과, merge-base simple fix mutant는 deadlock·NoLatchLeak·NoRWConflict 위반 | 충족 |
| `design.md` 변경 항목 / 미정 항목 | JIRA에 `design.md` 첨부 없음(첨부는 `SimpleFix.tla` 하나). 본문 "따라서 재조회를 READ 래치 일반 fix로 바꾸고 ... 지운다"는 diff와 일치 | 충족 (첨부 없음 기록) |

연관 이슈: CBRD-28226(같은 VOID zone 누수, 원인 경로 simple fix/unfix)은 이 PR로 원인 경로가 없어진다. 재현 조건(16M 버퍼, `parallel(32)`)이 같은 TC로 확인됨.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 병렬 ORDER BY 후 BCB 누수 (PR 표 "BCB 누수") | private-ex#5117 `shell/_40_guava/cbrd_28244` | 통과 |
| 정렬 시간 (PR 표 "정렬 시간") | 성능 측정, TC 대상 아님 (작성자 instructions 수치) | 해당 없음 |
| 결과 동일성 (병렬·직렬 ORDER BY, DISTINCT, overflow 튜플) | 기존 sql/medium 전체 CI 통과 (run 45366968968) | 통과 |
| JIRA `test.md` 시나리오 | 첨부 없음 | 해당 없음 |

- #5117: 케이스가 trace로 ORDER BY에 병렬 워커가 붙었는지 먼저 확인하고(아니면 NOK), statdump `Num_data_page_lru1+2+3`(LRU 리스트에 있는 BCB 수) 차이 16 이하를 OK로 본다. develop NOK(작성자 612, 이번 실행 863), PR OK로 PR 본문 주장과 일치. shell 케이스라 answer 파일은 없다.
- #4420: 변경 없는 빈 draft. 엔진 PR 머지 때 닫으면 된다.

판정: TC 승인 가능.

## TLA+ Verification

```
TLA+ 검증: 통과 — .claude/review/PR-8713/tla/sort-refetch (SortRefetch, PR head b39d5def74)
- 속성: C1 safety(NoVoidLeak, VOID zone에 fix·래치·배정 없이 남는 BCB 없음) TLC 통과, IndInv 귀납성: Apalache (CBRD-28244 ER1, CBRD-28226 ER)
        C2 safety+deadlock(NoLatchLeak, NoRWConflict, idle 경로 스핀 없음) TLC 통과, IndInv 귀납성: Apalache (CBRD-28244 ER2, PR Purpose 2)
        C3 safety(SafeRead, 쥔 BCB를 direct victim 대기자가 받지 않음) TLC 통과, IndInv 귀납성: Apalache (PR Remarks, pgbuf_get_direct_victim assert)
        TLAPS 요청 없음
- 결함: 없음
- mutant: 7개 모두 위반 검출 (merge-base simple fix 4종: 누수 depth 13 = CBRD-28226 순서, idle 스핀 deadlock, 래치 누수, R/W 충돌;
          unfix의 VOID 복귀 제거, lock-free unfix의 fcnt != 1 제거, fix의 direct victim 무효화 제거) / 살아남은 mutant: 없음
- 경계: 재조회 2, WRITE fix 1, 배정자 1, 대기자 1 (반복 2/1/2/2), scale 재조회 3 (657만 상태); IndInv 귀납성은 Apalache로 반복 상한 전 범위(역할 집합 고정)
- trace validation: 수용 3건(21, 18, 510 이벤트), 거부 3건; 계측 optdebug b39d5def74 + TLATRACE, libcubrid c79b199b, parallel(32) ORDER BY 1회 275,571 이벤트
- 반례: 메인 cfg 없음. trace가 모델에 없던 경로(temp 페이지가 LRU zone 3에서 unfix될 때 unfix 스레드가 직접 direct victim 배정) 하나를 드러내 모델 오류로 분류, Unlatch에 추가 후 전부 재검사
- RESULT: OK (22 cfgs, run sort-refetch-20261125-103354-3536246; scale 657만 상태, Apalache 85 s, long trace 676 s)
```

이 모델이 다루지 않는 것: dirty 플래그와 flush 대기(배정을 과대 근사), 같은 스레드의 중첩 fix, 래치 대기 중 interrupt, 두 번째 페이지(overflow)와의 래치 순서(위 Findings 근거로 대신).

## Runtime Verification

- CI(gha-ci run 45366968968, head `b39d5def74`, optdebug, `tc/pr-8713` testcases `4fe753d3` / private-ex `bf36a73a`): build debug/release, sql 17,881, medium 975, shell 3,682(`cbrd_28244` OK 35 s), sql_by_cci 모두 pass.
- fail-before: develop merge-base CI tarball `e3bbe664b5` optdebug(libcubrid.so `6e6f0b41`), `just ctp shell _40_guava/cbrd_28244` PR=8713 -> NOK `before=1023 after=863`.
- pass-after 반복: PR head CI tarball optdebug(libcubrid.so `f78ad040`), 같은 케이스 3회 -> 3/3 PASSED.
- trace 기록: 계측 빌드 CS 모드, `data_buffer_size=16M`, `sort_buffer_size=256K`, 30만 행, `parallel(32)` ORDER BY(trace `parallel workers: 32`).
- 하지 않은 것: release 빌드 성능 A/B(작성자 표의 instructions 수치를 인용, 재측정 안 함).
