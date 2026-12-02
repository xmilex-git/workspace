# private-ex #4844 게시용 리뷰 코멘트

- 이벤트: COMMENT
- commit_id: `0bd26b5c20557f11b35f817f5d9283af4670ed0b`

### Top-level

최신 develop(`406d2d87a`) debug 빌드에서 이 TC 를 돌려 5/5 OK 였습니다. 같은 데이터에서 시나리오 1 질의만 40번 따로 돌려 보니 40번 모두 `parallel workers: 4` 였고 워커 rows 에 7,500 의 배수가 아닌 값이 나와, helper 판정은 흔들리지 않았습니다. 아래는 위치와 형식에 관한 것들입니다.

### Inline

**shell/_06_issues/_26_1h/cbrd_26863/cases/cbrd_26863.sh:1**

룰북(writing-rules "Place and files")은 Correct Error TC 의 디렉터리를 이슈 날짜가 아니라 TC 를 쓰는 날의 반기로 고르게 하고 있습니다. 이 TC 는 11월에 썼으니 `shell/_06_issues/_26_2h/cbrd_26863/` 으로 옮기는 건 어떨까요?

**shell/_06_issues/_26_1h/cbrd_26863/cases/cbrd_26863.sh:2**

NIT: 2행이 빈 줄이라 DESCRIPTION 블록이 3행에서 시작합니다. 룰북(Script)은 2행에서 시작하게 되어 있습니다.

**shell/_06_issues/_26_1h/cbrd_26863/cases/cbrd_26863.sh:175**

`wait_pids` 는 세션이 끝나는 상태를 기다리는데, `sleep 1` 을 세는 루프로 되어 있고 sleep 에 사유 주석이 없습니다. 룰북(Waiting and processes)대로 CTP 의 `wait_until ${limit} eval '...'` 에 "살아 있는 PID 가 없다"는 조건을 넘기는 건 어떨까요?

**shell/_06_issues/_26_1h/cbrd_26863/cases/cbrd_26863.sh:255**

지금 판정은 세션이 모두 끝났는지와 값만 봐서, reader 가 writer 가 일을 시작하기 전에 다 끝나도 OK 가 됩니다. 룰북 test-perspectives 의 "Prove in a verdict that the two operations of a concurrency TC overlapped" 에 맞춰, 먼저 끝난 쪽이 끝난 시점에 다른 쪽이 이미 출력을 남겼고 아직 다 끝나지 않았는지를 판정에 넣는 건 어떨까요? 예를 들어 writer 가 끝났을 때 reader 가 출력한 값 수가 0 보다 크고 `4 * queries` 보다 작은지 보면 됩니다.

**shell/_06_issues/_26_1h/cbrd_26863/cases/cbrd_26863.sh:332**

룰북(Environment)은 큰 볼륨 자체를 시험하는 TC 가 아니면 `--db-volume-size=20M --log-volume-size=20M` 으로 만들게 되어 있습니다. 같은 적재(1,500,000행, `i_t_k` 포함)를 20M/20M 으로 만든 DB 로 develop debug 빌드에서 돌려 보니, 볼륨이 자동으로 늘어 698MB 에서 적재와 시나리오 1 질의 40회가 오류 없이 끝났습니다. CI pod 는 DB 를 tmpfs 에 두니 20M/20M 으로 바꾸는 건 어떨까요?

