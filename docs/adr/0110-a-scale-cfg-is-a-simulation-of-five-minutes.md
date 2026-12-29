---
status: accepted
date: 2026-12-29
amends: 0046 (관문에서 scale cfg가 뜻하는 것), 0047 (trace를 기록하는 시점)
---

# scale cfg는 5분 무작위 시뮬레이션이고, trace는 최종 코드에서 한 번만 기록한다

TLA+ 검사가 너무 느려서 절차를 줄인다(사용자 결정 2026-12-29: "5분만 돌려. 밤에한번 돌게하지도 마.").

## 결정

1. **scale cfg는 모든 상태를 돌지 않는다.** `tools/tla/tla-check`가 `*.scale-*`를 TLC의 무작위 시뮬레이션으로 돌린다. `--final`도 같다. 전수 실행을 켜는 옵션은 없다.
2. **시간은 디렉터리 하나에 모두 합쳐 5분이다.** 그 디렉터리의 scale cfg 수로 똑같이 나눈다. `--scale-seconds`는 이 값을 줄일 수만 있다.
3. **나머지는 그대로 전수다.** main, mutant, witness, liveness, Apalache는 바뀌지 않는다.
4. **결과는 시뮬레이션이라고 말한다.** 마지막 줄과 MAP.md에 `scale: simulated 5 min, <n> traces`로 적는다. 캐시는 시뮬레이션과 전수 결과를 다른 키로 둔다.
5. **trace는 최종 코드에서 한 번 기록한다.** 최종 코드는 push 직전의 마지막 커밋이다. 그 뒤의 커밋이 대응표의 함수를 건드리지 않으면 다시 기록하지 않는다.

기본 실행은 scale cfg를 건너뛴다. 기본 실행의 중앙값이 69초라서, 매번 5분을 더하면 반복이 느려진다. 작업 중에는 `--only '<Module>.scale-*'`로 돌린다.

## 이유

실행 디렉터리 52개에서 scale이 도구 시간의 57 %를 썼다. main은 23 %, Apalache는 6 %, trace는 약 1 %다. 남아 있는 기록에서 main이 놓친 위반을 scale이 찾은 사례는 없다. 기록을 글자로 검색했으므로 빠진 사례가 있을 수 있다.

시뮬레이션이 위반을 찾는지는 mutant로 쟀다.

scale 상수로 키운 mutant 5개는 5개 모두 찾았다. 측정은 부하가 있는 호스트에서 한 번씩 했다.

| mutant | 실패 | 시뮬레이션 | 전수 |
|---|---|---|---|
| `LogDirect` reader-no-recheck | 불변식 | 66초 | 193초 |
| `UnloadLend` writer-first | 불변식 | 10초 | 704초 |
| `LogChunkWait` no-reclaim | deadlock | 2초 | 649초 |
| `SharedBound` ask-only-reads | liveness | 1초 | 20분에 멈춤, 그때까지 못 찾음 |
| `PlanReclaim` id-before-unlink | 불변식 | 19초 | 28초 |

원래 크기에서는 `docs/tla`의 mutant 가운데 캐시에 남은 반례가 25단계 이상인 50개를 돌렸다. 30초에 38개를 찾았다. 놓친 12개에 5분을 주면 10개를 더 찾는다. 끝까지 놓친 것은 `SharedBound`의 compares-first와 number-only 2개이고, 전수는 이것을 36초와 32초에 찾는다. 그래서 mutant와 main은 전수로 남긴다.

## Considered Options

- **마지막에 밤에 한 번 전수로 실행**: 기각(사용자 결정).
- **scale cfg를 없앤다**: 기각. 몇 초짜리 표본도 상수를 키웠을 때만 나오는 위반을 찾을 수 있다.
- **scale cfg마다 5분**: 기각. scale cfg가 11개인 디렉터리는 55분이 걸린다.

## Consequences

- scale 통과는 표본이다. 어떤 주장이 N+1에 달려 있으면, 그 순서를 담은 작은 cfg를 전수로 돌린다.
- `CONSTRAINT`나 `ACTION_CONSTRAINT`가 있는 cfg는 시뮬레이션이 거짓 deadlock을 내므로 deadlock 검사를 끄고 돌린다(cubrid-tla P109).
- 5분을 나누므로 scale cfg가 많을수록 하나가 받는 시간이 짧다.
- 옛 MAP.md의 전수 기록은 그대로 둔다.
- scale cfg의 `\* timeout:` 줄은 쓰이지 않는다.
