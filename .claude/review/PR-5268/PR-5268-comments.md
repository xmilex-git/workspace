# PR #5268 리뷰 코멘트 초안

## CUBRID/cubrid-testcases-private-ex#5268

- **Event:** `APPROVE`
- **Commit:** `f45cd50ca095c9ca06329a30175b86459943a350`

### Top-level body

최신 `develop`(`fe55e3d2ee`) 컨테이너 CTP에서 `optdebug`(25초)와 `release`(18초) 모두 16/16 OK로 통과하고, 추가된 검사 11~14의 `show trace`도 본문 설명대로 나오는 것을 확인했습니다. 사소한 정리 제안 2건만 인라인으로 남깁니다.

### Inline comments

1. `shell/_06_issues/_26_2h/cbrd_27217/cases/cbrd_27217.sh:382` (`side: RIGHT`)

130행에서 룰북에 맞춰 명령 치환을 변수에 담아 `[ ]`에 넘겼는데, 382행은 `expr 200 \* ${loop_runs}` 치환을 `[ ]` 안에 직접 넣고 385행에서도 같은 `expr`을 한 번 더 실행합니다. 앞에서 `expected_anl_rows` 변수로 한 번만 계산해 두 곳에 `"${expected_anl_rows}"`로 쓰는 것은 어떨까요?

2. `shell/_06_issues/_26_2h/cbrd_27217/cases/cbrd_27217.sh:77` (`side: RIGHT`)

NIT: `enable_memory_monitoring=yes`로 띄운 `optdebug` 서버는 `cubrid server stop` 때 `cases/`에 `finalize_dump.txt`를 남깁니다(`src/base/memory_monitor_sr.cpp:302`, `fe55e3d2ee` `optdebug` 컨테이너 실행에서 확인). `do_cleanup`을 룰북에 맞춰 고치는 김에 `cbrd_25278_option.sh`처럼 `rm -f` 목록에 `finalize_dump.txt`도 같이 넣어 두는 것은 어떨까요?

### Existing unresolved comments (중복 게시 안 함)

- `bagus-kim` (`cbrd_27217.sh:16`, `cbrd_27217.sh:371`): 기존 스레드에 맡기고 중복 코멘트 및 언급을 생략한다.
