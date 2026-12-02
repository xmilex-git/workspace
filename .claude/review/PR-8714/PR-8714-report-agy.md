# PR #8714 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8714](https://github.com/CUBRID/cubrid/pull/8714)
**제목:** [CBRD-28214] Look for a leaf swap leftover at the end of the first overflow page instead of walking the chain
**작성자:** shparkcubrid
**HEAD SHA:** `f1aa70002148460bfcf3a5d2880a4db6b50e9290` (develop merge-base `8e052e99c508141dbdd6dc338b65e437e31d756a`)
**JIRA:** CBRD-28214 (Correct Error, Develop) / 연관: CBRD-27973 (Regress)
**TC PR:** [CUBRID/cubrid-testcases#4421](https://github.com/CUBRID/cubrid-testcases/pull/4421) (`tc/pr-8714` `628eec9596`, 빈 draft) / [CUBRID/cubrid-testcases-private-ex#5118](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5118) (`tc/pr-8714` `2cfcc502f0`, `xmilex-git` Request changes)
**리뷰 일시:** 2026-11-26
**리뷰 결정:** 엔진 PR #8714 Approve / TC PR #5118 보류 (`xmilex-git` 수정 반영 후 재확인) / TC PR #4421 생략 (빈 draft)

> **TL;DR** (Non-blocking): `btree_ovf_dir_find_oid ()`가 제거 목적 조회 미스 시 오버플로 체인을 쓰기 래치로 순회하던 CBRD-27973 병목을 없애고, 이미 고정한 첫 데이터 페이지 끝 슬롯 확인(`btree_ovf_find_swap_leftover ()`)과 분할 시 잔여 객체 유지(`keep_last`)로 대체했다. A/B shell 실행과 38개 TLC + Apalache(정수 `MaxOid >= 1` 전 범위) + 계측 trace 검증이 모두 통과했고, `SA_MODE` 물리 삭제 크래시 틈새는 develop 기존 동작이며 `gha-ci` HEAD 미실행과 TC PR #5118 코멘트 해결만 남았다.

## Summary

- **변경 요약**: 비유니크 B+tree 오버플로 체인에서 `leaf swap` (리프의 유일 객체를 첫 오버플로 페이지 마지막 객체와 바꾸는 2단계 연산) 잔여 객체 탐색을 체인 전체 순회 대신 첫 페이지 끝 확인과 `keep_last` 분할 유도로 바꿈 (`src/storage/btree.c` +213/-116).
- **주요 이슈**: 머지를 막는 결함은 없음. 단, develop 기존 동작인 `BTREE_OP_DELETE_OBJECT_PHYSICAL` 미커밋 크래시 후 `checkdb`/`UPDATE` 누락 틈새, `xmilex-git`이 `#5118`에 남긴 2건 코멘트, HEAD 기준 `gha-ci` 미실행 상태가 남음.
- **확인 필요 사항**: 없음 (그릴 확정: 물리 삭제 크래시 틈새는 후속 이슈 제안으로 남기고, HEAD `gha-ci` 미실행과 TC #5118 제약은 로컬 보고서에만 기록).

---

## Findings

### Non-blocking (should consider)

- `src/storage/btree.c:14112-14142` (`btree_ovf_dir_find_oid ()`): `BTREE_OP_DELETE_OBJECT_PHYSICAL` (`SA_MODE` 단독 실행 모드 `csql -S`, MVCC 다중 버전 동시성 제어 비활성 카탈로그, in-place `btree_update`, `BU_LOCK` 벌크 삭제) 경로가 `leaf swap` 1단계 `sysop` (시스템 작업)을 `log_sysop_commit ()` (`btree.c:11765`)로 커밋한 뒤 2단계 전에 죽으면, 트랜잭션이 롤백되어 살아 남은 행의 OID (객체 식별자)가 첫 페이지 끝에 순서 밖으로 남는다. 잔여 객체 확인 `switch (purpose)`가 제거 목적 4개(`DELETE_VACUUM_OBJECT`, `DELETE_UNDO_INSERT`, `DELETE_OBJECT_PHYSICAL`, `DELETE_OBJECT_PHYSICAL_POSTPONED`)만 보기 때문에, 이후 `checkdb` (`BTREE_OP_CHECK_KEY_OID`)는 `ERROR -544`로 실패하고(계측 `t2db` 재현) `CS_MODE` (클라이언트-서버 모드) `DELETE`/`UPDATE` (`BTREE_OP_INSERT_MVCC_DELID`, `btree.c:35389-35391`)는 debug 빌드 `assert (false)` / release 빌드 `ER_BTREE_UNKNOWN_KEY`를 낸다. merge-base `8e052e99c`에도 같은 `switch (purpose)`가 있던 develop 기존 동작이므로 이번 PR을 막지 않지만, PR #8714가 `btree.c:14064`에서 이미 첫 페이지를 `pgbuf_fix` (페이지 버퍼 고정)하고 있으므로 후속 이슈에서 조회 목적까지 넓히면 추가 페이지 고정 없이 메울 수 있다 (`deleted_mvcc_info` 전달 포함).
  ```c
  switch (purpose) {
    case BTREE_OP_DELETE_VACUUM_OBJECT: case BTREE_OP_DELETE_UNDO_INSERT:
    case BTREE_OP_DELETE_OBJECT_PHYSICAL: case BTREE_OP_DELETE_OBJECT_PHYSICAL_POSTPONED:
      error_code = btree_ovf_find_swap_leftover (thread_p, btid_int, first_ovf_page, oid, ...);
  ```
- [cubrid-testcases-private-ex#5118](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/5118) (`shell/_40_guava/cbrd_28214/cases/cbrd_28214.sh:17,87`): `xmilex-git`이 87행 `vacuum_cost ()`의 `statdump` 전 백그라운드 vacuum 레이스와 17행의 폐기된 v1 `Fix.` 주석 수정을 요청해 `CHANGES_REQUESTED` 상태다. 또한 이 케이스는 비용 회귀(`[1]`~`[4]`)만 다루고 `keep_last` 분할 경로는 다루지 않는다 (`keep_last`는 아래 계측 trace와 TLA+로 별도 검증).
- CI 커버리지: HEAD `f1aa700021`에서 `github-checks/*` 5종(code-style, cppcheck, license, memory-monitor, pr-style)은 통과했으나 `gha-ci`는 HEAD에서 돌지 않았다.

## JIRA -> Engine PR

기준: JIRA `CBRD-28214` (첨부 `design.md`/`test.md`/`test_result.md` 없음) Expected Result와 PR 설명의 변경 항목.

| 항목 | PR 상태 | 판정 |
|---|---|---|
| Expected Result: 롤백된 DELETE/UPDATE의 vacuum 페이지 고정이 커밋 대조군과 비슷한 수준으로 감소 | `8e052e99c` optdebug(assert 활성 디버그 빌드) `[2]`/`[3]` NOK(883,373 / 871,407 vs 7,548) -> HEAD `f1aa700021` 4/4 OK | 충족 |
| 체인 순회 제거 및 첫 페이지 끝 잔여 객체 O(1) 조회 | `btree_ovf_find_swap_leftover ()` (`btree.c:13906`) 구현, 미스 시 추가 페이지 고정 없음 | 충족 |
| 첫 페이지 분할 시 잔여 객체 유지 (`keep_last`) | `btree_ovf_dir_next_separator ()` + `btree_ovf_dir_grow_chain ()` (`split_at = MIN(num/2, num - 2)`) 구현 | 충족 |
| 연관 이슈 CBRD-27973(leaf swap 잔여 안전성) 회귀 없음 | `cbrd_27401` 19/19 OK, `cbrd_27973` 10/10 OK, 계측 2 trace + `checkdb rc=0` | 충족 |

판정: 엔진 PR #8714는 JIRA `CBRD-28214`의 요구사항과 CBRD-27973 불변식을 모두 충족한다.

## TC PRs

기준: PR #8714 Verification 표와 신규 TC 변경분(`cubrid-testcases#4421`, `cubrid-testcases-private-ex#5118`).

| 시나리오 | 근거 | 판정 |
|---|---|---|
| 롤백 DELETE/UPDATE vs 커밋 DELETE `Num_bt_fix_ovf_oids` 비교 (`cbrd_28214`) | `#5118` `cbrd_28214.sh` (`8e052e99c` NOK -> HEAD OK) | 통과 (수정 요청 반영 대기) |
| 기존 `COMPACT` / 잔여 객체 회귀 (`cbrd_27401`, `cbrd_27973`) | 로컬 HEAD CTP 19/19 OK, 10/10 OK | 통과 |
| 크래시 + `keep_last` 2회 분할 후 재시도 / 롤백 미스 | PR 본문 디버그 주입 실험 + 본 리뷰 계측 `Direct`/`Split` trace (`checkdb rc=0`) | 통과 (주입 의존으로 TC 외 검증) |

`#4421`은 빈 draft다. `#5118`의 `cbrd_28214.sh`는 헤더 `;` 위반이 없고 정답 파일 대신 런타임 카운터/건수/`checkdb`로 판정하지만, `xmilex-git`이 지적한 17행 주석과 87행 `vacuum_cost ()` 레이스를 고쳐야 머지 게이트를 열 수 있다.

## TLA+ Verification

TLA+ 검증: 통과 -- `.claude/review/PR-8714/tla/leafswap-leftover-agy`
- 속성:
  - C1 (leaf swap 잔여 객체 첫 페이지 끝 보존/조회 `RetryFindable`, `LeftoverAtFirstEnd`): TLC 통과, IndInv 귀납성 Apalache 통과 (`TLAPS 요청 없음`), 출처 `CBRD-28214` / `btree.c`
  - C2 (`keep_last` 분할 순서/디렉터리 라우팅/정제 `SortedButPending`, `DirMatch`, `DirSorted`, `Routable`, `OvfOrder!Spec`): TLC + Apalache 통과, 출처 `btree_ovf_dir_grow_chain ()`
  - C3 (compaction 잔여 쌍 건너뜀 `Content`, `NoBad`, `Routable`): TLC + Apalache 통과, 출처 `btree_ovf_compact_chain ()`
  - C4 (정규 롤백 미스 시 추가 체인 순회 없음 `MissCostBound: missWalkPages = 0`): TLC + Apalache 통과, 출처 `CBRD-28214` / `btree_ovf_dir_find_oid ()`
  - C5 (중단 범위 스캔 재개 정확성/종료성 `NoDup`, `ExactlyOnce`, `ScanFinishes`): TLC 통과 (liveness), 출처 `btree_range_scan_resume ()` / `btree_compact_leaf_has_stable_object ()`
- 결함: 없음 (모든 head cfg/trace 통과; `SA_MODE` 물리 삭제 크래시는 merge-base 동일 동작으로 Fault Table에 기록)
- mutant: 13개 모두 위반 검출 (`mutant-no-leftover-check`, `mutant-no-keep-last`, `mutant-no-min-split`, `mutant-skip-next-dir`, `mutant-merge-base-walk`, `mutant-no-compact-guard`, `mutant-anchor-processed`, `mutant-resume-blocked` 등) / 살아남은 mutant: 없음
- 경계: `OvfLeftover` (`NOid <= 6`, `NVer <= 2`, `PageCap \in {2, 3}`, `DirCap = 2`), `OvfScanResume` (`NOid <= 5`, `NVer <= 2`, `PageCap = 2`; `scale-versions` `26,821,287` 생성/`4,148,471` 고유 상태, 깊이 39, 702초); `OvfLeftoverIndA` `IndInv` 귀납성은 Apalache(86초, CTI 0건)로 `Pages = 1..4` 고정 아래 정수 `MaxOid >= 1` 전 범위 증명; liveness는 TLC 유한 경계 안에서만 확인 (`TLAPS 요청 없음`)
- trace validation: 수용 2건 (`OvfLeftoverTrace.witness-trace-direct` 8이벤트/9상태, `witness-trace-split` 5이벤트/6상태), 거부 3건 (`reject-no-crash`, `reject-wrong-keep-last`, `reject-wrong-page` 모두 pass)
- 반례: 없음 (`RESULT: OK`, 실행 디렉터리 `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/leafswap-leftover-agy-20261126-181256-2577596`)

## Runtime Verification

- **Develop drift**: `8e052e99c..origin/develop -- src/storage/btree.c` 3커밋 모두 이번 PR 수정 함수와 겹침 없음.
- **컨테이너 Shell CTP A/B (`PR=8714`, `tc/pr-8714` `2cfcc502f06d`, `optdebug`)**:
  - Merge-base `8e052e99c` (`libcubrid.so.11.5` sha256 `7f739f1eebdc2443650f2d6d696a81053d442f5a6f59dd3e6731a2b6a5f86e58`): `cbrd_28214` NOK (`[1] OK`, `[2] NOK`, `[3] NOK`, `[4] OK`; `rolled-back delete 883373, rolled-back update 871407, committed delete 7548`, 코어 0).
  - HEAD `f1aa700021` (`libcubrid.so.11.5` sha256 `e16760a1b068aa6d9f92bc1ab4f66124a913c0d18fb1fcb078da85dcab836fb7`): 3개 스위트 전부 OK (`cbrd_27401` 19/19 OK, `cbrd_27973` 10/10 OK, `cbrd_28214` 4/4 OK, 코어 0).
- **계측 HEAD `optdebug` 트레이스 실행 (`libcubrid.so.11.5` sha256 `910af5dd5f014f7bf2cdfbd28fb68714d66b5c1c9822ded647e99d22f3547539`, `libcubridsa.so.11.5` sha256 `e9af043007c7b663dc9b50be63314c22e0737bb39568dace5b679030facb18a9`)**:
  - Trace 1 (`Direct`, `DONT_REUSE_OID`): `CS_MODE` vacuum `Swap` (`0|4687|138`, `VPID` (볼륨 페이지 식별자) `0|4739`) -> 크래시 -> 재기동 `LeftoverCheck(purpose=10, hit=1)` -> 3페이지 `KeyDump` 정렬 일치 -> 롤백 삭제 `LeftoverCheck(hit=0)` + `DirLookup(found=0, pages_read=3)`; `k=8` 건수 `heap=1915 idx=1915`, `checkdb -S -C --check-btree-entries` `rc=0`.
  - Trace 2 (`Split`, `REUSE_OID`): `CS_MODE` `Swap` (`0|4691|34`, `0|4743`, `auto_restart_server=no`) -> 크래시 -> `csql -S --skip-vacuum` 재사용 삽입 700행으로 `SplitKeepLast(keep_last=1, has_next=1, last_oid=0|4691|34 > next_sep)` 2회 발생 -> `vacuumdb -S` `LeftoverCheck(hit=1)`; `k=8` `heap=2615 idx=2615`, `checkdb` `rc=0`.
  - 기존 동작 재현 (`sa-physdel-checkdb-fail.log`): `SA_MODE` `DELETE` 미커밋 크래시 후 `checkdb`가 `ERROR -544` (`0|4691|34` 미탐색) 보고.
