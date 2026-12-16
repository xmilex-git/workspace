# PR-5815 post-ready comments (r2)

## CUBRID/cubrid-testcases-private-ex#5815

- event: APPROVE
- commit_id: 1bde5151852c59347719067a92dcf15ac05731e6
- inline: 없음

### top-level body

추가된 shell_perf TC(1bde51518) 확인했습니다.
최신 develop 264aad60 release CI 빌드에서 두 번 돌려 둘 다 OK 6/6 이고, 비율은 verdict 1, 2, 5, 6 이 1.58-2.11, 3, 4 가 0.68-0.75 입니다.
8349 머지 직전 f846c363 를 release 로 빌드해 돌리면 NOK 6/6 이고 비율은 9.42, 6.85, 2.80, 2.13, 5.28, 3.97 입니다.
5, 6 의 수정 전 비율은 본문 범위(2780 빌드)보다 조금 낮지만 상한 3.4, 2.8 과는 거리가 있습니다.
기준 질의 시간도 두 빌드에서 같아서(`b = d` 0.478 s / 0.487 s) 수정이 바꾸지 않는 질의라는 전제가 맞습니다.
