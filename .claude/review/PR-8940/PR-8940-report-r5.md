# PR #8940 코드 리뷰 보고서 (5차)

**PR:** [CUBRID/cubrid#8940](https://github.com/CUBRID/cubrid/pull/8940)
**제목:** [CBRD-28349] XOR the redo data of a heap update with the undo data body to body when the update changes the length of the record header
**작성자:** shparkcubrid
**HEAD SHA:** `cf5fdeec8e` (develop merge-base `9506a1b8e2`; `src/`가 1차 `9f22d395f8`과 같음. 5차는 처음 `c862e3677d`로 시작했고, 그 측정은 비교값으로만 씀)
**JIRA:** CBRD-28349 (Improve Function/Performance, Develop) / 연관: CBRD-28650 (2단계 undo, 분리됨)
**TC PR:** CUBRID/cubrid-testcases#4716 (`tc/pr-8940`, 변경 없음) / cubrid-testcases-private-ex#5446 (`tc/pr-8940` `3dacbd8ac1`)
**리뷰 일시:** 2026-12-10
**리뷰 결정:** 엔진 REQUEST_CHANGES 6277651375 (`cf5fdeec8e`, 상위 코멘트만), #5446 COMMENT 6277651606 (`3dacbd8ac1`), #4716 리뷰 없음(빈 draft) — 12-10 게시 (오케스트레이터 답 A)

> **TL;DR** (Blocking): `cf5fdeec8e`는 헤더 길이가 바뀌면 무조건 본문 시작끼리 XOR하던 1차 방식으로 돌아갔습니다. 그래서 헤더가 늘어난 만큼 앞 컬럼이 줄어 develop이 뒤쪽 컬럼을 0번 바이트 XOR로 맞히던 update가 다시 develop보다 커집니다(release 행당 `f9` 16자 축소 1,313 -> 2,130, Y5 681 -> 1,065). 리뷰 모양 56개 중 23개가 develop보다 크고, `c862e3677d`에서는 다른 리뷰어가 받아들인 1개(+8바이트)뿐이었습니다. JIRA AC2를 어기므로 `c862e3677d`로 돌아가기를 요청합니다.

## Summary

- **변경 요약**: `cf5fdeec8e`는 4~5차의 꼬리·가운데·표본·동률 규칙을 모두 빼고, 헤더 길이가 다른 update는 본문끼리 XOR(`log_diff_recdes_body`), 같은 update는 develop의 `log_diff`를 씁니다. 읽는 쪽 5곳과 `LOG_DIFF_BODY_ALIGNED_LEN_FLAG`는 1차와 같습니다.
- **주요 이슈**: 앞 컬럼이 헤더 증가분만큼 줄어드는 update(상쇄 모양)의 redo가 develop보다 큽니다(Finding 1). 1~4차와 youngjinj 지적의 모양이 대부분 다시 커졌고, hornetmj 지적(헤더 길이 같음, 짧은 꼬리)만 develop 경로로 돌아가 해결됐습니다.
- **확인 필요 사항**: 없음

---

## Findings

### Blocking (must fix)

1. `src/transaction/log_append.cpp:806-812` — 헤더 길이가 다르면 `log_diff_can_align_recdes_body`가 참이 되어 무조건 `log_diff_recdes_body`(본문 시작끼리 XOR)를 씁니다. 바뀐 가변 컬럼이 헤더 증가분(vacuum 뒤 16바이트)만큼 줄면 그 뒤 컬럼은 undo와 같은 오프셋에 남는데, 본문 시작 기준 XOR은 그 컬럼을 16바이트 어긋나게 XOR해 0을 만들지 못합니다. develop의 `log_diff`는 같은 모양에서 그 컬럼을 0으로 만들므로, 이 PR이 develop보다 큰 redo를 남깁니다. 작성자는 이를 develop에도 있는 XOR의 한계로 보았지만(PR 코멘트 7581438960), 아래 모양은 develop이 맞히던 것을 이 PR이 새로 어긋나게 만든 경우입니다(P12). JIRA AC2("가변 길이 컬럼의 길이가 바뀌는 update에서 행당 로그가 늘지 않음")를 어깁니다.

   ```c
   if ((rcvindex == RVHF_UPDATE || rcvindex == RVHF_UPDATE_NOTIFY_VACUUM)
       && log_diff_can_align_recdes_body (ulength, undo_data, rlength, redo_data))
     {
       /* the update changed the length of the record header: XOR body to body */
       (void) log_diff_recdes_body (ulength, undo_data, rlength, redo_data);
   ```

   근거(release, 행 2,000개, vacuum 뒤 한 문장 update, 행당 로그 append 증가량, `supplemental_log=0`, 같은 conf):

   | 모양 (SQL) | develop 9506a1b8e2 | 이 PR cf5fdeec8e | c862e3677d |
   |---|---|---|---|
   | 100자 VARCHAR 10개 `(k, f0..f9)`, `f9`가 본문 맨 앞: `update t set f9 = substr(f9, 1, 84)` | 1,313 | 2,130 | 1,217 |
   | 같은 테이블, 15자 `f9`: `update t set f9 = ''` | 1,161 | 2,074 | 1,161 |
   | `(k, d, c, b, a)` a 20, b 200, c 30, d 200: `update set a = substr(a, 1, 4), c = <30자 새 값>` (Y5) | 681 | 1,065 | 681 |
   | BIGINT 40개 + `z` 250자 + `a` 20자: `update set a = substr(a, 1, 4)` (W1) | 776 | 865 | 617 |
   | `(k, c, b, a)` a 20, b 200, c 30: `update set a = substr(a, 1, 4), c = <37자 새 값>` (Z1) | 471 | 656 | 471 |
   | 63자 컬럼 넷 `(k, t, m2, m1, h)`: `update set h = substr(h, 17), m1 = <63자>, t = <63자>` | 585 | 682 | 585 |

   모양 56개 전체(1~5차 probe 스크립트 9개): `cf5fdeec8e`가 develop보다 큰 것 23개(헤더 길이가 같은 두 번째 update의 +3~+7바이트 잡음 3개 제외), `c862e3677d`는 1개(사이 컬럼 43자 608 -> 616, youngjinj 4869755952에서 수용). 같은 길이 update는 두 head 모두 2,274 -> 1,316입니다.

## JIRA -> Engine PR

기준: JIRA Expected Result(AC)가 재현 조건에서 성립하고, 설계 변경이 구현되었으며, 미정 항목이 닫혀야 합니다. 첨부 `design.md`/`test.md`는 없습니다(본문 Implementation과 AC로 판정).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: vacuum 뒤 100바이트 컬럼 하나를 같은 길이로 update하면 행당 로그가 줄어듦 | release 2,274 -> 1,316바이트, TC #5446 판정 1 develop optdebug NOK(2,274) / head OK | 충족 |
| AC2: 길이가 바뀌는 update에서 행당 로그가 늘지 않음 | 상쇄 모양 23개가 develop보다 큼(S2 1,313 -> 2,130, S8 1,161 -> 2,074, Y5 681 -> 1,065). JIRA 본문은 바뀌지 않음(12-10 확인) | 미충족 (Finding 1) |
| AC3: 장애 뒤 복구, HA 복제, 이전 버전 읽기 결과 불변 | TC 판정 2~5(rollback, restoredb, kill -9 복구, flashback) head optdebug OK, 크기 측정 DB 9개 54테이블 develop과 행 같음. 신·구 혼합 복구·이전 바이너리 거부·system malloc은 같은 코드(`9f22d395f8`)의 1차 실측 재사용 | 충족 (HA 런타임 미확인) |
| Implementation 1단계: redo가 헤더 길이 차이로 통째로 남지 않게 함 | 본문끼리 XOR | 부분 (Finding 1) |
| Implementation 2단계: undo를 바뀐 구간만 | CBRD-28650로 분리 | 범위 밖 |

연관 이슈: CBRD-28650은 이 PR의 2단계이고 이 PR이 닫지 않습니다. 작성자가 말한 "컬럼 길이 변화는 바뀐 컬럼만 로깅하는 수정으로 따로"는 아직 JIRA 이슈가 없습니다.

## TC PRs

기준: 엔진 PR 검증 표의 행과 JIRA `test.md`(없음)의 시나리오가 TC PR 본문이나 변경 파일에 있어야 합니다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| vacuum 뒤 같은 길이 update 로그 크기 (AC1) | #5446 판정 1 (`< 1800`) | 통과 |
| 길이가 바뀌는 update 로그 크기 (AC2, 1~5차 지적 모양) | `3dacbd8ac1`에서 판정 2~7 삭제(`a270078dd2`에 있던 것) | 미충족 (엔진 결정에 따름) |
| rollback, restoredb, kill -9 복구, flashback | 판정 2~5 | 통과 |

- #5446 파일 검토(`3dacbd8ac1`): 로그 크기 판정이 하나로 줄었고 `supplemental_log=0`은 남았습니다. 헤더 주석과 본문 표가 판정 5개와 맞습니다.
- 엔진이 `c862e3677d`로 돌아가면 `a270078dd2`의 판정 2~7을 되살려야 상쇄 모양을 지킵니다. `c862e3677d` optdebug에서 그 11개 판정은 모두 OK, develop optdebug에서는 1·3·6 NOK였습니다.
- #4716은 변경이 없는 draft입니다. 머지 때 닫으면 됩니다.
- 판정: #5446 -> Comment(엔진 방향에 맞춰 판정 복원 제안).

## TLA+ Verification

판정 근거: diff가 WAL 레코드 인코딩(`prior_lsa_gen_undoredo_record_from_crumbs`)과 그 레코드를 읽는 복구(병렬 redo 포함), HA applylogdb, CDC 경로를 바꾸므로 동시성에 닿는 변경입니다(GLOSSARY, ADR 0082). `cf5fdeec8e`의 `src/`는 1차 `9f22d395f8`과 바이트 단위로 같아(`git diff 9f22d395f8 cf5fdeec8e -- src/` 출력 없음), 1차 기록을 다시 돌리지 않고 인용합니다.

```
TLA+ 검증: 실패 (C5 hole, 런타임 재현) — .claude/review/PR-8940/tla/redo-diff-body/ (1차 기록 2026-12-07, run dir .git_ignored_dir/scratch/tla/redo-diff-body-20261207-180130-4144855; 모델은 2차에서 갱신되어 1차 writer는 지금 Mutant "always_body"로 남음, MAP.md Result의 Round 1 기록)
- RESULT: FAILED (1) — FAIL RedoDiffBody.claim-ac2-no-growth expect=[pass] got=[violation NoGrowth] states=700/577 depth=5
- 속성: C1 equivalence(복구·HA·CDC가 원래 redo를 복원, 신·구 혼합 로그 포함) TLC 통과, IndInv 귀납성 Apalache 통과
        C2a/C2b(나누는 대상, 그 밖은 develop과 같은 바이트) TLC 통과 / C3(AC1) TLC 통과 / C4(이전 바이너리 거부) TLC 통과
        C5 safety(JIRA AC2, 행당 로그가 늘지 않음) 실패: P4 쌍(앞 단위가 헤더 증가분만큼 줄어듦)에서 NoGrowth 위반
- 결함: H1 = C5 hole, 런타임 재현(위 표, release cf5fdeec8e e298706a). 후보 수정 cfg(fix-min-candidate) 통과
- mutant: 12개 모두 위반 검출 / 살아남은 mutant: 없음
- 경계: main 4,459,898 distinct depth 16, scale-3 24,401,330 depth 22, table-all-pairs 7,467,146 depth 10; TLAPS 요청 없음
- trace validation: 계측 9f22d395f8 빌드, 수락 5(run1 + code mutant 4), 거부 7
- 반례: claim-ac2-no-growth 반례 1개 = hole(런타임 재현), 나머지 없음
```

5차를 `c862e3677d`로 진행하던 모델 수정(표본 범위 C6, `no_clip`/`tie_body`/`clip_undo_only` mutant, Z 모양 trace)은 기록 실행 전에 head가 바뀌어 `r5-evidence/tla-redo-diff-split-c862-unrecorded/`에 보관했고, `redo-diff-split/`은 4차 기록 상태로 되돌렸습니다.

## Runtime Verification

- 빌드: head `cf5fdeec8e` optdebug 로컬(`libcubrid.so` sha256 `e325be6d`), release 로컬(`e298706a`); 비교용 `c862e3677d` release(`bfe29b2c`, optdebug `5c080a6a`); develop 9506a1b8e2 CI tarball optdebug(`a808d7d2`) / release(`7c5bc180`). 호스트 재부팅(16:35) 뒤 release 빌드 트리를 다시 만들었고(3rdparty tarball 8개는 같은 worktree optdebug 트리에서 복사, sha256 일치) 그 뒤 두 head는 증분 빌드.
- TC #5446 (`tc/pr-8940` `3dacbd8ac1`, `just ctp shell _40_guava/cbrd_28349`): develop optdebug 판정 1 NOK(2,274), 2~5 OK; head optdebug 5개 OK, core 없음. 이전 TC `a270078dd2`: develop optdebug 1·3·6 NOK(2,274, 2,290, 772), `c862e3677d` optdebug 11개 OK.
- 로그 크기 A/B(release, 행 2,000개, `supplemental_log=0`, 같은 conf, 시간은 재지 않음, 모양 56개): develop 기준은 이번 라운드 한 번 잰 값을 두 head에 같이 씀. `cf5fdeec8e`가 develop보다 큰 모양 23개(Finding 1 표), 작은 모양에서는 `c862e3677d`와 비슷하거나 더 작음(Z6 688 -> 673, Z7 697 -> 436, YJ 39자 600 -> 592).
- 행 비교: 크기 측정 DB 9개, 테이블 54개를 develop release와 `cf5fdeec8e` release에서 SA로 덤프 -> 다른 줄 0(`c862e3677d`도 0).
- 정확성: 같은 코드의 1차 실측(optdebug/release/system malloc flashback·`kill -9` 복구, 신·구 혼합 복구와 develop의 FATAL -81 거부, `r1-evidence/`)을 재사용. `c862e3677d`의 같은 probe도 모두 통과했지만 그 코드는 이 head에 없습니다.
- CI: 다른 작성자의 CI 결과는 판정 근거로 쓰지 않음(P40). `/run all` 7581432034(12-10)는 기다리지 않음.

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| xmilex-git | `log_append.cpp:807` (1차, 4821258518) | 상쇄 모양이 develop보다 커짐 | 작성자 답글 4870132505: 알려진 한계로 둠 -> Finding 1로 다시 요청 |
| xmilex-git | `log_compress.c:257/340/343` (2~4차) | W, Y/X, Z 모양 | 작성자 답글 4870133835, 4870134526, 4870134887: 알려진 한계로 둠 -> Finding 1 |
| hornetmj | `log_compress.c:334` (4841940807) | 헤더 길이 같음, 짧은 꼬리 | 그 분기가 없어져 develop 경로(작성자 답글 4870134174) |
| youngjinj | `log_compress.c:358` (4867164317) | 동률 + 같은 길이 | 작성자 답글 4870135226: 63자 624 -> 640(우리 측정도 640) |
