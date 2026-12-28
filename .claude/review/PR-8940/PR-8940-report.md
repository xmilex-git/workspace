# PR #8940 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#8940](https://github.com/CUBRID/cubrid/pull/8940)
**제목:** [CBRD-28349] XOR the redo data of a heap update with the undo data body to body when the update changes the length of the record header
**작성자:** shparkcubrid
**HEAD SHA:** `9f22d395f8` (develop merge-base `9506a1b8e2`)
**JIRA:** CBRD-28349 (Improve Function/Performance, Confirmed) / 연관: CBRD-28650 (2단계 undo, 분리됨), CBRD-28352 (슬롯 페이지 압축, 다른 결함)
**TC PR:** CUBRID/cubrid-testcases#4716 (`tc/pr-8940` `d1979d99e5`, 변경 없음) / cubrid-testcases-private-ex#5446 (`tc/pr-8940` `1d7374974b`, `cbrd_28349.sh` 추가)
**리뷰 일시:** 2026-12-07
**리뷰 결정:** 엔진 PR Request changes (P41: PR과 JIRA가 내건 완료 조건을 재현 실측이 어김) / TC PR #5446 게시 안 함 (P19) / #4716 리뷰 없음 (변경 없음)

> **TL;DR** (Blocking): 읽는 쪽 5곳의 복원, 이전 형식과 섞인 로그의 복구, 이전 바이너리의 기동 거부는 실행과 TLA+ 모델에서 모두 맞습니다. 다만 디스크에서 앞에 놓인 가변 컬럼이 헤더가 늘어난 만큼 줄어드는 update는 redo가 develop보다 커집니다(vacuum 뒤 `f9 = substr(f9, 1, 84)`: 행당 1,313 -> 2,130바이트). 이는 JIRA AC2와 PR 본문의 "늘어난 경우는 없습니다"에 어긋납니다.

## Summary

- **변경 요약**: 힙 update의 undo/redo 레코드 헤더 길이가 다르면 redo 본문을 undo 본문과 본문 시작점끼리 XOR합니다. redo 길이에 `LOG_DIFF_BODY_ALIGNED_LEN_FLAG`(0x40000000)를 세우고, 읽는 쪽(복구, HA, CDC/flashback) 5곳이 이 플래그로 되돌리는 방법을 고릅니다.
- **주요 이슈**: 길이가 바뀌는 update 가운데 바뀐 컬럼 뒤의 본문이 헤더 증가분만큼 앞으로 당겨지는 모양에서, 로그가 develop보다 늘어납니다(Finding 1).
- **확인 필요 사항**: 없음 (수정 제안: 레코드마다 두 XOR 결과 중 0이 아닌 바이트가 적은 쪽을 남기고 플래그로 표시)

---

## Findings

### Blocking (must fix)

1. `src/transaction/log_append.cpp:806-812` — 헤더 길이가 다르면 무조건 `log_diff_recdes_body`(본문 시작점끼리 XOR)를 씁니다. 바뀐 가변 컬럼이 헤더 증가분(vacuum 뒤 16바이트, insert 뒤 8바이트)만큼 줄면, 그 컬럼 뒤의 본문은 이전 레코드와 같은 자리에 옵니다. develop의 `log_diff`는 이 부분을 0으로 만들지만 이 PR은 16바이트 어긋나게 XOR합니다. 그 결과 redo가 develop보다 커집니다. 근거(optdebug와 release, 행 2,000개, 100자 `VARCHAR` 10개, vacuum 뒤, 행당 로그 append 증가량):

   | update | develop 9506a1b8e2 optdebug / release | 이 PR 9f22d395f8 optdebug / release |
   |---|---|---|
   | `f3`를 같은 길이 새 값으로 (PR 표와 같은 경우) | 2,274 / 2,273 | 1,316 / 1,316 |
   | `f9 = substr(f9, 1, 84)` | 1,313 / 1,313 | 2,130 / 2,130 |
   | 15자 `f9`를 `''`로 | 1,161 / 1,161 | 2,074 / 2,074 |
   | `f5 = substr(f5, 1, 84)` | 1,753 / 1,753 | 1,745 / 1,745 |
   | `f0 = substr(f0, 1, 84)` | 2,258 / 2,258 | 1,220 / 1,220 |

   계측 빌드 trace에서도 같은 update 5행의 redo는 0이 아닌 바이트가 900~912개입니다. `log_diff`로 만들었다면 123~129개입니다. TLA+ 모델에서는 C5(`NoGrowth`)가 P4 쌍에서 깨집니다. 두 결과 중 0이 아닌 바이트가 적은 쪽을 고르는 후보(`fix_min`)는 C1~C5를 모두 통과합니다.

## JIRA -> Engine PR

기준: JIRA Expected Result(AC)가 재현 조건에서 성립하고, 설계 변경이 구현되었으며, 미정 항목이 닫혀야 합니다. 첨부 `design.md`/`test.md`는 없습니다(본문 Implementation과 AC로 판정).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: vacuum 뒤 100바이트 컬럼 하나를 같은 길이로 update하면 행당 로그가 줄어듦 | 2,274 -> 1,316바이트 (TC #5446 1번: develop NOK, PR OK; 같은 측정 A/B) | 충족 |
| AC2: 길이가 바뀌는 update에서 행당 로그가 늘지 않음 | `f9` 16바이트 축소 1,313 -> 2,130, `f9`를 `''`로 1,161 -> 2,074 | 미충족 (Finding 1) |
| AC3: 장애 뒤 복구, HA 복제, 이전 버전 읽기 결과 불변 | 복구: TC 3·4번, kill -9 probe, 신·구 혼합 로그 복구 모두 행 같음. HA: 작성자의 2노드 실행과 모델 C1(ha). 이전 버전 읽기: undo를 바꾸지 않음(코드) | 충족 (HA는 런타임 미확인) |
| Implementation 1단계: redo가 헤더 길이 차이로 통째로 남지 않게 함 | 본문끼리 XOR. JIRA의 "밀린 길이를 더 적습니다" 대신 플래그 1비트와 헤더 재계산을 씀 (PR 본문에 이유) | 충족 |
| Implementation 2단계: undo를 바뀐 구간만 | CBRD-28650로 분리 (JIRA 댓글 2026-12-05) | 범위 밖 |

연관 이슈: CBRD-28650은 이 PR의 2단계이고 이 PR이 닫지 않습니다. CBRD-28352는 슬롯 페이지 압축의 qsort 비용으로, 같은 결함이 아닙니다.

## TC PRs

기준: 엔진 PR 검증 표의 행과 JIRA `test.md`(없음)의 시나리오가 TC PR 본문이나 변경 파일에 있어야 합니다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| vacuum 뒤 update 로그 크기 | #5446 1번 (기준 1,800바이트) | 통과 |
| rollback | #5446 2번 | 통과 |
| restoredb (redo) | #5446 3번 | 통과 |
| commit 뒤 kill -9, 미commit 진행 중 | #5446 4번 | 통과 (soheejung-cs 지적 2건 미반영) |
| flashback | #5446 5번 | 통과 |
| REPEATABLE READ 이전 버전 읽기 | TC 없음, PR이 undo를 바꾸지 않음 | 해당 없음 |
| HA 복제 | #5446 본문이 "이 TC에 없음"으로 명시, 작성자 수동 실행 | 부분 |
| 길이가 바뀌는 update의 로그 크기 (AC2) | TC 없음 | 미충족 (Finding 1과 함께) |

- #5446 파일 검토: shell 케이스라 answer 파일은 필요 없습니다. 본문 주장(수정 전 1번만 NOK 2,273바이트, 수정 후 5개 OK 1,316바이트)은 로컬 실행(2,274 NOK / 1,316 OK)과 맞습니다. soheejung-cs의 12-04 리뷰(`auto_restart_server=no`, `sleep` 대기, 룰북 형식 5건)는 head `1d7374974b`에 아직 반영되지 않았습니다.
- #4716은 변경이 없는 draft입니다(초기화 커밋만). 머지 때 닫으면 됩니다.
- 판정: #5446은 기존 리뷰 항목 반영이 남아 있고, Finding 1을 고치면 AC2 케이스가 추가로 필요합니다.

## TLA+ Verification

판정 근거: diff가 WAL 레코드 인코딩(`prior_lsa_gen_undoredo_record_from_crumbs`)과 그 레코드를 읽는 복구(병렬 redo 포함), HA applylogdb, CDC 경로를 바꾸므로 동시성에 닿는 변경입니다(GLOSSARY, ADR 0082).

```
TLA+ 검증: RESULT: FAILED (1) — 실패는 C5 hole cfg(claim-ac2-no-growth) 하나, 나머지 35개 cfg 통과 — .claude/review/PR-8940/tla/redo-diff-body/ (run dir redo-diff-body-20261207-180130-4144855)
- 속성: C1 equivalence(읽는 쪽 3종이 원래 redo를 복원, 신·구 혼합 로그 포함) TLC 통과, IndInv 귀납성 Apalache(core 쌍)
        C2a safety(정렬 대상 = 자격 있는 update) TLC 통과 / C2b equivalence(그 밖의 레코드는 develop과 같은 바이트) TLC 통과
        C3 safety(AC1, 본문이 같으면 0) TLC 통과 / C4 environment(구 바이너리는 신 레코드를 읽지 않음, 다운그레이드는 런타임 FATAL -81) TLC 통과
        C5 safety(AC2, develop보다 늘지 않음) TLC 실패: claim-ac2-no-growth 깊이 5, P4 쌍 — 런타임 재현됨(Finding 1)
- 결함: H1 = C5. 코드 cfg 실패. 런타임 재현: head optdebug 3ca7418e, f9 16바이트 축소 1,313 -> 2,130바이트/행, trace 5레코드 nz 900~912 vs log_diff 123~129. 후보 수정 cfg(fix_min) 통과(C1, C2b, C5, 상태 4,459,898)
- mutant: 12개 모두 위반 검출 (base_writer, rcv/ha/cdc_ignores_flag, ha_undo_stale, xor_header, no_type/len/hdr_len/rcv_check, no_zip_len_max, downgrade) / 살아남은 mutant: 없음 / dead expression: 없음
- 경계: SmallPairs 11쌍 MaxRecs 2 MaxCrash 1 (상태 4,459,898, 깊이 16), scale core 쌍 MaxRecs 3 MaxCrash 2 (24,401,330), 이미지 119개 전 쌍 MaxRecs 1 (7,467,146); IndInv 16개 conjunct 귀납성은 Apalache 통과, MaxCrash 전 범위(MaxRecs 2, core 쌍, 1,281초). TLAPS 요청 없음
- trace validation: 수용 5건(run1 + code mutant 4건을 짝 모델 mutant로), 거부 7건(변조 3건 + code mutant 4건을 올바른 모델로)
- 반례: C5 반례 1종(hole, 런타임 재현). 가정 A1(한 레코드 data < 2^30바이트) 밖에서는 HA가 압축 안 된 길이를 잘못 읽음(witness-huge-raw-ha), develop은 2^31까지 맞음 — 도달 경로 없음
```

## Runtime Verification

- 빌드: head optdebug 로컬(`libcubrid.so` sha256 `3ca7418e`), head release 로컬(`52c19554`), 계측 optdebug 로컬(`8e47c9d5`, TLATRACE 161줄 추가), develop 9506a1b8e2 optdebug CI tarball(`a808d7d2`, run 47294237544). develop 9506a1b8e2 release CI tarball(`7c5bc180`). PR head의 CI tarball은 서버에 없음.
- TC #5446 (`tc/pr-8940` `1d7374974b`, `just ctp shell`): develop optdebug 1번 NOK(2,274바이트), 2~5번 OK / PR optdebug 5개 OK(1,316바이트).
- 로그 크기 A/B(optdebug와 release, 2,000행, 시간은 재지 않음): Finding 1 표. 두 빌드 종류의 값이 같고, S0은 PR 본문 release 값(2,274 / 1,316)과 맞음.
- 정확성 probe(5행, update 모양 4종, flashback, kill -9 복구): head optdebug, head release, head optdebug + `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 모두 flashback update 10건, 복구 뒤 행 같음, assert/glibc 메시지와 core 없음.
- 신·구 혼합: develop이 쓰고 kill -9 한 로그를 PR이 복구 -> 행 같음. PR이 쓴 로그로 develop 기동 -> `log_rv_get_unzip_log_data` FATAL(-81)로 거부, 다시 PR로 기동 -> 행 같음.
- code mutant(계측 빌드, env): 복구가 플래그를 무시하면 정렬 레코드 5건 디코드 해시 불일치(미commit 레코드라 undo가 되돌려 행은 같음), CDC가 무시하면 flashback이 "schema (dba.t) has been changed"로 실패. writer 가드 5종(rcvindex, 타입, 길이, 헤더 길이 비교, develop 동작)은 결과를 바꾸지 않음 -> PR 본문의 구조적 주장(C2a)으로만 죽음.
- CI: 다른 작성자의 CI 결과는 판정 근거로 쓰지 않음(P40).

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| greptile-apps | `log_compress.c:225` | 정렬되지 않은 헤더 주소에서 `OR_HEADER_SIZE` | `9f22d395f8`에서 지역 변수 복사로 수정됨, 답글 없음 |
