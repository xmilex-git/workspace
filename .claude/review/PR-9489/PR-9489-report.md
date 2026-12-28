# PR #9489 코드 리뷰 보고서

**PR:** [CUBRID/cubrid#9489](https://github.com/CUBRID/cubrid/pull/9489)
**제목:** [CBRD-29357] Let commit waiters wait in 16 slots instead of one
**작성자:** soheejung-cs
**HEAD SHA:** `a5aa270691` (develop merge-base `6249fbd06d`)
**JIRA:** CBRD-29357 (Sub-task, Open, 담당 backlog cubrid) / 연관: CBRD-29298 (상위), CBRD-29299 (PR 9460)
**TC PR:** CUBRID/cubrid-testcases#5396, CUBRID/cubrid-testcases-private-ex#6159, 둘 다 변경 없음
**리뷰 일시:** 2026-12-28
**리뷰 결정:** 엔진 PR Comment (리뷰 6526799193). 사용자 결정: 의견만 남기고 닫는 데 동의. TC PR 은 변경이 없어 리뷰하지 않음

> **TL;DR** (Non-blocking): 깨움을 잃는 순서를 찾지 못했습니다. shparkcubrid 이 guava 뒤로 미루자고 했고(댓글 8139564183), 우리도 동의했습니다.

## Summary

- **변경 요약**: 커밋이 기다리는 뮤텍스와 조건 변수를 16칸으로 나누고, 데몬은 요청 표시를 먼저 지운 뒤 칸을 차례로 깨웁니다.
- **주요 이슈**: 없음
- **확인 필요 사항**: 없음. PR 은 작성자가 닫습니다.

---

## Findings

### Non-blocking (should consider)
- `log_page_buffer.c` `logpb_flush_pages ()` 의 주석 `a timeout or a spurious wakeup leaves it as it was` 는 늘 맞지는 않습니다. `slept_epoch` 를 뮤텍스 밖에서 먼저 읽어, 읽은 뒤 잠들기 전에 epoch 가 오를 수 있습니다. 코드를 읽은 범위에서 집계가 달라지는 경우는 없습니다.

## 문제 판정

develop 에서 따로 재현하지 않았습니다. 티켓은 비용 문제이고, 근거는 작성자의 문맥 교환 측정(-10.9% 에서 -13.5%)뿐입니다. 처리량과 지연이 좋아졌다는 측정은 없습니다.

## JIRA -> Engine PR

| 항목 | PR 상태 | 판정 |
|---|---|---|
| 커밋당 문맥 교환이 줄어든다 | 작성자 측정만 있음, 다시 재지 않음 | 확인 안 함 |
| 요청을 잃어 1초 멈추는 일이 새로 생기지 않는다 | 모델에서 없음. 작성자 시험은 첫 커밋 + #9460 기준 | 부분 (실제 실행과 대조하지 않음) |

## develop 대비 달라지는 것

| 형태 | develop | head | 문제 해결에 필요한가 |
|---|---|---|---|
| 표시를 지운 뒤 칸을 깨우기 전에 온 요청 | 뮤텍스가 막음 | 한 번 헛깨고 다시 요청 | 칸을 나눈 결과. 횟수는 재지 않음 |

## TC PRs

변경 없음.

## TLA+ Verification

판정: **미완**. 빌드에서 기록한 실행과의 대조(trace validation)가 없습니다. 사용자 결정으로 빌드하지 않았고, 모델은 리뷰 뒤에 지웠습니다.

- 커밋 2개, 칸 2개, 다른 요청 1, 직접 플러시 1, 시한 1: 통과 (서로 다른 상태 5,012,148). #9460 이 없는 설정과 group commit 을 더한 것: 통과 (15,715,776)
- 커밋 3개, 칸 2개, 시한과 직접 플러시 없음: 통과 (2,663,494)
- 귀납 불변식 (Apalache, 커밋 스레드 3개, 칸 3개, 횟수 제한 없음): 통과
- 시한 없이 모든 커밋이 끝남 (#9460 포함, 커밋 2개): 통과. #9460 을 빼면 위반이며, develop 에 있는 CBRD-29299 입니다.
- 변형 7개 모두 위반 검출: 표시를 나중에 지움, 칸 뮤텍스 없이 깨움, 칸 하나를 건너뜀, 뮤텍스 안의 재확인 없음, epoch 를 나중에 올림, epoch 를 요청 뒤에 읽음(첫 커밋 d13a3a70d7), #9460 없음
- 모델 밖: 메모리 순서(코드로만 읽음: 표시와 epoch 는 seq_cst, `nxio_lsa` 는 acquire/release, 칸의 뮤텍스가 둘을 잇는다), 헛깨는 횟수, 시간, 서버 정지
- `RESULT: FAILED` / `PARTIAL`: 실행 대조가 없고, 설정과 식 일부에 설명 표기가 빠져서입니다. 맞는 설계를 검사한 설정에서 위반은 없었습니다.

## Runtime Verification

- 새로 돌린 엔진 실행은 없습니다.
- CI 51526368915: build, medium, sql, sql_by_cci 통과. shell 2건(`check_option`, `_06_partition_extend`)은 PR 9460 리뷰에서 다른 실행에서도 실패한다고 확인한 케이스입니다.
- PR 9330 (`9c3ead4587`): `gc_mutex` 를 쓰는 대기와 깨움 코드가 develop 그대로여서 뜻이 부딪치지 않습니다. 병합 충돌은 오케스트레이터가 `git merge-tree` 로 없다고 확인했고, 합친 빌드는 해 보지 않았습니다.
