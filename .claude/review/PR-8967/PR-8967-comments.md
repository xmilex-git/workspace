# PR #8967 post-ready comments (2026-12-07 확인, 엔진 Approve 게시 대상)

## CUBRID/cubrid#8967 (engine)

- event: APPROVE
- commit_id: 6fee3dfbf6f5f1e11642e4d9309a34fbde35b765
- inline comments: 없음

top-level body:

```text
`gather: row by row` 병렬 heap scan 에서 가장 긴 worker 의 OOS 읽기 시간이 leader 의 scan 시간보다 길면 scan 시간으로 자르는 변경으로 이해했습니다. 두 호출 모두 `wait_for_workers ()` 뒤나 partition 을 넘긴 뒤에 돌고 `manager::next ()` 는 `merge_stats` 를 부르지 않아서, 자르는 기준인 `elapsed_scan` 은 그 시점에 다 쌓여 있습니다.

CI optdebug 빌드로 작성자 재현 쿼리(병렬 4, 6000행, 행마다 32 KB OOS 값)를 매번 새로 띄운 CS 서버에서 5번씩 돌렸습니다. develop(a76b0c0f68)에서는 5번 모두 `oos time` 이 `heap time` 보다 컸고(154 / 43 ms 등), 이 PR 에서는 5번 모두 `heap time` 과 같은 값으로 잘렸습니다. partition 2개 테이블의 scan 줄과 partition 줄, JSON 출력도 같고, `buildvalue`, `mergeable list`, 직렬 scan 은 두 빌드 모두 잘리지 않았습니다. OOS fetch / ioread 는 두 빌드 모두 90000 / 18000 입니다.
```

## CUBRID/cubrid-testcases#4745, CUBRID/cubrid-testcases-private-ex#5474 (TC)

- event: 리뷰 없음 (두 PR 모두 변경 파일 0개인 빈 draft)

## Existing comments

- greptile 스레드 4799980576 (bitmap index scan 줄의 `oos time`): 작성자가 기존 동작이고 후속으로 다루겠다고 답함. 다시 달지 않음.
