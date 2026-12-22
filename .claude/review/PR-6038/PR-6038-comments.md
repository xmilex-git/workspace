# PR-6038 post-ready comments

## CUBRID/cubrid-testcases-private-ex#6038

- event: APPROVE
- commit_id: c34f6c6903b6b4cdd603010da580f5607168fef8

### top-level

최신 develop(b702ce4075) debug, release에서 shell TC가 31개 모두 OK이고, 수정 전 11.5.0.2677 release에서는 본문 표와 같은 19개 케이스가 NOK인 것을 확인했습니다. shell_perf TC는 부하가 있는 개발 장비에서 돌려 시간 수치 자체로는 판단하지 않았지만, 비율을 보는 Case 2\~8은 develop release에서 모두 OK이고 2677에서는 Case 2, 3, 4, 6이 NOK로 갈렸습니다. Case 29 범위와 shell_perf 설명에 코멘트 두 개 남깁니다.

NIT: 오늘 머지된 CUBRID/cubrid-testcases-private-ex#5842의 제목 룰은 커밋을 시작하는 단어를 Add, Stabilize, Revise, Extend, Refactor, Fix 순서로 한 번씩 쓰고, TC가 둘 이상이면 `testcases`로 쓰게 합니다. 첫 커밋은 룰북에 맞춘 정리라 Refactor에 해당해 보입니다. squash merge 때 PR 제목이 남으므로 `[CBRD-27604] Add, extend and refactor testcases for ...`로 바꾸는 것은 어떨까요?

### inline: shell/_40_guava/cbrd_27604/cases/cbrd_27604.sh:841 (RIGHT)

ANALYTIC의 `page`는 정렬이 temp page에 쓸 때 그 page가 버퍼에 없어야 늘어나서(`pgbuf_claim_bcb_for_fix`), 앞 질의가 남긴 page에 따라 직렬 값도 6059\~8288로 움직입니다.
develop release에서 이 블록을 70번(140쌍) 돌리면 병렬/직렬이 0.70\~1.22배였고, 같은 두 질의만 번갈아 돌린 39쌍에서는 1.245배(8855/7113)까지 나왔습니다. NOK는 없었지만 819행 주석의 0.79\~1.14보다 넓고 상한 1.25와 거의 붙어 있습니다.
수정 전 2677은 두 번째 쌍이 0.52, 0.47배로 하한에서 걸리므로, 상한을 1.5로 넓혀도 계속 NOK입니다. 상한을 1.5로 하고 주석의 범위를 함께 고치는 것은 어떨까요?

### inline: shell_perf/_40_guava/cbrd_27604/cases/cbrd_27604.sh:14 (RIGHT)

NIT: 설명은 두 시간의 중앙값을 비교한다고 되어 있는데, `ratio()`는 쌍마다 traced/untraced 비율을 낸 뒤 그 비율의 중앙값을 냅니다. 설명을 계산식에 맞추는 것이 좋겠습니다.
