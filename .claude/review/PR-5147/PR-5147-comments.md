# PR-5147 post-ready comments

## CUBRID/cubrid-testcases#5147

- event: Approve
- commit_id: 34db175c846f2cd1eca247712c5ea28a7cb2f6e4

top-level body:

헤더 블록에 남아 있던 따옴표를 빼서 블록 주석 안 `'` 금지 규칙을 맞추는 수정이네요. 헤더에 `'`, `?`, `;` 가 더 없고, 새 표기는 Coverage 줄의 `ESCAPE _`, `ESCAPE %` 와 같습니다. 이 파일을 develop `5ec2446b1c` optdebug 빌드(11.5.0.3515)에서 sql, sql_by_cci 로 각각 돌려 둘 다 통과했습니다.
