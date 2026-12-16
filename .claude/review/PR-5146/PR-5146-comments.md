# PR-5146 post-ready comments

## CUBRID/cubrid-testcases#5146

- event: Approve
- commit_id: 11bd92cbce3b0d5915ac0c2375ae93f878e4ba24

top-level body:

이슈의 재현처럼 serial 400개를 사이에 둔 두 serial로 Case 9를 돌리고, 파일을 `_13_issues/_26_2h`로 옮기면서 헤더를 규칙에 맞춘 수정이네요. 수정 직전 커밋 `dbb986faf` optdebug 빌드(11.5.0.2659)에서 전체 파일 1회와 Case 9만 남긴 파일 3회를 돌렸습니다. 4회 모두 Case 9에서 서버가 이슈와 같은 `rmutex_unlock` 또는 `rmutex_lock` assert로 중단됐습니다. 최신 develop `be34c5da` optdebug 빌드(11.5.0.3517)에서는 sql과 sql_by_cci 모두 통과했고, 답지와 다른 줄이 없었습니다. 주석의 221 페이지도 같은 빌드의 `show heap capacity of t_ha`에서 그대로 나왔습니다.
