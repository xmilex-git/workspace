# PR-4979 post-ready comments

## CUBRID/cubrid-testcases#4979

- review event: Approve
- commit_id: accb6ce65d1f09f513132179a8e0e0aaffdc188e
- inline: 없음

### top-level body

바뀐 19줄이 모두 같은 값의 표기만 바꾼 것을 확인했습니다. NUMERIC 은 `0E-10` -> `0.0000000000`, `1.23E-13` -> `0.000000000000123` 처럼 지수 없이, FLOAT 는 `1.11111111E12` -> `1.1111111E12` 로 바뀌었습니다.

최신 develop e091df158e optdebug 에 cubrid-testtools develop 2306858dd4 의 CTP 와 이 브랜치 답안(accb6ce65d)으로 medium 전체를 한 번 돌렸고, 975건이 모두 답안과 같았고 core 는 없었습니다. develop 답안으로는 gha-ci 48580278146 에서 이 세 케이스만 실패하는 것도 확인했습니다. 승인합니다.
