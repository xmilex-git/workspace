# PR-5090 post-ready comments (r2)

## CUBRID/cubrid-testcases#5090

- event: APPROVE
- commit_id: 596664406ee3b2c0350ddc2ae5edbb35fdb7cca2

### top-level body

596664406 기준으로 최신 develop 450e05e2 CI 빌드(optdebug, release)에서 두 케이스 모두 OK 입니다.
8349 머지 직전 develop f846c363 을 release 로 빌드해 돌리면 `cbrd_27819.sql` 은 다른 줄 22개가 모두 c4j, c4k, c4l, c4n 이고 값을 그대로 돌려줘 NOK 입니다. `cbrd_27819_parallel_index.sql` 은 OK 입니다.
새 IN 목록 두 쌍은 짝수 키로 계산한 값(-1000 + 4 = -996 의 2행, -1000 + 4 + 80000 + 80002 = 159006 의 4행)과 같고, 둘 다 `parallel workers` 줄이 찍힙니다.
주석도 c4j 의 실제 자리와 맞게 고쳐 주셔서 감사합니다.
