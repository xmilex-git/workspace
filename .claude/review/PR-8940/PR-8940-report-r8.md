# PR #8940 코드 리뷰 보고서 (8차, 증분)

**PR:** [CUBRID/cubrid#8940](https://github.com/CUBRID/cubrid/pull/8940)
**제목:** [CBRD-28349] XOR the redo data of a heap update with the undo data body to body when the update changes the length of the record header
**작성자:** shparkcubrid
**HEAD SHA:** `2a4cf4117f` (develop merge-base `9506a1b8e2`; 7차 `aa3126f3ab` 위 1커밋 "Take a diff that log_diff refuses on read for a corrupted log", 4파일 +57 -16)
**JIRA:** CBRD-28349 (Improve Function/Performance, Develop) / 연관: CBRD-28650 (2단계 undo, 분리됨)
**TC PR:** CUBRID/cubrid-testcases#4716 (파일 변경 없음, draft) / cubrid-testcases-private-ex#5446 (`3dacbd8ac1`, 6차와 같음)
**리뷰 일시:** 2026-12-11
**리뷰 결정:** 엔진 Approve 게시(review 6297581726, 2026-12-11, commit `2a4cf4117f`), #5446 게시 없음(6차 Approve 6292397610 유지), #4716 게시 없음

> **TL;DR** (Non-blocking): 이번 커밋은 읽는 쪽 5곳이 `log_diff`의 `false`(undo는 홈 레코드인데 redo가 아닌 heap update diff)를 깨진 로그로 보고 멈추게 하고, `log_diff`의 오프셋 계산을 조건문 밖으로 옮겼습니다. 같은 빌드가 쓴 로그에서 쓰는 쪽은 그런 diff를 만들지 않으므로 새 `assert (false)`는 닿지 않고(TLA+ C7), 쓰는 쪽 인코딩은 7차와 같습니다. 찾은 사항은 없고, develop보다 커지는 모양은 6·7차와 같은 알려진 한계입니다.

## Summary

- **변경 요약**: 복구(`log_rv_get_unzip_and_diff_redo_log_data`)는 `false`면 `assert (false)` + `logpb_fatal_error`, HA(`la_get_zipped_data`)와 CDC(`cdc_get_recdes` 두 곳)는 `assert (false)` + `ER_IO_LZ4_DECOMPRESS_FAIL`. HA는 `is_overflow`일 때 호출자가 `malloc`한 `*data`를 풀어 줍니다(`NULL` 반환으로 잃어버리는 버퍼). `log_diff`는 같은 결과를 내도록 정리만 했습니다.
- **이번 라운드에서 바뀐 것**: 읽는 쪽의 반환값 검사. 쓰는 쪽 결과는 7차와 같음(release 크기 15모양 중 14 같음, 1모양 행당 1바이트 차).
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `src/transaction/log_compress.c:234-251` — undo가 홈 레코드인 heap update는 무조건 본문끼리 XOR하므로, 앞 컬럼이 헤더 증가분만큼 줄어드는 update와 헤더 길이가 같은 두 번째 update는 develop보다 redo가 큽니다(7차 release 2,000행 행당: `f9 = substr(f9, 1, 84)` 1,313 -> 2,130, 두 번째 update K16 741 -> 745). 고친 AC2 둘째 문장과 PR 본문 "알려진 한계"에 기록된 한계(P41)이며, 게시하지 않습니다.

새 `assert (false)` 4곳의 상태(P3): 셋 모두 `is_diff`(diff undoredo 레코드)이고 `log_diff`가 `false`인 경우, 즉 rcvindex가 `RVHF_UPDATE`/`RVHF_UPDATE_NOTIFY_VACUUM`, undo가 홈 레코드, redo가 홈 레코드가 아닌 경우입니다. 쓰는 쪽(`prior_lsa_gen_undoredo_record_from_crumbs`)은 같은 판단에서 `is_diffed`가 `false`면 diff 레코드를 만들지 않으므로(`is_diff = is_redo_zip && is_diffed`), 같은 빌드가 쓴 로그에서는 닿지 않습니다. 서로 다른 빌드의 로그는 범위 밖(lockstep 업그레이드, 릴리즈 전 변경)입니다.

## JIRA -> Engine PR

기준: JIRA Expected Result(AC)가 재현 조건에서 성립하고, 설계 변경이 구현되었으며, 미정 항목이 닫혀야 합니다. 첨부 `design.md`/`test.md`는 없습니다(본문 Implementation과 AC로 판정).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: vacuum 뒤 100바이트 컬럼 하나를 같은 길이로 update하면 행당 로그가 줄어듦 | release 2,000행 S0 2,274 -> 1,316바이트(7차, 이번 head에서 같은 값), TC #5446 판정 1 head optdebug OK | 충족 |
| AC2 첫 문장: 헤더 길이가 달라지는 update에서 헤더 밀림 제거 | S1 2,258 -> 1,220, S3 2,329 -> 1,297, S5 2,210 -> 1,179(7차; 이번 head 같음). TLA+ C6 `NoHeaderShift` | 충족 |
| AC2 둘째 문장: 가변 길이 컬럼의 길이 변화로 생기는 밀림은 범위 밖 | 7차 48모양 중 21개가 develop보다 큼, PR 본문 "알려진 한계" | 범위 밖 |
| AC3: 장애 뒤 복구, HA 복제, 이전 버전 읽기 결과 불변 | `kill -9` 복구 행 같음, flashback 10문장(두 probe), TC 판정 2~5 OK, TLA+ C1·C7 (HA는 모델만) | 충족 |
| Implementation 2단계: undo를 바뀐 구간만 | CBRD-28650로 분리 | 범위 밖 |

연관 이슈: CBRD-28650은 이 PR의 2단계이고 이 PR이 닫지 않습니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| vacuum 뒤 같은 길이 update 로그 크기 (AC1, AC2 첫 문장) | #5446 판정 1 (`< 1800`) | 통과 |
| rollback, restoredb, kill -9 복구, flashback (AC3) | 판정 2~5 | 통과 |

- #5446 `3dacbd8ac1`는 6차와 같습니다. head `2a4cf4117f` optdebug(`d704b18e`)에서 `just ctp shell _40_guava/cbrd_28349`(`PR=8940`, tc/pr-8940 `3dacbd8ac1`, CTP `2306858`) PASSED 1/1, core 0.
- #4716은 파일 변경이 없는 draft입니다.
- 판정: #5446 -> 게시 없음(6차 Approve 6292397610 유지).

## TLA+ Verification

판정 근거: diff가 WAL 레코드를 읽는 복구(병렬 redo 포함), HA applylogdb, CDC의 처리를 바꾸므로 동시성에 닿는 변경입니다(GLOSSARY, ADR 0082). 7차 모델(`tla/redo-diff-body-aa3/`, 혼합 버전 부분은 사용자 결정으로 뺌)을 `tla/redo-diff-body-2a4/`로 옮겨, 새 `assert (false)`의 근거인 C7 `NoReaderRefusal`(같은 빌드가 쓴 diff 레코드에서 읽는 쪽이 거절을 만나지 않음)과 그 mutant(`no-diffed-guard-read`)를 더했습니다. 계측 빌드는 이번 head 위에 다시 만들었습니다.

```
TLA+ 검증: 통과 — .claude/review/PR-8940/tla/redo-diff-body-2a4/
- 주장: C1 NoBadRcv/Ha/Cdc, C2a AlignedIffHomeUpdate, C2b FormatUnchanged, C2c RefusedIsRaw,
  C7 NoReaderRefusal(신규), C3 Shrinks, C6 NoHeaderShift -> 모두 성립
- TLC: 본 cfg 6,505,188/1,533,929 상태 depth 15, scale-3 26,927,240/4,176,885 depth 23,
  table-all-pairs 7,471,772/2,947,037 depth 9
- mutant 15개 모두 해당 주장 위반(C7: no-diffed-guard-read -> NoReaderRefusal)
- witness 8개(알려진 한계 NoGrowth, NoGrowthSameHeader 포함) 기대대로 위반
- trace: 계측 빌드 실행 4개 수용(run1 + code mutant 3), 변조 9개 거절
- Apalache IndInv: 한 cfg는 3600 s 시간 초과(반례 없음) -> P63대로 conjunct 그룹 x transition
  part 17 cfg로 나눠 모두 pass(789~2995 s), CTI 없음
- record run 2 (run dir redo-diff-body-2a4-20261211-192337-2981001): 56 cfg PASS, RESULT: OK
```

## Runtime Verification

- 빌드: head `2a4cf4117f` 로컬 optdebug(`libcubrid.so` sha256 `d704b18e`), release(`b732094b`), 계측 optdebug(`f9503945`, 패치 `r8-evidence/tla-instrumentation-2a4.patch`). 서버 conf `data_buffer_size=512M`, optdebug는 `supplemental_log=1`.
- 같은 빌드 정확성: optdebug `trace_run.sh`, `trace_mid.sh` 모두 flashback 10문장, `kill -9` 복구 행 같음. TC #5446 CTP PASSED 1/1.
- 크기: release `size_ab.sh`, `hm_probe.sh`, `small_probe.sh` 15모양을 7차 head 값과 비교해 14개 같음, K8 두 번째 update 1186/742 -> 1185/741(행당 1바이트).
- 새 검사의 발화: 계측 빌드의 `base_writer` code mutant(쓰는 쪽만 develop처럼 0번 바이트부터 XOR)에서 CDC는 `cdc_get_recdes`의, 복구는 `log_rv_get_unzip_and_diff_redo_log_data`의 새 `assert (false)`에 걸렸습니다(core 2개, 백트레이스 `r8-evidence/out/core-base-bt.txt`, core 삭제). release에서 이 경로의 `ER_IO_LZ4_DECOMPRESS_FAIL`/`logpb_fatal_error` 동작은 돌리지 않았습니다(같은 빌드에서는 닿지 않는 경로).
- CI: 다른 작성자의 CI 결과는 판정 근거로 쓰지 않음(P40).

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| xmilex-git | 7차 REQUEST_CHANGES 6294112225 | 혼합 버전 로그 | 철회: 인라인 4884070907 삭제, dismiss, 본문 철회 문장 |
| shparkcubrid | 7613383454 | 플래그 제거와 단순화 설명, 재리뷰 요청 | 이번 리뷰로 답함 |
| youngjinj, hornetmj | PR | `cf5fdeec8e`에서 Approve | — |
