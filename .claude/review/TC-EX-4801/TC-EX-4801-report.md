# cubrid-testcases-private-ex #4801 TC 리뷰 보고서

**PR:** [CUBRID/cubrid-testcases-private-ex#4801](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/4801)
**제목:** [CBRD-27772] Revise shell testcases for hash list scan temporary space limits
**작성자:** zionyun
**HEAD SHA:** `a66436cee` (base develop)
**JIRA:** CBRD-27772 (엔진 PR #8264, 머지됨) / 연관: CBRD-27997 (엔진 PR #8473, 머지됨, 시나리오 4·5)
**리뷰 일시:** 2026-11-17
**리뷰 결정:** Approve (본문만). CI-only 엔진 PR 은 만들지 않음(사용자 결정, 로컬 cubridci 이미지 실행을 근거로 씀) — 게시 2026-11-17 review 5939472574

> **TL;DR** (Non-blocking): 새 결함을 찾지 못했다. 합친 `cbrd_27772` 는 최신 develop optdebug(`3421d763b`)와 작성자가 쓴 빌드 시점의 develop(`a7f220d5d`)에서 7/7 OK 이고, 열린 지적(youngjinj 병렬 시나리오, bagus-kim 대조군·`.err` 정리)은 이미 스레드에 있다.

## Summary

- **변경 요약**: `cbrd_27772_control`/`_create`/`_limit` 3개를 `cbrd_27772` 하나로 합치고(DB 생성 5회 -> 1회), 해시 조인(시나리오 4)과 병렬 해시 조인 fallback(시나리오 5, CBRD-27997)을 더했다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음 (기존 스레드의 제안 2건은 작성자 답변 대기)

---

## Findings

없음

## TC PRs

기준: JIRA `test.md` 의 시나리오(T1, T2)와 PR 본문 표의 시나리오가 TC 에 있고, 판정이 실제로 그 경로를 지나는가.

| 시나리오 | 근거 | 판정 |
|---|---|---|
| T1 파일 해시가 DK 버킷 할당 중 temp 한도에 걸림 | 시나리오 3 (640페이지, readrows > 0) | 통과 |
| T2 한도 없이 같은 질의 500 | 시나리오 1 대조군 | 통과 |
| 행을 읽기 전 실패 | 시나리오 2 (384페이지, readrows 0) | 통과 |
| 해시 조인이 해시 테이블을 만들다 실패 (CBRD-27997) | 시나리오 4: 두 입력을 200,000행씩 다 읽은 뒤 `-596`, `BUILD rows: 0` | 통과 |
| 병렬 파티션 실패 뒤 단일 재시도 (CBRD-27997) | 시나리오 5. 실패 시 fallback 이 `num_parallel_threads` 를 0 으로 되돌려 trace 로는 병렬 여부를 볼 수 없음. 작성자 gdb 확인(2902, 2906) | 통과(작성자 근거) |
| 세션·다른 연결의 열린 트랜잭션·새 연결 유지, core·assert 없음 | `ResourceProbe27772.java`, 시나리오 6 | 통과 |

헤더 주석에 `;` 없음, 옛 TC 3개 디렉터리 삭제 확인.
판정: 승인 가능.

## TLA+ Verification

면제 — TC 파일만 바뀌고 엔진 diff 가 없다.

## Runtime Verification

- 로컬 `just ctp shell _06_issues/_26_2h/cbrd_27772`, PR head `a66436cee` 트리(`--testcases-as-is`):
  - develop `3421d763b` CI optdebug 타볼(`libcubrid.so` `e9312ed1`): 7/7 OK, 43초.
  - develop `a7f220d5d`(작성자의 11.5.0.2906 시점) CI optdebug: 7/7 OK, 47초.
  - 두 빌드 모두 probe 로그를 남기도록 고친 사본에서 시나리오 4·5 의 두 시도가 `-596` "640 pages ... exceeded", 입력 `SUBQUERY (uncorrelated)` 가 `parallel workers: 2` 로 200,000행씩 읽은 뒤 실패.
- fail-before 는 작성자 표(11.5.0.2647, 2846, 2856 crash)를 근거로 쓰고 다시 돌리지 않았다.
- gha-ci 증거 없음: TC 전용 PR 이라 CI-only 엔진 PR 이 있어야 한다(P2, grill 질문).

## Existing Comments

| 작성자 | 내용 | 상태 |
|---|---|---|
| youngjinj (11-10) | 병렬 해시 조인 fallback 시나리오 추가 | 반영(`de977928c`), 11-16 재확인 답글 |
| bagus-kim (11-17 06:40Z) | 시나리오 5 앞에 100000페이지 병렬 대조군 | 작성자 답변 없음 |
| bagus-kim (11-17 06:43Z) | `$CUBRID/log/server/${db}_*.err` 정리 누락 | 작성자 답변 없음 |
| bagus-kim (11-17 07:08Z, APPROVED) | 파티션별 조인 단계 실패 탐색, trace off 시도 | 작성자 답변 없음 |
