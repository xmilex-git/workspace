# PR #8940 코드 리뷰 보고서 (7차, 증분)

**PR:** [CUBRID/cubrid#8940](https://github.com/CUBRID/cubrid/pull/8940)
**제목:** [CBRD-28349] XOR the redo data of a heap update with the undo data body to body when the update changes the length of the record header
**작성자:** shparkcubrid
**HEAD SHA:** `aa3126f3ab` (develop merge-base `9506a1b8e2`; 6차 승인 head `cf5fdeec8e` 위 1커밋 "XOR the bodies of every heap update without a flag in the zipped length", 8파일 +69 -174)
**JIRA:** CBRD-28349 (Improve Function/Performance, Develop) / 연관: CBRD-28650 (2단계 undo, 분리됨)
**TC PR:** CUBRID/cubrid-testcases#4716 (`tc/pr-8940` `d1979d99e5`, 파일 변경 없음, draft) / cubrid-testcases-private-ex#5446 (`3dacbd8ac1`, 6차와 같음)
**리뷰 일시:** 2026-12-11
**리뷰 결정:** 게시 없음(7차 head에 Approve 게시하지 않음: 작성자가 `2a4cf4117f`를 push, 8차로 이어짐) (이력: 12-11 엔진 REQUEST_CHANGES 6294112225 + 인라인 4884070907을 혼합 버전 로그 근거로 게시했다가, 사용자 지시(lockstep 업그레이드만 하고 이 변경은 릴리즈 전이라 혼합 조합은 검토 대상 아님)로 인라인 삭제, 리뷰 dismiss, 본문을 철회 문장으로 교체)

> **TL;DR** (Non-blocking): 이번 커밋은 redo 길이의 형식 표시를 없애고, 홈 레코드를 undo로 가진 heap update를 헤더 길이와 관계없이 본문끼리 XOR합니다. 같은 빌드 안에서 쓰는 쪽과 읽는 5곳이 rcvindex와 undo 이미지로 같은 판단을 하고, AC1(2,274 -> 1,316바이트), `kill -9` 복구, flashback이 모두 맞습니다. develop보다 커지는 모양은 5·6차와 같은 알려진 한계(AC2 둘째 문장)이고, 서로 다른 빌드가 서로의 로그를 읽는 조합은 lockstep 업그레이드라 검토 대상이 아닙니다.

## Summary

- **변경 요약**: `log_diff`가 rcvindex를 받아, `RVHF_UPDATE`/`RVHF_UPDATE_NOTIFY_VACUUM`이고 undo가 홈 레코드(`REC_HOME`, `REC_NEWHOME`)면 헤더 길이와 관계없이 헤더를 빼고 본문끼리 XOR합니다. redo가 홈 레코드가 아니면 `false`를 돌려주고 쓰는 쪽은 diff 없이 압축만 합니다. 읽는 5곳은 레코드의 rcvindex를 넘겨 같은 판단을 합니다. 표시 비트, `LOG_ZIP_LEN_MAX`, `log_diff_recdes_body`는 사라졌습니다.
- **이번 라운드에서 바뀐 것**: 같은 헤더 길이 update도 본문끼리 XOR(redo 헤더가 XOR되지 않아 두 번째 update가 행당 -1~+4바이트), 형식 표시와 `LOG_ZIP_LEN_MAX` 제거.
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `src/transaction/log_compress.c:234-249` — undo가 홈 레코드인 heap update는 무조건 본문끼리 XOR하므로, 앞 컬럼이 헤더 증가분만큼 줄어드는 update와 헤더 길이가 같은 두 번째 update는 develop보다 redo가 큽니다(release 2,000행 행당: `f9 = substr(f9, 1, 84)` 1,313 -> 2,130, 두 번째 update K16 741 -> 745). 고친 AC2 둘째 문장과 PR 본문 "알려진 한계", Remarks "+8바이트"에 기록된 한계(P41)이며, 게시하지 않습니다.

## JIRA -> Engine PR

기준: JIRA Expected Result(AC)가 재현 조건에서 성립하고, 설계 변경이 구현되었으며, 미정 항목이 닫혀야 합니다. 첨부 `design.md`/`test.md`는 없습니다(본문 Implementation과 AC로 판정).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: vacuum 뒤 100바이트 컬럼 하나를 같은 길이로 update하면 행당 로그가 줄어듦 | release 2,000행 S0 2,274 -> 1,316바이트, TC #5446 판정 1 head optdebug OK | 충족 |
| AC2 첫 문장: 헤더 길이가 달라지는 update에서 헤더 밀림 제거 | S1 2,258 -> 1,220, S3(insert 뒤 16 -> 24) 2,329 -> 1,297, S5 2,210 -> 1,179. TLA+ C6 `NoHeaderShift` 통과, develop writer mutant가 위반 | 충족 |
| AC2 둘째 문장: 가변 길이 컬럼의 길이 변화로 생기는 밀림은 범위 밖 | 48모양 중 21개가 develop보다 큼(S2 1,313 -> 2,130, S8 1,161 -> 2,074 등, 5·6차와 같은 모양), PR 본문 "알려진 한계"에 기록 | 범위 밖 |
| AC3: 장애 뒤 복구, HA 복제, 이전 버전 읽기 결과 불변 | `kill -9` 복구 행 같음, flashback 10문장, TC 판정 2~5 OK, TLA+ C1 (HA는 모델만) | 충족 |
| Implementation 2단계: undo를 바뀐 구간만 | CBRD-28650로 분리 | 범위 밖 |

연관 이슈: CBRD-28650은 이 PR의 2단계이고 이 PR이 닫지 않습니다.

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| vacuum 뒤 같은 길이 update 로그 크기 (AC1, AC2 첫 문장) | #5446 판정 1 (`< 1800`) | 통과 |
| rollback, restoredb, kill -9 복구, flashback (AC3) | 판정 2~5 | 통과 |

- #5446 `3dacbd8ac1`는 6차와 같습니다. 이번 head optdebug(`0029c58f`)에서 `just ctp shell _40_guava/cbrd_28349`(`PR=8940`, tc/pr-8940 `3dacbd8ac1`) PASSED 1/1, core 0. develop optdebug의 판정 1 NOK(2,274)는 5차 실측.
- #4716은 파일 변경이 없는 draft입니다.
- 판정: #5446 -> 이번 라운드 게시 없음(6차 Approve 유지, 바뀐 것 없음).

## TLA+ Verification

판정 근거: diff가 WAL 레코드 인코딩(`prior_lsa_gen_undoredo_record_from_crumbs`)과 그것을 읽는 복구(병렬 redo 포함), HA applylogdb, CDC를 바꾸므로 동시성에 닿는 변경입니다(GLOSSARY, ADR 0082). 6차 모델(`tla/redo-diff-body-cf5/`)에서 선택 함수와 표시 비트를 빼고 `log_diff (rcvindex, ...)`의 판단(`HomeUpd`, `DiffOK`, `DiffImg`)을 쓰는 쪽과 읽는 쪽이 공유하도록 새로 만들었습니다. 서로 다른 빌드가 쓴 로그를 읽는 조합은 lockstep 업그레이드와 릴리즈 전 변경이라 범위 밖이며(사용자 결정, 12-11), 모델은 한 빌드만 둡니다.

```
TLA+ 검증: 중단(head 교체) — .claude/review/PR-8940/tla/redo-diff-body-aa3/
- record run 2: TLC 38 cfg 모두 기대대로, Apalache는 타입 추론 실패(TyCode) -> RESULT: FAILED (1)
- 주석 추가 뒤 record run 3: TLC 38 PASS 뒤 head 교체로 중단, Apalache 결과 없음
- 모델은 8차 tla/redo-diff-body-2a4/ 로 이어짐
```

## Runtime Verification

- 빌드: head `aa3126f3ab` 로컬 optdebug(`libcubrid.so` sha256 `0029c58f`), release(`179161ef`), 계측 optdebug(`768d4298`, TLATRACE + code mutant, 패치 `r7-evidence/tla-instrumentation-aa3.patch`). develop `9506a1b8e2` CI tarball optdebug(`a808d7d2`), release(`7c5bc180`). 서버 conf `data_buffer_size=512M`, optdebug는 `supplemental_log=1`.
- 혼합 버전 로그 실행(`r7-evidence/mixed7*.out`)은 범위 밖으로 정해져 판정 근거에서 뺐습니다.
- 로그 크기 A/B(release, 2,000행, `supplemental_log=0`, 1~6차 모양 48개 + 두 번째 update K/N 7개): develop보다 큰 21개는 5·6차와 같은 모양(알려진 한계). 줄어든 15개, 같은 12개. 헤더 길이가 같은 두 번째 update(K8~K40, N7)는 행당 -1~+4바이트(PR 본문 +8바이트 기술과 같은 종류). 행 md5 develop과 같음.
- 같은 빌드끼리 정확성: head optdebug `trace_run.sh`/`trace_mid.sh` flashback 10문장, `kill -9` 복구 행 같음. TC #5446 CTP PASSED.
- CI: 다른 작성자의 CI 결과는 판정 근거로 쓰지 않음(P40).

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| xmilex-git | 6차 Approve 6292397497 (`cf5fdeec8e`) | 고친 AC2 받아들임 | 이번 커밋으로 코드가 바뀌어 다시 리뷰 |
| xmilex-git | 7차 REQUEST_CHANGES 6294112225 | 혼합 버전 로그 | 철회: 인라인 4884070907 삭제, dismiss, 본문 철회 문장 |
| youngjinj, hornetmj | PR | `cf5fdeec8e`에서 Approve | — |
