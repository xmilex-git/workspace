# PR #8940 코드 리뷰 보고서 (2차)

**PR:** [CUBRID/cubrid#8940](https://github.com/CUBRID/cubrid/pull/8940)
**제목:** [CBRD-28349] XOR the redo data of a heap update with the undo data body to body when the update changes the length of the record header
**작성자:** shparkcubrid
**HEAD SHA:** `bd0b9feeb2` (develop merge-base `9506a1b8e2`; 1차 리뷰 `9f22d395f8`)
**JIRA:** CBRD-28349 (Improve Function/Performance, Develop) / 연관: CBRD-28650 (2단계 undo, 분리됨)
**TC PR:** CUBRID/cubrid-testcases#4716 (`tc/pr-8940` `d1979d99e5`, 변경 없음) / cubrid-testcases-private-ex#5446 (`tc/pr-8940` `de7f27b726`, `shell/_40_guava/cbrd_28349` 추가)
**리뷰 일시:** 2026-12-08
**리뷰 결정:** 엔진 PR Request changes (P41: JIRA AC2와 PR 본문의 크기 조건을 재현 실측이 어김; 게시 review 6239698297, 인라인 4840175278) / TC PR #5446 Comment (review 6239698837) / #4716 리뷰 없음 (변경 없음)

> **TL;DR** (Blocking): 1차에서 지적한 `f9` 16바이트 축소는 develop과 같은 크기가 되었고(release 1,313 = 1,313바이트), 읽는 쪽 복원과 이전 형식 로그 복구도 그대로 맞습니다. 다만 고르는 기준이 "다른 8바이트 단위의 수"라서, 숫자 컬럼이 많은 행에서 앞쪽 가변 컬럼이 16바이트 줄면 LZ4가 더 크게 남기는 본문 정렬 쪽을 고르고 로그가 develop보다 커집니다(release, BIGINT 40개 행: 772 -> 865바이트). JIRA AC2와 PR 본문 "모든 경우에서 develop 이하"에 어긋납니다.

## Summary

- **변경 요약**: `bd0b9feeb2`는 헤더 길이가 다를 때 `log_diff`와 `log_diff_recdes_body` 중 다른 8바이트 단위가 적게 남는 쪽을 고릅니다(`log_diff_can_align_recdes_body`, `log_diff_count_words`). 읽는 쪽은 바뀌지 않았습니다.
- **주요 이슈**: 8바이트 단위 수는 LZ4 길이와 다르게 셉니다. 1바이트만 다른 단위가 많은 쪽과 8바이트가 다 다른 단위가 적은 쪽을 비교하면 뒤쪽을 고르는데, LZ4는 뒤쪽을 더 길게 남깁니다(Finding 1).
- **확인 필요 사항**: 없음 (수정 제안: 0이 아닌 바이트 수를 8바이트씩 세기. 같은 모양이 develop과 같은 크기가 되고 명령어 수는 늘지 않음을 실측)

---

## Findings

### Blocking (must fix)

1. `src/transaction/log_compress.c:248-262, 309-317` — `log_diff_count_words`는 8바이트 단위가 하나라도 다르면 1로 셉니다(`count += (x != y)`). 그런데 LZ4는 1바이트만 다른 단위를 리터럴 1바이트와 match로 4바이트 남짓에 담고, 8바이트가 다 다른 단위는 8바이트 넘게 남깁니다. `log_diff`가 숫자 컬럼(어긋난 BIGINT끼리 끝 바이트만 다름)에서 듬성한 단위를 많이 남기고 본문 정렬이 문자열 꼬리에서 빽빽한 단위를 적게 남기면, 단위 수로는 본문 정렬이 이기지만 LZ4 결과는 더 큽니다. 그 결과 redo가 develop보다 커집니다. 근거(행 2,000개, vacuum 뒤, 행당 로그 append 증가량, BIGINT `b_i = k*1000 + 7*i`, `z varchar(400)` 뒤에 `a varchar(40)` 20자를 선언, `update ... set a = substr(a, 1, 4)`):

   | BIGINT 수, `z` 길이 | develop 9506a1b8e2 optdebug / release | 이 PR bd0b9feeb2 optdebug / release | 바이트로 세는 변형 release |
   |---|---|---|---|
   | 40, 250자 (W1) | 772 / 772 | 857 / 865 | 775 |
   | 30, 200자 (W2) | 642 / 642 | 713 / 713 | 642 |
   | 40, 200자 (W3) | 724 / 724 | 761 / 761 | 724 |
   | 20, 120자 (W4) | 490 / 490 | 513 / 514 | 490 |
   | 60, 250자 (W6) | 915 / 920 | 937 / 941 | 920 |
   | 40, 250자, `a`를 새 20자 값으로 (W5, 대조) | 1,034 / 1,034 | 625 / 624 | 627 |

   계측 빌드(`bd0b9feeb2` + TLATRACE, optdebug `3486d5ab`)에서 W1의 레코드 2,000개는 모두 본문 정렬을 골랐습니다(남는 단위 38 대 47). 그 레코드의 0이 아닌 바이트는 평균 254 대 95, LZ4 길이는 평균 293 대 210바이트입니다. W2, W3, W4, W6도 레코드마다 같은 방향이고 평균 차이(+71, +37, +23, +22)가 행당 증가분과 맞습니다.

## JIRA -> Engine PR

기준: JIRA Expected Result(AC)가 재현 조건에서 성립하고, 설계 변경이 구현되었으며, 미정 항목이 닫혀야 합니다. 첨부 `design.md`/`test.md`는 없습니다(본문 Implementation과 AC로 판정).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: vacuum 뒤 100바이트 컬럼 하나를 같은 길이로 update하면 행당 로그가 줄어듦 | 2,273 -> 1,316바이트 (release), TC #5446 1번 develop NOK / PR OK | 충족 |
| AC2: 길이가 바뀌는 update에서 행당 로그가 늘지 않음 | 1차 모양(`f9` 16바이트 축소 1,313 = 1,313, 15자 -> `''` 1,161 = 1,161)은 해결. 숫자 컬럼이 많은 행의 16바이트 축소 772 -> 865 | 미충족 (Finding 1) |
| AC3: 장애 뒤 복구, HA 복제, 이전 버전 읽기 결과 불변 | 복구: kill -9 probe와 TC 3·4번, develop 로그 복구 모두 행 같음. HA: 작성자 2노드 실행과 모델 C1. 이전 버전 읽기: undo 불변(코드) | 충족 (HA 런타임 미확인) |
| Implementation 1단계: redo가 헤더 길이 차이로 통째로 남지 않게 함 | 두 방식 중 고르기. 고르는 기준이 Finding 1 | 부분 (Finding 1) |
| Implementation 2단계: undo를 바뀐 구간만 | CBRD-28650로 분리 | 범위 밖 |

연관 이슈: CBRD-28650은 이 PR의 2단계이고 이 PR이 닫지 않습니다.

## TC PRs

기준: 엔진 PR 검증 표의 행과 JIRA `test.md`(없음)의 시나리오가 TC PR 본문이나 변경 파일에 있어야 합니다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| vacuum 뒤 update 로그 크기 (AC1) | #5446 1번 (`< 1800`) | 통과 |
| 헤더 증가만큼 컬럼이 줄어드는 update 로그 크기 (1차 지적) | #5446 2번 (`f9 = substr(f9, 1, 84)`, `< 1800`; 1차 head 2,130바이트면 NOK) | 통과 |
| rollback | #5446 3번 | 통과 |
| restoredb (redo) | #5446 4번 | 통과 |
| commit 뒤 kill -9, 미commit 진행 중 | #5446 5번 (`auto_restart_server=no`, `wait_until`) | 통과 |
| flashback | #5446 6번 | 통과 |
| HA 복제 | 엔진 PR 본문의 작성자 2노드 실행 | 부분 |
| 숫자 컬럼이 많은 행의 16바이트 축소 로그 크기 (AC2, Finding 1) | TC 없음 | 미충족 (엔진 수정 뒤 추가 제안) |

- #5446 파일 검토: shell 케이스라 answer 파일은 필요 없습니다. soheejung-cs의 12-04 지적(재기동 방지, 고정 `sleep` 대기, 룰북 형식)은 `de7f27b726`에서 반영되어 같은 리뷰어가 12-08 Approve했습니다. 본문 주장(develop 1번만 NOK 2,274바이트, PR 6개 OK 1,316 / 1,329바이트)은 로컬 실행과 맞습니다.
- #4716은 변경이 없는 draft입니다. 머지 때 닫으면 됩니다.
- 판정: #5446은 지금 엔진 head에서 맞게 돌고, Finding 1을 고치면 그 모양의 로그 크기 판정(지금 head NOK, 수정 뒤 OK)을 더하는 것이 남습니다 -> Comment.

## TLA+ Verification

판정 근거: diff가 WAL 레코드 인코딩(`prior_lsa_gen_undoredo_record_from_crumbs`의 인코딩 선택)과 그 레코드를 읽는 복구(병렬 redo 포함), HA applylogdb, CDC 경로를 바꾸므로 동시성에 닿는 변경입니다(GLOSSARY, ADR 0082). 2차는 쓰는 쪽 선택 규칙만 바뀌었습니다.

```
TLA+ 검증: RESULT: FAILED (2, 둘 다 시간 초과) — .claude/review/PR-8940/tla/redo-diff-body/ (run dir redo-diff-body-20261208-215158-2560373)
- 속성: C1 equivalence(읽는 쪽 3종이 원래 redo를 복원, 신·구 혼합 로그 포함) TLC 통과, IndInv 귀납성 Apalache(core 쌍) 3,600초 시간 초과로 미확인(호스트 load 48~66)
        C2a safety(정렬 대상 = 자격 있는 update 중 본문 정렬이 남는 단위가 더 적은 것, 동률은 log_diff) TLC 통과 / C2b equivalence(그 밖의 레코드는 develop과 같은 바이트) TLC 통과
        C3 safety(AC1) TLC 통과 / C4 environment(구 바이너리는 신 레코드를 읽지 않음, 다운그레이드는 런타임 FATAL -81) TLC 통과
        C5 safety(AC2) 모델(단위 = 8바이트 word)에서 TLC 통과(small 쌍, 119개 이미지 전 쌍) / 런타임(단어 안의 바이트, LZ4 길이)에서 실패 — Finding 1
- 결함: 1차 H1(P4, 본문 정렬이 log_diff보다 커짐)은 head에서 닫힘(mutant-always-body로 남김). 새 결함은 모델 단위 아래(word 안 바이트)에 있어 계측 빌드의 레코드별 LZ4 길이로 잡음: W1 레코드 2,000개 모두 정렬, LZ4 평균 293 대 210
- mutant: 14개 모두 위반 검출 (1차 12개 중 no_hdr_len_check 제외 + always_body, tie_body, no_raw_count). no_hdr_len_check는 같은 헤더 길이에서 결정을 바꾸지 못해(LeftBody - LeftFirst = 헤더 단위 - 다른 헤더 단위 >= 0) 비용 지름길로 판단, 제외 근거는 리뷰 세션 판단(P41) / 살아남은 mutant: 없음 / dead expression: 없음
- 경계: SmallPairs 11쌍 MaxRecs 2 MaxCrash 1(통과), scale core 쌍 MaxRecs 3 MaxCrash 2(3,600초 시간 초과, 위반 없이 미완료), 이미지 119개 전 쌍 MaxRecs 1 (C1, C2a, C2b, C3, C5); IndInv Apalache(MaxRecs 2, core 쌍, MaxCrash 전 범위). TLAPS 요청 없음
- trace validation: 계측 빌드 3486d5ab, 수용 5건(run1 + code mutant 4건을 짝 모델 mutant로), 거부 8건(변조 4건 + code mutant 4건을 올바른 모델로). tie_body, no_hdr_len_check code mutant는 이 probe에서 결정이 head와 같아 trace cfg 없음
- 지표 판단(리뷰 세션 판단, P41): 크기 지표는 인코딩이 XOR하지 않고 남기는 redo 헤더 단위를 값과 상관없이 0이 아닌 것으로 셈(실제 헤더 첫 word는 타입·repid·플래그). 이 판단 전 기록 실행 1, 2는 모델의 REC_HOME·플래그 코드 0 때문에 C3(P8 쌍), C5(3단위 undo 뒤에 헤더 2단위가 남는 쌍)에서만 실패
- 기록 실행(12-08): 37개 cfg 통과(main 4,459,898 상태, table-all-pairs 7,467,146, mutant 14, witness 7, trace 수용 5·거부 8), scale-3과 Apalache만 3,600초 시간 초과. 이 head는 3차 `0e30e8d826`로 대체되었고 3차 모델(`redo-diff-split`)이 그 검증을 이어받음
- 반례: 모델 반례 없음. 런타임 반례 1종(Finding 1). 가정 A1(한 레코드 data < 2^30바이트) 밖의 HA 길이 오독(witness-huge-raw-ha)은 1차와 같음
```

## Runtime Verification

- 빌드: head optdebug 로컬(`libcubrid.so` sha256 `bc5038fd`), head release 로컬(`34814bce`), 계측 optdebug 로컬(`3486d5ab`, 1차 계측 패치 + 레코드별 `lb`/`lf`/LZ4 길이 3종, code mutant 7종 env), 바이트로 세는 변형 release 로컬(`4270b852`, `log_diff_count_words` 본문과 남는 바이트 계산만 바꿈), develop 9506a1b8e2 CI tarball optdebug(`a808d7d2`) / release(`7c5bc180`), run 47294237544.
- TC #5446 (`tc/pr-8940` `de7f27b726`, `just ctp shell _40_guava/cbrd_28349`): develop optdebug 1번 NOK(2,274바이트), 2~6번 OK(16바이트 축소 1,329) / head optdebug 6개 OK(1,316, 1,329).
- 로그 크기 A/B(행 2,000개, 4개 설치 동시, 시간은 재지 않음): 1차 모양 9개는 head가 develop 이하(S2 `f9` 축소 1,313 = 1,313, S8 1,161 = 1,161, S0 2,273 -> 1,316, S3 2,329 -> 1,287). 숫자 컬럼 모양은 Finding 1 표. optdebug와 release 값이 같거나 8바이트 이내.
- 바이트로 세는 변형: 1차 모양 9개는 head와 같거나 작음(S3 1,284, S6 2,131, S7 2,077), W 모양은 develop과 같음(W1 775 vs 772). cub_server `instructions:u`(release, vacuum 뒤 20만 행 한 문장 update, 이 호스트 2회): head 23.37 / 23.28 G, 변형 22.45 / 22.69 G (develop CI release 23.84 / 23.83 G는 빌드 환경이 달라 비교에서 뺌).
- 정확성 probe(5행, 같은 길이 / 16->24 / 8->24 / `f9` 축소, flashback, kill -9 복구): head optdebug, head release, head optdebug + `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 모두 flashback update 10건, 복구 뒤 행 같음, 에러 로그 0건, core 없음. 첫 시도는 smoke conf에 `supplemental_log=1`, `auto_restart_server=no`가 빠져 flashback 0건과 재기동 실패가 났고, conf를 고친 재실행이 위 결과입니다.
- 신·구 혼합: develop이 쓰고 kill -9 한 로그를 head가 복구 -> 행 같음. head가 쓴 로그로 develop 기동 -> `log_rv_get_unzip_log_data` FATAL(-81) 거부, 다시 head로 기동 -> 행 같음.
- CI: 다른 작성자의 CI 결과는 판정 근거로 쓰지 않음(P40). `/run all` 7513602674(12-08)는 진행 중.

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| xmilex-git | `log_append.cpp:807` | 1차 지적(본문 정렬이 log_diff보다 커지는 모양) | 작성자 답글 4839128344, `bd0b9feeb2`에서 그 모양은 해결. 새 지적은 같은 스레드가 아니라 `log_compress.c:257` 인라인으로 |
