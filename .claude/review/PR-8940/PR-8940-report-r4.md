# PR #8940 코드 리뷰 보고서 (4차)

**PR:** [CUBRID/cubrid#8940](https://github.com/CUBRID/cubrid/pull/8940)
**제목:** [CBRD-28349] XOR the redo data of a heap update with the undo data body to body when the update changes the length of the record header
**작성자:** shparkcubrid
**HEAD SHA:** `634c3d7ee4` (develop merge-base `9506a1b8e2`; 3차 `0e30e8d826`, 2차 `bd0b9feeb2`, 1차 `9f22d395f8`)
**JIRA:** CBRD-28349 (Improve Function/Performance, Develop) / 연관: CBRD-28650 (2단계 undo, 분리됨)
**TC PR:** CUBRID/cubrid-testcases#4716 (`tc/pr-8940`, 변경 없음) / cubrid-testcases-private-ex#5446 (`tc/pr-8940` `4e405a74e2`)
**리뷰 일시:** 2026-12-09
**리뷰 결정:** 엔진 REQUEST_CHANGES 6253609884(인라인 4851170998 `log_compress.c:343` RIGHT, `634c3d7ee4`), #5446 COMMENT 6253610084(`4e405a74e2`), #4716 리뷰 없음(빈 draft) — 12-09 게시

> **TL;DR** (Blocking): `634c3d7ee4`는 3차에 남긴 세 모양(짧은 앞 본문, 같은 레코드 길이의 가운데, 다른 리뷰어가 짚은 같은 헤더 길이의 짧은 꼬리)을 모두 develop과 같게 만들었습니다(release 546, 552, 456, 행당 두 번째 update 747). 그런데 먼저 저장된 컬럼이 헤더 증가만큼 줄고 마지막 컬럼이 길어지는 update는 꼬리 앞 본문이 undo 끝을 넘어 표본을 건너뛰고, redo가 develop보다 커집니다(release 행당 471 -> 664바이트). 0e30e8d826부터 있던 분기로, 3차 리뷰가 놓친 모양입니다.

## Summary

- **변경 요약**: `634c3d7ee4`는 `log_diff_recdes_split_lengths`의 세 조건을 바꿉니다. 헤더 길이가 같으면 꼬리가 16바이트(`LOG_DIFF_SPLIT_MIN_SUFFIX_LENGTH`)보다 길 때만 나누고, 꼬리 앞 본문이 8바이트 이상이면 표본을 찍고(128바이트 하한 제거), 레코드 길이가 같은데 같은 오프셋 쪽이 맞으면 `log_diff`를 씁니다.
- **주요 이슈**: 꼬리 앞 본문이 undo 레코드 끝을 넘으면(`rest > undo_length`) 표본 없이 본문 시작끼리 XOR합니다(Finding 1). 표본을 두 레코드가 모두 가진 바이트에서 찍고, 같은 오프셋 쪽이 맞는데 가운데가 undo 안에 들지 않으면 `log_diff`를 쓰는 변형은 그 두 모양을 develop과 같게 만듭니다.
- **다른 리뷰어 지적**: hornetmj `log_compress.c:334`(같은 헤더 길이, 꼬리 1~4바이트)는 `634c3d7ee4`에서 해결(release 두 번째 update 행당 748 -> 747, 끝 8자 유지 741 -> 741). 작성자 답글 4850730944.
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `src/transaction/log_compress.c:341-347` — `log_diff_recdes_split_lengths`는 꼬리 앞 본문 끝(`rest`)이 undo 레코드 길이를 넘으면 표본 없이 `true`를 돌려 앞쪽을 본문 시작끼리 XOR합니다. 먼저 저장된 컬럼이 헤더 증가분(16바이트)만큼 줄고 마지막 컬럼이 꼬리보다 많이 길어지면 이 분기로 들어옵니다. 사이 컬럼은 원래 오프셋에 있어 `log_diff`는 0을 만들고, 본문 시작 기준 XOR은 만들지 못해 redo가 develop보다 커집니다. PR 본문의 "헤더 길이가 다르고 꼬리 앞 본문이 8바이트 이상이면 꼬리 앞 8곳만 찍어 봅니다", "이 경우는 develop의 0번 바이트 XOR이 맞는 방식이라 그쪽을 따릅니다"가 이 모양에서 지켜지지 않습니다.

   ```c
   rest = redo_length - *suffix_length;
   body_start = MAX (undo_offset, redo_offset);
   if (rest > undo_length || rest - body_start < (LOG_ZIP_SIZE_T) sizeof (UINT64)
       || rest - redo_offset > undo_length - undo_offset)
     {
       return true;
     }
   ```

   근거(행 2,000개, vacuum 뒤 한 문장 update, 행당 로그 append 증가량; 테이블 `(k int primary key, c, b, a varchar(300))`, `a` 20자가 본문 맨 앞, `b` 200자, `c` 30자가 마지막):

   | 모양 | develop 9506a1b8e2 release | 이 PR 634c3d7ee4 release | 수정 변형(optdebug 계측) |
   |---|---|---|---|
   | Z1 `a = substr(a, 1, 4), c = <37자 새 값>` | 471 | 664 | 471 |
   | Z2 `a = substr(a, 1, 4), c = c \|\| <5자>` | 440 | 664 | 440 |

   계측 빌드에서 두 update의 레코드 4,000개는 모두 앞과 꼬리(평균 1.0바이트)로만 나뉘었고, LZ4 길이 평균 291.0바이트로 `log_diff`였을 때 83.4바이트보다 깁니다. 8개 probe 스크립트의 update 레코드 89,832개 중 저장 길이가 `log_diff`보다 긴 레코드는 이 4,000개와, DDL이 고치는 카탈로그 레코드(헤더 길이 같음, 꼬리 22바이트) 480개(개당 1.5~7.5바이트)뿐입니다.

   수정 변형(위 표의 마지막 열): 표본을 두 레코드가 모두 가진 바이트에서 찍고, 같은 오프셋 쪽이 맞는데 가운데가 undo 안에 들지 않으면 `log_diff`를 씁니다. 같은 89,832개에서 결정이 바뀐 것은 Z1·Z2의 4,000개뿐이고(나눔 -> `log_diff`), 나머지 39개 모양의 행당 크기 차이는 실행마다 바뀌는 헤더 바이트(MVCCID, LSA) 몫인 8바이트 이내입니다.

   ```c
   rest = redo_length - *suffix_length;
   body_start = MAX (undo_offset, redo_offset);
   /* probe only where both records hold the words */
   probe_end = MIN (rest, MIN (undo_length, redo_offset + (undo_length - undo_offset)));
   if (probe_end - body_start < (LOG_ZIP_SIZE_T) sizeof (UINT64))
     {
       return true;
     }
   /* ... the probe loop over [body_start, probe_end) ... */
   if (same_offset <= same_body)
     {
       return true;
     }
   if (undo_length == redo_length || rest > undo_length)
     {
       /* no middle fits inside the undo: log_diff makes the same zeros without the lengths */
       return false;
     }
   ```

## JIRA -> Engine PR

기준: JIRA Expected Result(AC)가 재현 조건에서 성립하고, 설계 변경이 구현되었으며, 미정 항목이 닫혀야 합니다. 첨부 `design.md`/`test.md`는 없습니다(본문 Implementation과 AC로 판정).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: vacuum 뒤 100바이트 컬럼 하나를 같은 길이로 update하면 행당 로그가 줄어듦 | release 2,274 -> 1,316바이트, TC #5446 판정 1 develop NOK(2,274) / PR OK(1,315) | 충족 |
| AC2: 길이가 바뀌는 update에서 행당 로그가 늘지 않음 | 1~3차 모양 27개와 hornetmj 모양은 develop 이하(Y1 546 = 546, X3 456 = 456, 두 번째 update 748 -> 747). 짧은 첫 컬럼 + 마지막 컬럼이 길어지는 update(Z1 471 -> 664, Z2 440 -> 664)는 늘어남 | 미충족 (Finding 1) |
| AC3: 장애 뒤 복구, HA 복제, 이전 버전 읽기 결과 불변 | head optdebug/release/system malloc에서 flashback 10건, `kill -9` 복구 행 같음(가운데 레코드 포함), develop 로그를 head가 복구, head 로그는 develop이 FATAL -81로 거부 뒤 head가 복구. HA는 작성자 2노드 실행(처음 커밋) | 충족 (HA 런타임 미확인) |
| Implementation 1단계: redo가 헤더 길이 차이로 통째로 남지 않게 함 | 앞·가운데·꼬리 세 구간 XOR, 구간 선택이 Finding 1 | 부분 (Finding 1) |
| Implementation 2단계: undo를 바뀐 구간만 | CBRD-28650로 분리 | 범위 밖 |

연관 이슈: CBRD-28650은 이 PR의 2단계이고 이 PR이 닫지 않습니다.

## TC PRs

기준: 엔진 PR 검증 표의 행과 JIRA `test.md`(없음)의 시나리오가 TC PR 본문이나 변경 파일에 있어야 합니다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| vacuum 뒤 같은 길이 update 로그 크기 (AC1) | #5446 판정 1 (`< 1800`) | 통과 |
| 헤더 증가만큼 컬럼이 줄어드는 update (1차 지적) | #5446 판정 2 | 통과 |
| 가운데 컬럼 50자 늘림 | #5446 판정 3 | 통과 |
| 두 컬럼 16자씩 줄임 (가운데) | #5446 판정 4 | 통과 |
| 짧은 앞 컬럼 + 뒤 컬럼 새 값 (3차 지적) | #5446 판정 5 (`< 575`) | 통과 |
| rollback, restoredb, kill -9 복구, flashback | #5446 판정 6~9 | 통과 |
| BIGINT 40개 행의 16바이트 축소 (2차 지적, W1) | 작성자 답글 7538572869: 판정 4·5가 지킨다. W1이 커지던 `bd0b9feeb2` optdebug에서 지금 TC는 판정 4·5 OK(1,353, 546), 판정 3만 NOK(1,877, 꼬리 기준 XOR이 없던 탓) | 미충족 (판정 4·5가 가리지 못함, 다시 요청) |
| 짧은 앞 컬럼 + 마지막 컬럼 늘림 (Finding 1) | TC 없음 | 미충족 (엔진 수정 뒤 추가 제안) |

- #5446 파일 검토(`4e405a74e2`): `check_log_size`가 세 번째 인자로 문턱을 받고, 판정 5는 두 번째 테이블 `y1`을 만들어 재고 지웁니다. 헤더 주석에 `;`가 없습니다. 본문 주장(판정 5 develop 546 OK, 0e30e8d826 600 NOK, 634c3d7ee4 545 OK)은 로컬 optdebug(develop 545, head 546)와 맞습니다.
- 판정 5의 문턱 여유(575 - 546 = 29바이트)는 `supplemental_log=1`이 행당 더하는 바이트보다 작습니다. 설치본 conf에 `supplemental_log=1`이 있는 채로 돌리면 develop과 head 모두 판정 5가 608로 NOK였습니다. TC가 시나리오 5에서만 그 값을 켜므로, 로그 크기 판정 앞에서 `supplemental_log=0`을 두는 것을 제안합니다.
- #4716은 변경이 없는 draft입니다. 머지 때 닫으면 됩니다.
- 판정: #5446은 지금 엔진 head에서 9개 모두 OK. Finding 1을 고친 뒤 그 모양 판정을 더하는 것이 남습니다 -> Comment.

## TLA+ Verification

판정 근거: diff가 WAL 레코드 인코딩(`prior_lsa_gen_undoredo_record_from_crumbs`)과 그 레코드를 읽는 복구(병렬 redo 포함), HA applylogdb, CDC 경로를 바꾸므로 동시성에 닿는 변경입니다(GLOSSARY, ADR 0082). 4차는 쓰는 쪽 결정(`log_diff_recdes_split_lengths`)만 바뀌어 3차 모델 `redo-diff-split`의 분할 규칙과 claim을 고쳐 다시 검사했습니다.

```
TLA+ 검증: RESULT: OK (49 cfg 모두 통과) — .claude/review/PR-8940/tla/redo-diff-split/ (3차 모델을 4차 규칙으로 고침, 3차 사본 r3-evidence/tla-redo-diff-split-r3; run dir .git_ignored_dir/scratch/tla/redo-diff-split-20261209-144837-1033780, 기록 뒤 삭제; 요약 r4-tla-record.out)
- 속성: C1 equivalence(읽는 쪽 3종이 원래 redo를 복원, 신·구 혼합 로그 포함) TLC 통과, IndInv 귀납성 Apalache(core 쌍 P1·P4·P16) 통과(3부분 wf 718 s, read 616 s, split 879 s, heap 12 GB)
        C2a safety(나누는 대상: rcvindex·홈 레코드·레이아웃이 다르고, 헤더 길이가 같으면 꼬리 16바이트 초과, 레코드 길이가 같고 표본이 같은 오프셋이면 제외) / C2b equivalence(그 밖은 develop과 같은 바이트) / C2c safety(가운데 = 레코드 길이가 다르고 꼬리 앞 본문 8바이트 이상에서 표본이 같은 오프셋 쪽이 많을 때) TLC 통과
        C3 safety(AC1) TLC 통과 / C4 environment(구 바이너리는 신 레코드를 읽지 않음, 다운그레이드는 런타임 FATAL -81) TLC 통과
        C5 safety(AC2) 런타임만(3차와 같은 리뷰 세션 판단, P41) — 런타임 실패, Finding 1(`rest > undo_length`가 표본을 건너뜀)
- mutant: 모델 17개 모두 위반 검출(새로 probe_min_128·suffix_gt_0·middle_on_equal_length = 3차 가드, tie_middle은 같은 길이 P15에서 SplitIffEligible로) / code mutant: 3차 가드 3종이 각각 3차 크기를 되살림(Y1 664, X3 527, 두 번째 update 826; supplemental_log=1), base_writer·rcv/cdc_ignores_flag·no_layout_check·middle_on_equal_length는 trace로 수락/거부 / 살아남은 mutant: 없음 / dead expression: 없음
- 경계: SmallPairs 17쌍 MaxRecs 2 MaxCrash 1, scale 쌍 P1·P16 MaxRecs 3 MaxCrash 2, 이미지 119개 전 쌍 MaxRecs 1(PMin 1이라 표본에 닿음), witness 9개; Apalache 3부분(MaxRecs 2, core 쌍, MaxCrash 전 범위, `LitRow`·`LitDecOK` 표, TLC `LitOK`로 대조). TLAPS 요청 없음
- trace validation: 계측 빌드 ae474a05, run 2개(run1: W 45, R rcv 10·cdc 10; run2: W 50 중 가운데 10·같은 길이 log_diff 5, R rcv 15·cdc 10, 가운데 레코드 복구 5·CDC 5) / 수락 7(run1, run2, code mutant 5) / 거부 10(손상 5, code mutant trace를 `Mutant = "none"`으로 본 5) / 미도달 R p=ha(HA 쌍 없음), Upgrade(런타임으로 확인)
- 상태 수: main 10,645,346 distinct(depth 16, 993 s), scale-3 24,401,330(depth 24, 2,834 s), table-all-pairs 7,467,146(depth 10). 같은 라운드의 앞선 기록 실행은 Claude 업데이트로 43/49(실패 0)에서 멈춰 처음부터 다시 실행
- 반례: 모델 반례 없음. 런타임 반례(Finding 1, Z1·Z2). 가정 A1(한 레코드 data < 2^30바이트) 밖의 HA 길이 오독(witness-huge-raw-ha)은 1~3차와 같음
```

## Runtime Verification

- 빌드: head optdebug 로컬(`libcubrid.so` sha256 `ca1ae26b`), head release 로컬(`98d33869`), 계측 optdebug 로컬(`ae474a05`, TLATRACE + code mutant + 수정 변형 `fix_clip`; 같은 설치본 복사 `runtime/tla-copy`), 2차 head `bd0b9feeb2` optdebug 로컬(`1c7c97ef`), develop 9506a1b8e2 CI tarball optdebug(`a808d7d2`) / release(`7c5bc180`), run 47294237544.
- TC #5446 (`tc/pr-8940` `4e405a74e2`, `just ctp shell _40_guava/cbrd_28349`, 설치본 conf `supplemental_log=0`): develop optdebug 판정 1·3 NOK(2,274, 2,290)·나머지 OK(판정 2 1,329, 4 1,353, 5 545), head optdebug 9개 OK(1,315, 1,235, 1,369, 1,352, 546). `supplemental_log=1`이 남은 conf로 먼저 돌린 실행은 두 빌드 모두 판정 5가 608로 NOK.
- 로그 크기 A/B(release, 행 2,000개, `supplemental_log=0`, 같은 conf, 시간은 재지 않음): 1~3차 모양 27개는 head가 develop 이하(S2 1,313 -> 1,217, W1 772 -> 617, Y1 546 = 546, X3 456 = 456, Y6 두 번째 582 -> 551). hornetmj 모양 두 번째 update 748 -> 747, 끝 8자 741 -> 741, 끝 40자 749 -> 724; 같은 헤더 꼬리 문턱 근처(끝 12/16/20/24자 유지) 740/741/741/741 -> 740/740/740/741. 새 모양 Z1 471 -> 664, Z2 440 -> 664, Z6(280자 새 값, 7자 늘림) 688 -> 673, Z7 697 -> 440; Z3~Z5는 행이 압축 하한보다 짧아 두 빌드가 같음.
- 계측 빌드 레코드별(optdebug, `supplemental_log=0`, 8개 probe 스크립트, update 레코드 89,832개): `zl > zlo`(저장 LZ4 길이 > `log_diff` LZ4 길이)는 Z1·Z2 4,000개(291.0 대 83.4)와 DDL 카탈로그 레코드 480개(개당 1.5~7.5바이트). 수정 변형 `fix_clip`: Z1 471, Z2 440, 결정이 바뀐 레코드는 Z1·Z2 4,000개뿐, 다른 39개 모양은 head와 8바이트 이내.
- 3차 가드를 되돌린 code mutant(계측 빌드, `supplemental_log=1`이라 행당 약 64바이트 더 큼): `probe_min_128` Y1 664·Y2 648(head 약 610·616), `middle_on_equal_length` X3 527(head 520), `suffix_gt_0` 두 번째 update 826·끝 8자 823(head 812·805). 4차의 세 조건이 각각 3차 모양의 증가를 막습니다.
- TC 덮음 확인: 2차 head `bd0b9feeb2` optdebug(`1c7c97ef`)에 지금 TC(`4e405a74e2`): 판정 3 NOK(1,877), 나머지 8개 OK(판정 2 1,329, 4 1,353, 5 546). 같은 빌드에서 W1은 2차 측정값 857바이트(develop 772, optdebug).
- 정확성 probe(5행, 같은 길이 / 16->24 / 8->24 / `f9` 축소, flashback, 진행 중 트랜잭션 `kill -9` 복구; 가운데 레코드 모양 `trace_mid.sh` 포함): head optdebug, head release, head optdebug + `use_system_malloc=yes` + `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` 모두 flashback update 10건, 복구 뒤 행 같음, core 없음(system malloc 실행의 에러 로그는 재기동 뒤 세션 만료 -1066 3줄뿐).
- 신·구 혼합: develop이 쓰고 `kill -9` 한 로그를 head가 복구 -> 행 같음. head가 쓴 로그로 develop 기동 -> `log_rv_get_unzip_log_data` FATAL(-81) 거부, 다시 head로 기동 -> 행 같음.
- CI: 다른 작성자의 CI 결과는 판정 근거로 쓰지 않음(P40). `/run all` 7538148844(12-09)는 기다리지 않음.

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| xmilex-git | `log_compress.c:340` (3차, 4843761403) | 짧은 앞 본문, 같은 길이 가운데 | `634c3d7ee4`에서 해결, 작성자 답글 4850731148, release 546/552/456 확인 |
| hornetmj | `log_compress.c:334` (4841940807) | 같은 헤더 길이, 짧은 꼬리 | `634c3d7ee4`에서 해결, 작성자 답글 4850730944, release 748 -> 747 확인 |
| xmilex-git | `log_compress.c:257` (2차, 4840175278) | 8바이트 칸 수로 고르면 숫자 컬럼 행이 커짐 | 작성자 답글 4850909672(함수 제거), W1 617 < 775 확인 |
