# TC-ex PR #4966 리뷰 보고서 (2차, 엔진 PR #8587)

**PR:** [CUBRID/cubrid-testcases-private-ex#4966](https://github.com/CUBRID/cubrid-testcases-private-ex/pull/4966)
**제목:** [CBRD-28163] Add a shell TC: a reader of a page is not blocked after another latch waiter times out
**작성자:** soheejung-cs (bot 브랜치 `tc/pr-8587`)
**HEAD SHA:** `f0478bef07` (1차 리뷰 `9aa3eede2`) / 엔진 #8587 `39416ed86d` (merge-base `ea0b7c9ef0`)
**JIRA:** CBRD-28163
**리뷰 일시:** 2026-11-24
**리뷰 결정:** private-ex #4966 Approve (본문 없음, 1차 Request changes 해소)

> **TL;DR** (Non-blocking): 1차 Request changes(세션 C 의 `count (*)` 가 PK 유일 통계로 답해 힙 페이지를 읽지 않음)를 제안대로 `sum (v)`, 기대값 820 으로 고쳤다. merge-base release 에서 NOK, PR head 에서 CI OK 다.

## Summary

- **변경 요약**: 세션 C 를 `select sum (v)` 로 바꾸고 판정을 820 으로, 머리 주석에 `count (*)` 를 쓰지 않는 까닭을 적었다(`9b32d953a`). 나머지 커밋은 develop merge.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음

---

## Findings

없음

## TC PRs

| 시나리오 | 근거 | 판정 |
|---|---|---|
| A 가 READ 로 쥔 페이지에서 B 의 WRITE 대기 타임아웃 | `cbrd_28163.sh` 세션 B | 통과 |
| 그 뒤 순수 읽기 C 가 막히지 않음 | 세션 C `sum (v)` = 820: merge-base release NOK(로컬), head CI OK | 통과 |

## TLA+ Verification

면제: TC 만 바뀐 PR 이다. 엔진 PR #8587 은 1차 때 `.claude/review/PR-8587/tla/latch-waiter/` `RESULT: OK` 로 Approve 했다.

## Runtime Verification

- CI run 45114038443 (`39416ed86d`, `tc/pr-8587` `f0478bef07`): `cbrd_28163.sh` 통과. 이 실행의 shell 실패 5건(`bug_bts_5423`, `cbrd_26111`, `bug_bts_5595`, `cbrd_27236_merge`, `cbrd_27784_server`)은 이 TC 와 무관하다.
- 로컬 fail-before (`just ctp shell _06_issues/_26_2h/cbrd_28163`, `PR=8587`): merge-base `ea0b7c9ef0` release CI 타볼 NOK. 같은 merge-base optdebug 는 판정 전에 서버 core 로 watchdog 이 멈췄다(1차 때와 같은 종료 시 core).
- hornetmj 와 작성자도 develop release·debug NOK, PR release·debug OK 를 보고했다.
