# PR #4477 Post-Ready Review Comments

## CUBRID/cubrid-testcases#4477

- **Target commit:** `a77ea50b5ee05c1012475dab7f84b5bc91595016`
- **Review event:** `APPROVE`

### Top-level comment

CBRD-27735 후속 보강과 `base`/`empty`/`reverse`/`transitions` 4개 `.answer_cci` 반영까지 확인했습니다. 최신 develop 빌드(`11.5.0.3110-6c43128`)의 `optdebug`와 `release`에서 5개 케이스를 `sql`과 `sql_by_cci`로 돌려 모두 5/5 통과(core 0)하는 것을 확인했습니다. `transitions.sql` 쪽 주석과 중복 구문 두 곳만 참고 코멘트로 남깁니다.

### Inline comments

1. `sql/_13_issues/_26_2h/cases/cbrd_27735_transitions.sql:88` (`side: RIGHT`)

`px_scan_result_handler.cpp`의 `result_handler<BUILDVALUE_OPT>::read()`는 마지막 병렬 파티션(`p_last`)을 포함한 모든 병렬 파티션이 끝날 때 행이 있는 리스트를 `qfile_reopen_list_as_append_mode()`로 다시 엽니다. 그래서 "between a parallel partition and the next one"에서만 reopen이 도는 것은 아닙니다. `td_ends`가 `td`와 다른 지점은 마지막 직렬 파티션(`pd_small`)이 reopen된 리스트에 실제로 append한 뒤 스캔을 끝내는 경로이므로, 그 취지로 주석을 다듬어 두는 것은 어떨까요?

2. `sql/_13_issues/_26_2h/cases/cbrd_27735_transitions.sql:102` (`side: RIGHT`)

`NIT:` line 33에서 이미 `group_concat_max_len=4194304`를 설정했고 그 사이 `default`로 되돌리지 않아서 같은 설정이 한 번 더 들어갑니다. 별도 의도가 없다면 이 줄은 빼는 것은 어떨까요?
