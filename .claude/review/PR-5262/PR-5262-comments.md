# PR-5262 post-ready comments

## CUBRID/cubrid-testcases#5262

- review event: APPROVE
- commit_id: 0cf47bb1b6fa4ddb30191eebdcac86afd9b9d4b3

### top-level body

#3855 가 빼 두었던 형태(LEFT OUTER JOIN, 서브쿼리 블록과 INSERT ... SELECT, 임시 리스트 바깥)를 Case 9~11 로 채운 것 확인했습니다. develop `a06e9f5af5` 의 debug/release `sql`, debug `sql_by_cci`, release `ha_repl` 에서 모두 통과했고, ha_repl 이 만든 diff 도 hunk 15개로 줄 번호 말고는 이 파일과 같습니다.
수정 전 빌드가 아카이브에 없어서, develop 에서 `sibling_check` 의 `set_flag (result, CANNOT_BUILDVALUE_OPT)` 한 줄만 뺀 release 빌드로 돌려 봤습니다. 새 병렬 질의 10개가 모두 `gather: buildvalue` 로 -588 이었고, 수정 전 빌드에서는 CBRD-27759 때문에 판별되지 않던 Case 9 의 등호 형태 2개도 여기에 들어 있습니다.

NIT: 두 번째 커밋 메시지가 `Extend testcase for` 로 시작하는데, `sql/AGENTS.md` 의 The PR 규칙은 기존 TC 를 바꾸는 커밋을 `Revise testcase for` 로 시작하도록 하고 있습니다.

### inline: sql/_13_issues/_26_2h/cases/cbrd_27674.sql:158 (RIGHT)

Case 11 의 리스트 스캔은 임시 리스트가 test_mode 문턱(32페이지)을 넘어야 병렬로 가는데, 20000행 리스트의 여유가 2배가 안 됩니다. develop `a06e9f5af5` debug 에서 같은 파생 테이블에 `id > 10000` 을 걸어 행을 절반으로 줄이면, `(id, j)` 와 `(id, st)` 모두 힙 안쪽인데도 parallel workers 줄이 사라집니다. 그리고 `(id, st)` 리스트는 답지에 대조가 없어서, 리스트가 문턱 아래로 내려가면 수정이 빠져도 SET 질의는 직렬로 통과합니다.
세 질의가 모두 `select /*+ no_merge */ id, j, st, pad from t_outer where id > 0 order by id` 를 읽게 하고, 이 주석에 페이지 수와 문턱을 적는 것은 어떨까요? develop debug/release 에서 JSON_TABLE, SET 안쪽은 직렬로 짝과 같은 값(40001, 666733335)을 내고, 힙 안쪽은 행을 1/3 (`id > 13333`) 로 줄여도 `gather: buildvalue` 입니다. 위 한 줄을 뺀 release 빌드에서는 JSON_TABLE, SET 질의가 -588 입니다.
