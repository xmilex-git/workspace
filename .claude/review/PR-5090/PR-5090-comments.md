# PR-5090 post-ready comments

## CUBRID/cubrid-testcases#5090

- event: APPROVE
- commit_id: afe408dfeeef974c050eb017e83ac69ba29c3dca

### top-level body

최신 develop 6c2db3e6 CI 빌드(optdebug, release)에서 두 케이스 모두 OK 입니다.
8349 머지 직전 develop f846c363 를 optdebug 로 빌드해 돌리면 `cbrd_27819.sql` 은 c4j, c4k, c4l 줄만 값을 그대로 돌려줘 NOK 이고, c4m 과 나머지 줄은 같습니다.
`cbrd_27819_parallel_index.sql` 의 18쌍은 쌍둥이 결과와 같고, 짝수 키로 손계산한 값(예: -1000~80000 은 40501행, 합 1599789500)과도 같습니다.
거울 수정 01092958a 직전 커밋 7c1130bed 빌드에서도 병렬 TC 는 OK 입니다. 그 결함은 구 클라이언트가 보낸 XASL 에서만 생겨 CTP 로는 닿지 않으니, 본문에 적어 주신 대로 두 빌드 모두 통과하는 불변식 TC 로 두면 됩니다.

### inline: sql/_36_guava/cbrd_27819/cases/cbrd_27819.sql:129 (RIGHT)

BIGINT 범위 밖 자리는 c4j 의 DOUBLE `-1e19`, `-1.5e300` 둘이고, `-1e15`, `-200000000000000`, BIGINT 최솟값과 `t_rp.p` 값은 BIGINT 범위 안입니다.
BIGINT 열에는 범위 밖 값이 들어갈 수 없어서 "as a BIGINT column" 과도 맞지 않습니다.
JIRA Specification Changes 처럼 "large negative places (below about -1e14 as a BIGINT, and DOUBLE places past the BIGINT range)" 정도로 바꾸고, 헤더 7행과 Coverage 23행도 같이 맞추는 건 어떨까요?
