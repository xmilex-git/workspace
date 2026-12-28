# PR #8940 코드 리뷰 보고서 (6차)

**PR:** [CUBRID/cubrid#8940](https://github.com/CUBRID/cubrid/pull/8940)
**제목:** [CBRD-28349] XOR the redo data of a heap update with the undo data body to body when the update changes the length of the record header
**작성자:** shparkcubrid
**HEAD SHA:** `cf5fdeec8e` (develop merge-base `9506a1b8e2`; 5차와 같은 head, 트리는 1차 `9f22d395f8`과 같음: `compare 9f22d395f8...cf5fdeec8e` 파일 0개)
**JIRA:** CBRD-28349 (Improve Function/Performance, Develop) / 연관: CBRD-28650 (2단계 undo, 분리됨)
**TC PR:** CUBRID/cubrid-testcases#4716 (`tc/pr-8940`, 파일 변경 없음, draft) / cubrid-testcases-private-ex#5446 (`tc/pr-8940` `3dacbd8ac1`, 5차와 같음)
**리뷰 일시:** 2026-12-11
**리뷰 결정:** 엔진 APPROVE 6292397497 (`cf5fdeec8e`, 상위 코멘트 한 문단), #5446 APPROVE 6292397610 (`3dacbd8ac1`), #4716 리뷰 없음(빈 draft) — 12-11 게시 (오케스트레이터 승인, RESULT: OK 뒤)

> **TL;DR** (Non-blocking): 코드는 5차와 같고, 작성자가 JIRA AC2를 "헤더 길이 변화로 생기는 밀림 제거"로 좁히고 가변 길이 컬럼의 길이 변화로 생기는 밀림을 범위 밖으로 적었습니다. 5차 Blocking(상쇄 모양이 develop보다 커짐)은 고친 AC2와 PR 본문의 "알려진 한계"에 기록된 한계가 되어 더는 완료 조건 위반이 아닙니다. 후속 이슈를 만들지 않은 것은 작성자의 범위 결정이라 요청하지 않습니다.

## Summary

- **변경 요약**: 헤더 길이가 다른 `RVHF_UPDATE`/`RVHF_UPDATE_NOTIFY_VACUUM` update는 본문끼리 XOR(`log_diff_recdes_body`, redo 길이에 `LOG_DIFF_BODY_ALIGNED_LEN_FLAG`), 그 밖은 develop의 `log_diff`. 읽는 쪽 5곳(복구, HA, CDC 두 곳, writer)이 플래그로 역연산을 고릅니다.
- **이번 라운드에서 바뀐 것**: 코드 변화 없음. JIRA AC2 문구(12-10 수정, live 확인)와 작성자 답글 7607185212(후속 이슈 없음, PR 본문 "알려진 한계"에 기록).
- **확인 필요 사항**: 없음

---

## Findings

### Non-blocking (should consider)

1. `src/transaction/log_append.cpp:806-812` — 헤더 길이가 다르면 무조건 본문끼리 XOR하므로, 앞 컬럼이 헤더 증가분만큼 줄어드는 update(상쇄 모양)는 develop보다 redo가 큽니다(release 2,000행 행당: `f9 = substr(f9, 1, 84)` 1,313 -> 2,130, Z1 471 -> 656, 5차 측정 `r5-evidence/cf5-out`). 고친 AC2 둘째 문장이 이 경우를 범위 밖으로 두고 PR 본문 "알려진 한계"가 같은 모양과 숫자를 적었으므로 기록된 한계(P41)이며, 다시 게시하지 않습니다.

## JIRA -> Engine PR

기준: JIRA Expected Result(AC)가 재현 조건에서 성립하고, 설계 변경이 구현되었으며, 미정 항목이 닫혀야 합니다. 첨부 `design.md`/`test.md`는 없습니다(본문 Implementation과 AC로 판정).

| 항목 | PR 상태 | 판정 |
|---|---|---|
| AC1: vacuum 뒤 100바이트 컬럼 하나를 같은 길이로 update하면 행당 로그가 줄어듦 | release 2,274 -> 1,316바이트(5차), TC #5446 판정 1 develop optdebug NOK(2,274) / head optdebug OK | 충족 |
| AC2 (12-10 수정) 첫 문장: 헤더 길이가 달라지는 update에서 헤더 밀림이 제거되어 redo가 레코드 전체로 남지 않음 | release 2,000행 행당: 같은 길이 `f3` 2,274 -> 1,316(5차), 뒤 컬럼 `f0` 16자 줄임 2,258 -> 1,220(1차, 같은 코드). TLA+ C6 `NoHeaderShift` 통과, develop writer mutant가 위반 | 충족 |
| AC2 둘째 문장: 가변 길이 컬럼의 길이 변화로 생기는 밀림은 범위 밖 | 상쇄 모양 23개가 develop보다 큼(5차), PR 본문 "알려진 한계"에 기록 | 범위 밖 (Finding 1) |
| AC3: 장애 뒤 복구, HA 복제, 이전 버전 읽기 결과 불변 | TC 판정 2~5 head optdebug OK, 크기 측정 DB 54테이블 develop과 행 같음(5차), 이번 trace run에서 `kill -9` 복구 행 같음·flashback 10문장. 신·구 혼합 복구, 이전 바이너리의 FATAL -81 거부는 같은 코드의 1차 실측 | 충족 (HA 런타임 미확인, 작성자 2노드 HA 실행은 PR 본문) |
| Implementation 2단계: undo를 바뀐 구간만 | CBRD-28650로 분리 | 범위 밖 |

연관 이슈: CBRD-28650은 이 PR의 2단계이고 이 PR이 닫지 않습니다. 바뀐 컬럼만 로깅하는 수정은 JIRA 이슈가 없고 PR 본문에 "추후 할 일"로만 남았습니다(작성자 결정).

## TC PRs

기준: 엔진 PR 검증 표의 행과 JIRA `test.md`(없음)의 시나리오가 TC PR 본문이나 변경 파일에 있어야 합니다.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| vacuum 뒤 같은 길이 update 로그 크기 (AC1, AC2 첫 문장) | #5446 판정 1 (`< 1800`) | 통과 |
| 길이가 바뀌는 update의 상쇄 모양 (AC2 둘째 문장) | 범위 밖이라 판정 없음 | 해당 없음 |
| rollback, restoredb, kill -9 복구, flashback (AC3) | 판정 2~5 | 통과 |

- #5446 `3dacbd8ac1`는 5차와 같습니다. 5차 `just ctp shell _40_guava/cbrd_28349`: develop optdebug 판정 1 NOK(2,274), 2~5 OK / head `cf5fdeec8e` optdebug 5개 OK, core 없음. 헤더 주석에 `;` 없음, 본문 표와 판정 5개가 맞습니다.
- 5차 #5446 코멘트(엔진이 `c862e3677d`로 돌아가면 판정 2~7 복원)는 엔진이 돌아가지 않아 남은 요청이 없습니다.
- #4716은 파일 변경이 없는 draft(빈 커밋 1개)입니다. 머지 때 닫으면 됩니다.
- 판정: #5446 -> Approve.

## TLA+ Verification

판정 근거: diff가 WAL 레코드 인코딩(`prior_lsa_gen_undoredo_record_from_crumbs`)과 그 레코드를 읽는 복구(병렬 redo 포함), HA applylogdb, CDC 경로를 바꾸므로 동시성에 닿는 변경입니다(GLOSSARY, ADR 0082). 2차 모델(`tla/redo-diff-body/`, head `bd0b9feeb2`의 선택기)에서 선택기를 빼고 head를 `cf5fdeec8e` writer로 바꾼 모델을 새로 기록했습니다. 고친 AC2 첫 문장은 C6 `NoHeaderShift`(헤더 길이가 바뀐 update에서 본문 시작에서 같은 거리에 남은 단위는 0으로 저장)로 넣었고, 옛 C5(develop보다 늘지 않음)는 출처 문장이 JIRA에서 범위 밖으로 바뀌어 claim에서 빼고 `witness-known-limit-growth`(head가 P4에서 위반)로 남겼습니다. claim을 좁힌 주체는 이슈 작성자의 AC2 수정입니다.

```
TLA+ 검증: 통과 — .claude/review/PR-8940/tla/redo-diff-body-cf5/ (기록 2026-12-11, 출력 r6-tla-record.out, run dir .git_ignored_dir/scratch/tla/redo-diff-body-cf5-20261211-111833-3249418 정리됨)
- RESULT: OK (34 cfgs)
- 속성: C1 equivalence(복구·HA·CDC가 원래 redo 복원, 신·구 혼합 로그 포함) TLC 통과, IndInv 귀납성 Apalache 통과(2,801 s)
        C2a(헤더 길이가 다른 홈 레코드 update만 정렬)/C2b(그 밖은 develop과 같은 바이트) TLC 통과 / C3(AC1) / C4(이전 바이너리 거부) / C6(고친 AC2 첫 문장, NoHeaderShift) TLC 통과
        옛 C5(develop보다 늘지 않음): 고친 AC2가 범위 밖으로 둠 -> claim 아님, witness-known-limit-growth로 head 위반 확인(알려진 한계)
- 결함: 없음 (상쇄 모양 성장은 기록된 한계, Finding 1 Non-blocking)
- mutant: 12개 모두 위반 검출(base-writer는 Shrinks와 NoHeaderShift 둘 다) / 살아남은 mutant: 없음; witness 8개 도달
- 경계: main 4,459,898 distinct depth 16, scale-3 24,401,330 depth 22, table-all-pairs 7,467,146 depth 10; TLAPS 요청 없음
- trace validation: 계측 cf5fdeec8e optdebug(92ff2138), 수락 4(run1 + code mutant 3), 거부 7(dh/al/order/sel 손상 + code mutant 3)
- 반례: 없음 (known-limit witness는 기대 위반)
```

## Runtime Verification

- 코드가 5차와 같아 5차 실측을 재사용합니다(`r5-evidence/`): head `cf5fdeec8e` optdebug(`e325be6d`)·release(`e298706a`) 로컬, develop 9506a1b8e2 CI tarball optdebug(`a808d7d2`)·release(`7c5bc180`). 로그 크기 A/B 56모양(release, 2,000행, `supplemental_log=0`), 행 비교 54테이블 다른 줄 0, TC #5446 `3dacbd8ac1` develop/head optdebug CTP.
- 이번 라운드: 계측 optdebug `cf5fdeec8e` + 1차 TLATRACE 패치(`libcubrid.so.11.5` sha256 `92ff2138`, 161줄 추가, 깨끗이 적용)로 trace run 4회(`r6-evidence/out/`): head는 flashback 10문장·`kill -9` 복구 행 같음·W 45(정렬 21)·R rcv 10·R cdc 10; code mutant `base_writer` 행 같음·정렬 0, `rcv_ignores_flag` 행 같음(복구 decode hash 틀림), `cdc_ignores_flag` flashback 0문장.
- 정확성의 나머지(신·구 혼합 복구, 이전 바이너리 FATAL -81 거부, system malloc, release `kill -9`)는 같은 코드의 1차 실측(`r1-evidence/`).
- CI: 다른 작성자의 CI 결과는 판정 근거로 쓰지 않음(P40).

## Existing Comments

| 작성자 | 위치 | 내용 | 상태 |
|---|---|---|---|
| xmilex-git | 5차 상위 리뷰 6277651375 | `c862e3677d` 복귀, 또는 AC2 수정 + 후속 이슈 링크 | 작성자 답글 7607185212: AC2 수정(확인), 후속 이슈는 만들지 않음 -> 받아들임 |
| xmilex-git | 1~4차 인라인 스레드 | 상쇄·W·Y/X·Z 모양 | 작성자 답글(4870132505 등): 알려진 한계 -> 고친 AC2로 해소, 답글 없음 |
| youngjinj, hornetmj | PR | 두 사람 모두 `cf5fdeec8e`에서 Approve(6278401168, 6285918672) | — |
