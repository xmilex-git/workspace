# PR #8940 코드 리뷰 보고서 (3차)

**PR:** [CUBRID/cubrid#8940](https://github.com/CUBRID/cubrid/pull/8940)
**제목:** [CBRD-28349] XOR the redo data of a heap update with the undo data body to body when the update changes the length of the record header
**작성자:** shparkcubrid
**HEAD SHA:** `0e30e8d826` (develop merge-base `9506a1b8e2`; 2차 리뷰 `bd0b9feeb2`, 1차 `9f22d395f8`)
**JIRA:** CBRD-28349 (Improve Function/Performance, Develop) / 연관: CBRD-28650 (2단계 undo, 분리됨)
**TC PR:** CUBRID/cubrid-testcases#4716 (`tc/pr-8940`, 변경 없음) / cubrid-testcases-private-ex#5446 (`tc/pr-8940` `85d2dcba67`)
**리뷰 일시:** 2026-12-08 ~ 12-09
**리뷰 결정:** 엔진 REQUEST_CHANGES 6244473346(인라인 4843761403 `log_compress.c:340`, `0e30e8d826`), #5446 COMMENT 6244473829(`85d2dcba67`), #4716 리뷰 없음(빈 draft) — 12-09 게시

> **TL;DR** (Blocking): 세 구간으로 나눈 XOR(앞은 본문 시작, 꼬리는 레코드 끝, 가운데는 같은 오프셋)는 1·2차 모양을 모두 develop 이하로 만들고(release `f9` 16자 축소 1,313 -> 1,217, BIGINT 40개 행 775 -> 617), 읽는 쪽 복원도 맞습니다. 다만 꼬리 앞 본문이 128바이트보다 짧으면 같은 오프셋 쪽을 보지 않아, 먼저 저장된 짧은 컬럼이 헤더 증가만큼 줄고 뒤 컬럼이 바뀌는 행에서 redo가 develop보다 커집니다(release 546 -> 600바이트). 레코드 길이가 같은 행에서 가운데를 고르면 log_diff와 같은 결과에 길이 8바이트가 붙습니다(456 -> 463).

## Summary

- **변경 요약**: `0e30e8d826`는 `log_diff_recdes_split_lengths`가 꼬리(두 레코드가 같은 바이트로 끝나는 길이)와 가운데(같은 오프셋으로 XOR할 길이)를 정하고, `log_diff_recdes_split`가 헤더·앞·가운데·꼬리를 XOR합니다. 두 길이는 redo 뒤 INT32 두 개(`LOG_DIFF_SPLIT_LENGTHS_SIZE`)로 붙고 `LOG_DIFF_SPLIT_LEN_FLAG`가 표시합니다. 읽는 쪽 4곳(복구, HA, CDC 2곳)은 `log_diff_restore_redo`를 부릅니다.
- **주요 이슈**: 표본 검사를 건너뛰는 짧은 본문과, log_diff와 같은 결과에 두 길이를 붙이는 경우에 로그가 develop보다 커집니다(Finding 1). 고친 변형(표본 최소 8바이트, 길이가 같고 가운데를 고르면 log_diff)을 빌드해 재면 세 모양 모두 develop과 같습니다.
- **다른 리뷰어 지적**: hornetmj의 `log_compress.c:334` 코멘트(헤더 길이가 같고 꼬리가 1~4바이트면 split이 develop보다 큼)를 재현함(두 번째 update 행당 748 -> 772). Finding 1과 다른 분기이고 수정안은 그 분기를 바꾸지 않음.
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `src/transaction/log_compress.c:340-344, 358-362` — `log_diff_recdes_split_lengths`는 꼬리 앞 본문이 `LOG_DIFF_PROBE_MIN_LENGTH`(128바이트)보다 짧으면 표본 검사 없이 앞쪽을 본문 시작끼리 XOR합니다. 먼저 저장된 컬럼이 헤더 증가분(16바이트)만큼 줄고 뒤 컬럼이 바뀌면, 그 사이 바이트는 원래 오프셋에 남아 log_diff가 0으로 만드는 자리입니다. 본문 시작 기준 XOR은 그 바이트를 0으로 만들지 못해 redo가 develop보다 커집니다. PR 본문이 "이 경우는 develop의 0번 바이트 XOR이 맞는 방식이라 그쪽을 따릅니다"라고 쓴 모양이 본문이 짧을 때만 빠집니다. 또 레코드 길이가 같고 undo 헤더가 짧은 행에서 가운데를 고르면 앞쪽이 비고 꼬리도 같은 오프셋이라, 결과는 log_diff와 같은 0인데 두 길이(8바이트)가 더 붙습니다.

   근거(release, 행 2,000개, vacuum 뒤 한 문장 update, 행당 로그 append 증가량; 테이블은 `(k int primary key, d, c, b, a varchar(300))`로 선언해 `a`가 본문 맨 앞):

   | 모양 | develop 9506a1b8e2 | 이 PR 0e30e8d826 | 수정안 |
   |---|---|---|---|
   | Y1 `a` 20 -> 4자, `b` 60자, `c` 30자 새 값, `d` 200자 | 546 | 600 | 546 |
   | Y2 `a` 20 -> 4자, `b` 40자, `c` 20자 새 값, `d` 250자 | 552 | 585 | 552 |
   | X3 `a` 20 -> 4자, `b` 200자, `c`(마지막) 30자 새 값 | 456 | 463 | 456 |
   | Y6 vacuum 없이 두 번째 update(백그라운드 vacuum이 2,000행 중 1,899행의 헤더를 정리해 Y1 모양) | 575~582 | 597~607 | 585 |

   계측 빌드에서 Y1 레코드 2,000개는 모두 앞·꼬리로 나뉘었고(`m = 0`), LZ4 길이는 평균 154.0바이트로 log_diff였을 때 103.5바이트보다 깁니다(Y2 123.9 대 93.5). 같은 빌드에서 표본 최소 길이만 8바이트로 바꾸면(code mutant) Y1 664 -> 608, Y2 649 -> 615바이트(supplemental log 켬)로 줄어 이 가드가 원인입니다.

   수정안(빌드해서 위 표와 아래 Runtime 표를 잼):

   ```c
   if (rest > undo_length || rest - body_start < (LOG_ZIP_SIZE_T) sizeof (UINT64)
       || rest - redo_offset > undo_length - undo_offset)
   ...
   *middle_length = rest - body_start;
   if (undo_length == redo_length && undo_offset < redo_offset)
     {
       /* the tail by the ends is the tail by the offsets: log_diff makes the same zeros without the lengths */
       return false;
     }
   ```

## JIRA -> Engine PR

기준: JIRA Expected Result(AC)가 재현 조건에서 성립하고, 설계 변경이 구현되었으며, 미정 항목이 닫혀야 합니다. 첨부 `design.md`/`test.md`는 없습니다(본문 Implementation과 AC로 판정).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: vacuum 뒤 100바이트 컬럼 하나를 같은 길이로 update하면 행당 로그가 줄어듦 | 2,273 -> 1,316바이트 (release), TC #5446 판정 1 develop NOK(2,339) / PR OK(1,382) | 충족 |
| AC2: 길이가 바뀌는 update에서 행당 로그가 늘지 않음 | 1·2차 모양(S, W 15개)은 develop 이하. 짧은 앞 컬럼 + 뒤 컬럼 변경(Y1 546 -> 600, Y2 552 -> 585), 같은 길이 가운데(X3 456 -> 463)는 늘어남 | 미충족 (Finding 1, 다른 리뷰어 지적 line 334도 재현: 748 -> 772) |
| AC3: 장애 뒤 복구, HA 복제, 이전 버전 읽기 결과 불변 | kill -9 복구·flashback probe, TC 판정 5~8, develop 로그를 head가 복구, head 로그는 develop이 FATAL -81로 거부 뒤 head가 복구. HA는 이번 커밋으로 작성자가 다시 돌리지 않음(읽는 함수는 복구와 같음, 모델 C1) | 충족 (HA 런타임 미확인) |
| Implementation 1단계: redo가 헤더 길이 차이로 통째로 남지 않게 함 | 앞·가운데·꼬리 세 구간 XOR, 구간 선택이 Finding 1 | 부분 (Finding 1) |
| Implementation 2단계: undo를 바뀐 구간만 | CBRD-28650로 분리 | 범위 밖 |

연관 이슈: CBRD-28650은 이 PR의 2단계이고 이 PR이 닫지 않습니다.

## TC PRs

기준: 엔진 PR 검증 표의 행과 JIRA `test.md`(없음)의 시나리오가 TC PR 본문이나 변경 파일에 있어야 합니다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| vacuum 뒤 같은 길이 update 로그 크기 (AC1) | #5446 판정 1 (`< 1800`) | 통과 |
| 헤더 증가만큼 컬럼이 줄어드는 update (1차 지적) | #5446 판정 2 (`f9 = substr(f9, 1, 84)`) | 통과 |
| 가운데 컬럼 50자 늘림 (꼬리) | #5446 판정 3, develop NOK 2,354 | 통과 |
| 두 컬럼 16자씩 줄임 (가운데) | #5446 판정 4, develop 1,417 / head 1,416 OK, 본문 주석상 가운데를 빼면 약 900바이트 더 | 통과 |
| rollback, restoredb, kill -9 복구, flashback | #5446 판정 5~8 | 통과 |
| HA 복제 | 엔진 PR 본문의 작성자 2노드 실행(처음 커밋) | 부분 |
| 짧은 앞 컬럼 + 뒤 컬럼 변경 로그 크기 (AC2, Finding 1) | TC 없음 | 미충족 (엔진 수정 뒤 추가 제안) |

- #5446 파일 검토(`85d2dcba67`): shell 케이스라 answer 파일은 필요 없습니다. 로그 크기 판정 4개를 `check_log_size` 하나로 묶었고 헤더 주석에 `;`가 없습니다. 본문 주장(develop에서 판정 1·3 NOK)은 로컬 실행과 맞습니다(develop 2,339 / 1,393 / 2,354 / 1,417, head 1,382 / 1,299 / 1,433 / 1,416).
- #4716은 변경이 없는 draft입니다. 머지 때 닫으면 됩니다.
- 판정: #5446은 지금 엔진 head에서 맞게 돌고, Finding 1을 고치면 Y1 모양 판정(작은 테이블, develop 546 / head 600 사이 문턱)을 더하는 것이 남습니다 -> Comment.

## TLA+ Verification

판정 근거: diff가 WAL 레코드 인코딩(`prior_lsa_gen_undoredo_record_from_crumbs`)과 그 레코드를 읽는 복구(병렬 redo 포함), HA applylogdb, CDC 경로를 바꾸므로 동시성에 닿는 변경입니다(GLOSSARY, ADR 0082). 3차는 인코딩(세 구간, 두 길이 trailer)과 읽는 함수(`log_diff_restore_redo`)가 새로 바뀌어 새 모델 `redo-diff-split`을 만들었습니다.

```
TLA+ 검증: RESULT: OK (45 cfg 모두 통과) — .claude/review/PR-8940/tla/redo-diff-split/ (run dir .git_ignored_dir/scratch/tla/redo-diff-split-20261209-014316-3416364, 기록 뒤 삭제; 요약 r3-tla-record.out)
- 속성: C1 equivalence(읽는 쪽 3종이 원래 redo를 복원, 신·구 혼합 로그 포함) TLC 통과, IndInv 귀납성 Apalache(core 쌍) 통과(3부분 wf 563 s, read 436 s, split 805 s, heap 12 GB; core 쌍의 계산값은 `LitRow`·`LitDecOK` 표로 읽고 TLC `LitOK`로 대조)
        C2a safety(나누는 대상 = rcvindex·홈 레코드·레이아웃이 다르고, 헤더 길이가 같으면 꼬리 공유) / C2b equivalence(그 밖은 develop과 같은 바이트, trailer 없음) / C2c safety(가운데 = 128바이트 이상에서 표본이 같은 오프셋 쪽이 많을 때) TLC 통과
        C3 safety(AC1) TLC 통과 / C4 environment(구 바이너리는 신 레코드를 읽지 않음, 다운그레이드는 런타임 FATAL -81) TLC 통과
        C5 safety(AC2) 런타임만: 모델의 2비트 단위는 밀린 위치에서도 4번에 1번 같아 크기를 가르지 못함(리뷰 세션 판단, P41) — 런타임 실패, Finding 1
- 결함: 모델 반례 없음. C5 런타임 반례 3종(짧은 앞 본문, 같은 길이 가운데, 다른 리뷰어가 짚은 같은 헤더 길이·짧은 꼬리), code mutant no_probe_min이 첫째를 없앰
- mutant: 모델 16개 모두 위반 검출 / code mutant 8개(base_writer, rcv_ignores_flag, cdc_ignores_flag, no_probe_min, tie_middle, no_middle, no_layout_check, no_suffix_check; ha_ignores_flag는 HA 쌍 없음) -> rcv_ignores_flag 복구 행 다름, cdc_ignores_flag flashback 0/10, no_middle Y3·Y5·X3 행당 73~194바이트 커짐, no_layout_check 13건 더 나눠 각 5~9바이트 커짐, no_probe_min Y1·Y2 작아짐(Finding 1), base_writer·no_layout_check·rcv·cdc는 trace로도 수락/거부 확인, tie_middle·no_suffix_check는 결과가 같아 PR 본문·커밋 메시지 주장으로 처리(P90) / 살아남은 mutant: 없음 / dead expression: 없음
- 경계: SmallPairs 15쌍 MaxRecs 2 MaxCrash 1, scale 쌍 P1·P13 MaxRecs 3 MaxCrash 2, 이미지 119개 전 쌍 MaxRecs 1 (C1, C2a~c, C3; 119개 쌍은 probe에 닿지 않아 P13·P15가 맡음); IndInv Apalache 3부분(MaxRecs 2, core 쌍 P1·P4·P13, MaxCrash 전 범위, 상수는 cfg에서 고정하고 core 쌍의 분할 길이·대상 여부·가운데 여부는 `LitRow` 표로 읽음, 표는 `LitOK`로 TLC가 계산값과 대조). 쌍별 분할 길이·인코딩은 TLC에서 상수 표. TLAPS 요청 없음
- trace validation: 계측 빌드 67dbcba3, run 2개(run1: W 45/분할 31, R rcv 10·cdc 10; run2: W 50/분할 31·가운데 10, R rcv 15·cdc 10) / 수락 6(run1, run2, code mutant witness 4) / 거부 9(손상 trace 5, code mutant trace를 정상 모델 `Mutant = "none"`으로 본 4) / 미도달 R p=ha(HA 쌍 없음), Upgrade(추적 없이 런타임으로 확인)
- 상태 수: main 8,289,194 distinct(depth 16), scale-3 24,401,330(depth 22), table-all-pairs 7,467,146. 같은 라운드의 앞선 기록 실행은 4건 실패(tie-middle이 이미지 표에서 probe에 닿지 않음 -> P15 추가, Apalache 5,400 s 초과 -> 표로 읽음) 뒤 고쳐 재실행
- 반례: 모델 반례 없음. 런타임 반례(Finding 1). 가정 A1(한 레코드 data < 2^30바이트) 밖의 HA 길이 오독(witness-huge-raw-ha)은 1·2차와 같음
```

## Runtime Verification

- 빌드: head optdebug 로컬(`libcubrid.so` sha256 `c66ec9ec`), head release 로컬(`9e1b0bdb`), 계측 optdebug 로컬(`67dbcba3`, TLATRACE + code mutant 4종; 가드 code mutant 5종을 더한 `f9d002b9`), 수정안 release 로컬(`3858da53`, 위 두 곳만 바꿈), develop 9506a1b8e2 CI tarball optdebug(`a808d7d2`) / release(`7c5bc180`), run 47294237544.
- TC #5446 (`tc/pr-8940` `85d2dcba67`, `just ctp shell _40_guava/cbrd_28349`): develop optdebug 판정 1·3 NOK(2,339, 2,354)·나머지 6개 OK, head optdebug 8개 OK.
- 로그 크기 A/B(행 2,000개, 시간은 재지 않음, 같은 conf): 1·2차 모양 15개(S0~S9, W1~W6)는 head가 develop 이하(S2 `f9` 축소 1,313 -> 1,217, W1 775 -> 617, S9 `f5` 축소 1,753 -> 1,232). X/Y 모양 12개 중 Y1, Y2, X3, Y6 두 번째가 develop보다 큼(Finding 1 표), 나머지는 같거나 작음(Y4 819 -> 520).
- 수정안 release: Y1 546, Y2 552, X3 456(develop과 같음). 나머지 24개 모양에서 head(release)보다 커진 것은 S6 8바이트(1,201 / 1,193; head optdebug는 1,211, insert 직후 모양은 head 빌드끼리 최대 18바이트 다름)와 W3 2바이트, Y5 1바이트뿐이고, Y6 두 번째는 585로 head 597~607보다 작음. 정확성 probe flashback 10건, kill -9 복구 뒤 행 같음.
- 정확성 probe(5행, 같은 길이 / 16->24 / 8->24 / `f9` 축소, flashback, 진행 중 트랜잭션 kill -9 복구): head optdebug, head release, head optdebug + `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 모두 flashback update 10건, 복구 뒤 행 같음, 에러 로그 0건, core 없음.
- 신·구 혼합: develop이 쓰고 kill -9 한 로그를 head가 복구 -> 행 같음. head가 쓴 로그로 develop 기동 -> `log_rv_get_unzip_log_data` FATAL(-81) 거부, 다시 head로 기동 -> 행 같음.
- 다른 리뷰어 모양(`hm_probe.sh`, release, 같은 conf `supplemental_log=0`, 행 2,000개, 280자 varchar 하나, vacuum 뒤 한 트랜잭션에서 `id = id + 1` 다음 `v` 길이 변경; 두 번째 update 몫 = 둘 다 한 트랜잭션 - 첫 update만): 새 값 7자 늘림 develop 748 / head 772 / 수정안 755, 끝 8자 유지 6자 늘림 742 / 757 / 758, 끝 40자 유지 8자 늘림 749 / 733 / 725.
- CI: 다른 작성자의 CI 결과는 판정 근거로 쓰지 않음(P40). `/run all` 7518056535(12-08)는 진행 중.

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| xmilex-git | `log_append.cpp:807` | 1차 지적(본문 정렬이 log_diff보다 커지는 모양) | `bd0b9feeb2`에서 해결, 작성자 답글 4839128344 |
| xmilex-git | `log_compress.c:257` (2차, 4840175278) | 8바이트 단위 수로 고르면 숫자 컬럼 행이 커짐(W1 772 -> 865) | 작성자 답글 4841287538, `0e30e8d826`에서 방식을 바꿔 해결(W1 617). 새 지적은 `log_compress.c:340` 인라인으로 |
| hornetmj | `log_compress.c:334` (4841940807) | 헤더 길이가 같고 꼬리가 1~4바이트면 split이 develop보다 큼(행당 10~17바이트), 꼬리 16바이트 초과일 때만 split 제안 | 미답. 재현함(Runtime Verification), Finding 1과 별개 분기 |
