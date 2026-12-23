# PR body: tone guide

The model is **PR #8096** (CBRD-24029), example 3 below. `pr-corpus/` shows only how long a body is for a given size of change.

The reviewer sees this code for the first time. From the body alone, they follow **원래 어떻게 돌아가야 하는지 → 무엇이 잘못됐는지 → 그래서 사용자에게 무슨 일이 생기는지 → 어떻게 고쳤는지**. Start with the normal behavior of that place, never with the defect.

## Skeleton

```markdown
http://jira.cubrid.org/browse/CBRD-XXXXX

<무엇을 고치는/바꾸는 PR인지 한 문장. "~하는 PR입니다.">

### Purpose

<1. 정상 동작: 이 자리가 원래 어떻게 돌아가는지, 누가 무슨 역할인지>
<2. 결함: 어디가 어떻게 어긋났는지. 코드 발췌 + ← → 주석이 있으면 그림으로>
<3. 결과: 사용자가 보는 현상. debug 빌드 / release 빌드로 나눠서>

### Implementation

**1. <바꾼 것 한 문장>**

<무엇을 왜 바꿨는지. 단계·순서가 있으면 텍스트 트리>

**2. ...**

### Remarks

* 동작 변화: <보이는 변화와, 바뀌지 않은 것>
* <남긴 TODO와 별도 이슈>
* <리뷰 보조 커밋 등 머지 전에 정리할 것>
```

- First line of text: one summary sentence, only when the Purpose has two paragraphs or more.
- `### Purpose`: always.
- `### Implementation`: when the change has several concerns. Number them **by concern, not by file**, each with one bold sentence. Omit it for a change of one or two functions.
- `### Remarks`: when at least one bullet applies.
- **The length follows the size of the change.** A body of six lines with a Purpose of one sentence is normal (examples 1, 2). Figures, Implementation and Remarks need a mechanism to explain.

## Rules

1. One fact in a short sentence. Split a sentence with three clauses.
2. Write 합니다체. Labels and figures end in a noun form (잠듦, 넘겨줌, 종료, 대기).
3. Gloss a term at its first use, in one clause: "버퍼 풀에서 victim을 찾지 못한 스레드는 대기 큐에 들어가 잠들고, 누군가 victim을 넘겨줘야 깨어납니다." When roles are divided, list them: "그 역할은 flush 데몬, post-flush 데몬, ... 등이 나눠 맡습니다."
4. Give each number its source in parentheses: `(100ms 주기)`, `(기본 300초)`, `(`page_flush_interval_in_msecs`, 기본 1초, 0이면 무한 대기)`. Mark a measured value: `(실측 리스트당 최대 9개)`. Do not write an effect that was not measured.
5. Split what the user sees by build: `debug 빌드 : ...` / `release 빌드: ...`.
6. For a loop, a call order, steps or a wait between parties, add a text tree in a fenced block without a language.
   - Quote the defective code. `←` says why it is wrong, `→` says the result.
   - Use `└ ├ │`, one step in a line, conditions and numbers in parentheses.
   - The figure adds to the text and does not replace it.
7. Identifiers are in backticks, in English. A function is `name()`. Add the file name in parentheses only when the reader needs the place.
8. An Implementation item says what and why. One sentence says what happens to the path that did not change ("같은 함수를 부르는 기존 경로는 상한 없이 그대로 동작합니다").
9. "동작 변화" in Remarks gives the visible change first, then one line of what does not change ("디스크 포맷, 로그, 프로토콜, 시스템 파라미터는 바뀌지 않습니다").
10. Write nothing that is not in the diff: no guess, no filler ("본 PR은", "전반적으로", "안정성 개선").

## 사람처럼 읽히는 이유 — 단어와 논리

### 단어

1. **The subject acts**: a thread, a daemon, vacuum, a worker. Not "동기화 호출이 잦아집니다" but "스레드가 서로 기다립니다". No passive "~되었습니다".
2. **Easy Korean verbs that show the action**: 넘겨주다, 잠들다, 깨우다, 챙기다, 손대다, 바닥나다, 훑다, 쥐다, 놓다, 떼어 내다, 몰리다, 떨어지다("zone 3로 떨어지는 BCB"), 한 바퀴 돌다. Replace 수행, 처리, 관리, 보장, 개선, 최적화, 로직.
3. **English terms stay English, the words around them are Korean**: `victim`, `flush`, `quota`, `zone 3`; "quota를 넘긴 private 리스트", "LRU mutex를 쥔 채".
4. **One image through the full text.** "안전망" carries the introduction, the defect and the fix.
5. **Hedge only where the fact is probable**: "다른 공급 경로가 **우연히** victim을 주지 않으면". No "~로 보입니다" for a sure fact, no certainty for a probable one.
6. **Speak with dates, counts and measurements**: "2017년 도입된 이후 한 번도 실행되지 않았습니다", not "오래된 결함"; "실측 리스트당 최대 9개", not "많이 배정".
7. **No evaluative words**: 효과적으로, 안정적으로, 명확하게, 일관되게, 적절히, 다양한, 핵심, 주요, 전반적으로, 보장합니다, 이를 통해, ~함으로써, 중요한. Do not praise your own change.
8. **Join as in speech**: 그런데, 그래서, 그 결과, 그 사이, 그래도, 하더라도. Not "따라서", "또한", "이에 따라", "뿐만 아니라", "결론적으로".
9. **No labels** in front of a sentence: "문제:", "원인:", "해결:", "배경:".

### 논리

1. **Each sentence answers the question of the one before**: normal behavior → who does it → their limit ("그런데 이들은 모두 사건이 있어야 동작하므로") → so there is a safety net → it is broken → the result. A paragraph is one step, and its last sentence is the result.
2. **Answer the next question of the reader first**: "그럼 첫 조건만 고치면?" → "첫 조건을 고치더라도 `!restarted` 때문에 ...". "왜 그 순서인가?" → "quota 안쪽 페이지는 그 스레드가 쓰는 중이라 최후에만 사용합니다".
3. **Give the former behavior with its numbers, then the fix**: "한 리스트에서 대기 스레드가 바닥날 때까지 ... 계속했습니다(실측 리스트당 최대 9개)", then "상한 인자를 추가해".
4. **Say why nobody saw it until now**: "호출처가 위 루프뿐이라 함께 실행된 적이 없던".
5. **Justify a design by its agreement with existing code**: "일반 victim 탐색인 `pgbuf_get_victim()`과 같은 정책을 따릅니다". Never by novelty or quality.
6. **Use the same number again to join the sections**: "최대 5개" in the figure is "배정 상한(5개)" in item 2.
7. **For what you did not do, give the reason and the plan**: "panic 상황에서는 ... 나을 수 있어 TODO로 남겼고, 별도 이슈로 검토합니다".
8. **No text about the text, no closing summary**: "이 PR에서는", "아래에서 설명합니다", "정리하면", "결론적으로". The last sentence is a fact.

## Self-check

- From the Purpose alone, a person who does not know the code can say "원래 동작 → 결함 → 사용자 현상".
- Each sentence has a subject that acts, and answers the paragraph before it.
- Each new term has its gloss, each number its unit, default or source.
- The former behavior stands before each fix. What was not done has a reason and a plan.
- Implementation is by concern, not a list of files.
- Nothing is there that the diff does not have.
- A small fix has no summary line, figure or Remarks. Ten lines for a one-line crash fix are wrong.

## 리뷰 답글

A reply to a reviewer (engine, TC or manual PR, also a bot review) follows "단어와 논리" above, and these rules:

1. **Check first, and start with what you checked**: "`heap_remove_page_on_vacuum()`은 대기자가 있으면 지금도 제거를 포기합니다(line 1234)."
   - The reviewer is right: say so, and say what you changed, with the commit.
   - The reviewer is wrong: give only facts (function, line, result of a run). Do not judge their comment ("좋은 지적입니다", "정확한 분석입니다").
2. **For a change**: former behavior → new behavior → commit. "지금은 ~했습니다. `abc1234`에서 ~하게 바꿨습니다." If you corrected the same pattern elsewhere, give the count.
3. **For no change**: the reason and the plan. Name the issue that has it, or the existing code with the same policy.
4. **State the result of a run as a fact** ("develop 빌드에서 0행, 이 PR 빌드에서 1, 3이 나옵니다"). Say what you could not run.
5. **One reply in a thread, one or two sentences.** No thanks, no apology, no bare "확인했습니다". Answer each question; say which one you cannot answer.

```text
이전: 좋은 지적 감사합니다. 말씀하신 대로 해당 경로에서 unfix 가 누락된 것으로 보여 수정했습니다. 확인 부탁드립니다.
새 문체: `goto exit` 경로는 fix 한 페이지를 놓지 않고 있었습니다. `abc1234`에서 `pgbuf_unfix` 를 넣었고, 같은 함수의 다른 두 종료 경로는 이미 놓고 있어 손대지 않았습니다.
```

## 예제 (원문 그대로)

### 예제 1 — 소형 crash fix: Purpose 한 문장 (#6900, +6/-0)

```markdown
<http://jira.cubrid.org/browse/CBRD-26596>

### Purpose

qlist_count 관련 core dump가 발생해 이를 수정합니다.
```

### 예제 2 — 소형 동작 변경: Purpose 한 문장 (#6682, +2/-1)

```markdown
<http://jira.cubrid.org/browse/CBRD-26413>

### Purpose

select 대상에 lock이 필요한 테이블에 대하여, memoize를 비활성화한다.
```

### 예제 3 — 대형 bug fix: 이 톤이 기준이다 (#8096, CBRD-24029)

```markdown
http://jira.cubrid.org/browse/CBRD-24029

page maintenance 데몬이 victim을 기다리는 스레드에게 victim을 넘겨주지 못하던 버그를 고치는 PR입니다.

### Purpose

버퍼 풀에서 victim을 찾지 못한 스레드는 대기 큐에 들어가 잠들고, 누군가 victim을 넘겨줘야 깨어납니다.
그 역할은 flush 데몬, post-flush 데몬, zone 3로 떨어지는 BCB 처리 등이 나눠 맡습니다. 그런데 이들은 모두
flush나 페이지 접근 같은 사건이 있어야 동작하므로, 활동이 적은 시점에는 아무도 대기 스레드를 챙기지
않을 수 있습니다. 이때를 대비한 안전망이 page maintenance 데몬(100ms 주기)이 호출하는
`pgbuf_direct_victims_maintenance()`입니다.

이 함수의 루프는 시작 조건과 계속 조건이 서로 모순이라, 2017년 도입된 이후 한 번도 실행되지 않았습니다.

```
for (index = prv_index, restarted = false;
     ... && index != prv_index && !restarted;      ← 시작하자마자 index == prv_index 이므로 거짓
     ...)                                          → 본문 0회 (shared 리스트 루프도 같은 구조)
```

첫 조건을 고치더라도 `!restarted` 때문에 마지막 리스트에서 0번으로 넘어가는 순간 멈춰, 리스트를 한 바퀴
돌지 못합니다. 그 결과 안전망이 없는 상태가 됩니다.

```
pgbuf_allocate_bcb
 └ victim 탐색 실패 → 대기 큐 등록 → 잠듦
     다른 공급 경로가 우연히 victim을 주지 않으면
     page_latch_timeout_in_msecs (기본 300초) 까지 대기
       debug 빌드  : assert (r != ER_CSS_PTHREAD_COND_TIMEDOUT) 로 abort
       release 빌드: 쿼리 에러
```

### Implementation

**1. LRU 리스트를 round-robin으로 한 바퀴 돌며 victim을 넘겨줌**

`pgbuf_assign_direct_victims_round_robin()`이 지난번에 멈춘 다음 리스트부터 한 바퀴를 돕니다. 방문 순서는
일반 victim 탐색인 `pgbuf_get_victim()`과 같은 정책을 따릅니다. 다른 스레드의 private 리스트는 quota를 넘긴
경우에만 먼저 손대고, quota 안쪽 페이지는 그 스레드가 쓰는 중이라 최후에만 사용합니다.

```
pgbuf_direct_victims_maintenance        (100ms 마다, 최대 5개)
 ├ 1단계 quota를 넘긴 private 리스트
 ├ 2단계 shared 리스트
 ├ 3단계 quota 이하 private 리스트 (최후 수단)
 │    대기 스레드가 없거나 5개를 다 넘겨주면 그 자리에서 종료
 └ 그래도 대기 스레드가 남고, flush하면 victim이 생길 리스트가 있으면 flush 데몬을 깨움
```

**2. 주기당 배정 상한(5개)이 실제로 지켜지게 함**

`pgbuf_panic_assign_direct_victims_from_lru()`는 한 리스트에서 대기 스레드가 바닥날 때까지 LRU mutex를 쥔 채
배정을 계속했습니다(실측 리스트당 최대 9개). 배정 상한 인자를 추가해 page maintenance 데몬은 남은 몫까지만
넘겨주게 했습니다. 탐색 중 대기 스레드가 몰렸을 때 같은 함수를 부르는 기존 경로는 상한 없이 그대로 동작합니다.

**3. 처음으로 실행되는 코드의 결함 정리**

호출처가 위 루프뿐이라 함께 실행된 적이 없던 `pgbuf_lfcq_assign_direct_victims()`에서, 리스트의 bottom이
NULL일 때 역참조하던 부분을 막았습니다. hint와 bottom이 같으면 같은 구간을 다시 훑지 않게 했습니다.

**4. flush 데몬 조건부 기상**

flush 데몬은 flush할 후보를 찾지 못하면 다음 주기(`page_flush_interval_in_msecs`, 기본 1초, 0이면 무한
대기)까지 잠듭니다. 그 사이 `pgbuf_adjust_quotas()`가 quota와 zone을 조정해 flush 대상이 새로 생겨도 깨워 줄
주체가 없습니다. 그래서 대기 스레드가 남아 있고, flush가 진행 중이 아니며, flush 대상 리스트의 zone 3에
아직 victim 후보가 아닌 BCB가 있을 때만 flush 데몬을 깨웁니다. flush 대상을 정하는 식은 flush 데몬과 같은
매크로(`PGBUF_PRIVATE_LRU_VICTIM_FLUSH_TARGET`)를 쓰도록 묶어, 두 곳의 기준이 어긋나지 않게 했습니다.

### Remarks

* 동작 변화: 통계 `Num_victim_assign_direct_panic`에 page maintenance 데몬이 넘겨준 수도 함께 집계됩니다.
  디스크 포맷, 로그, 프로토콜, 시스템 파라미터는 바뀌지 않습니다.

* 대기 스레드는 vacuum worker와 다른 스레드가 기다리는 latch를 쥔 스레드를 먼저 깨우는 순서로 처리됩니다.
  panic 상황에서는 사용자 트랜잭션을 먼저 살리는 편이 나을 수 있어 TODO로 남겼고, 별도 이슈로 검토합니다.

* 두 번째 커밋(`[CBRD-24029] Add Korean review comments ...`)은 리뷰를 돕기 위한 한국어 설명 주석입니다.
  리뷰가 끝나면 제거합니다.
```

### 예제 4 — 중형 bug fix, 이전 문체 → 새 문체 (#8235, CBRD-27723)

같은 PR을 두 문체로 나란히 둔다. 이전 문체는 결함부터 들이밀고 한 문장에 절을 여럿 잇고 파일별로 나열했다.

이전 문체(원문):

```markdown
### Purpose

병렬 힙 스캔과 통계 샘플링(`UPDATE STATISTICS ... WITH FULLSCAN`)은 스캔 시작 때 찍은 파일 페이지 비트맵 순서로 heap 페이지를 읽지만, 체인을 따라가던 때처럼 지금 페이지를 쥔 채 다음 페이지를 fix 하고 있었습니다. vacuum 은 빈 페이지를 제거할 때 체인 이웃 페이지를 쥔 채 떼어 낸 페이지를 할당 해제하려고 다시 fix 합니다. 그래서 그 페이지를 비트맵 순서로 잡은 워커가 이웃 페이지를 기다리면 서로 기다리며 page_latch_timeout_in_msecs 까지 멈춥니다(release 는 300초 뒤 질의 실패, debug 계열은 assert).

비트맵 순서에서는 지금 페이지를 쥐어도 다음 페이지가 보호되지 않으므로(해제된 페이지는 이미 건너뜁니다), 다음 페이지를 fix 하기 전에 지금 페이지를 놓습니다. 같은 이유로 vacuum 이 해제 방지 표시 없는 대기자를 만나는 것도 정상 상황이 되므로, assert 대신 제거를 포기하고 그 빈 페이지를 bestspace 에 등록합니다.

### Implementation

`px_scan_input_handler_heap.cpp/.hpp`: get_next_vpid_with_fix 가 다음 페이지 fix 전에 지금 페이지를 unfix 하도록 바꾸고 m_tl_old_page_watcher 를 제거했습니다.
`histogram_sampler_sr.cpp`: scan_ftab_partition, scan_ftab_partition_multi 를 같은 방식으로 바꾸고 old_pw 를 제거했습니다.
`heap_file.c`: heap_remove_page_on_vacuum 에서 대기자가 있으면 assert 없이 warning 로그를 남기고 제거를 포기합니다. 포기 경로는 제거하려던 페이지를 write latch 를 쥔 채 호출자에게 돌려주어, vacuum_heap_page 가 기존 코드대로 heap_add_bestpage 로 등록하게 합니다.
```

새 문체(같은 사실만으로 다시 씀):

```markdown
http://jira.cubrid.org/browse/CBRD-27723

병렬 힙 스캔 워커와 vacuum이 heap 페이지를 서로 기다리다 멈추는 교착을 고치는 PR입니다.

### Purpose

병렬 힙 스캔과 통계 샘플링(`UPDATE STATISTICS ... WITH FULLSCAN`)은 스캔 시작 때 찍어 둔 파일 페이지
비트맵 순서로 heap 페이지를 읽습니다. 그런데 페이지를 넘기는 방식은 체인(페이지가 다음 페이지를 가리키는
연결)을 따라가던 때 그대로여서, 지금 페이지를 쥔 채 다음 페이지를 fix 합니다.

vacuum은 빈 페이지를 체인에서 떼어 낼 때 이웃 페이지를 쥔 채, 떼어 낸 페이지를 할당 해제하려고 다시
fix 합니다. 그 페이지를 비트맵 순서로 먼저 잡은 워커가 이웃 페이지를 기다리면 둘은 서로를 기다립니다.

```
워커   : 페이지 P를 쥔 채 → 이웃 페이지 Q를 fix 대기
vacuum : Q를 쥔 채        → P를 fix 대기
  page_latch_timeout_in_msecs (기본 300초) 까지 양쪽 다 멈춤
    debug 빌드  : assert
    release 빌드: 300초 뒤 질의 실패
```

### Implementation

**1. 다음 페이지를 fix 하기 전에 지금 페이지를 놓음**

비트맵 순서에서는 지금 페이지를 쥐고 있어도 다음 페이지가 보호되지 않습니다(해제된 페이지는 이미
건너뜁니다). 그래서 `get_next_vpid_with_fix()`(`px_scan_input_handler_heap.cpp`)와
`scan_ftab_partition()`, `scan_ftab_partition_multi()`(`histogram_sampler_sr.cpp`)가 다음 페이지를 fix 하기
전에 지금 페이지를 unfix 합니다. 이전 페이지를 들고 있던 `m_tl_old_page_watcher`와 `old_pw`는 제거했습니다.

**2. vacuum이 대기자를 만나면 제거를 포기**

같은 이유로 vacuum이 해제 방지 표시 없는 대기자를 만나는 것이 정상 상황이 됩니다.
`heap_remove_page_on_vacuum()`은 assert 대신 warning 로그를 남기고 제거를 포기합니다. 포기 경로는 페이지를
write latch를 쥔 채 호출자에게 돌려주어, `vacuum_heap_page()`가 기존 코드대로 `heap_add_bestpage()`로
그 빈 페이지를 bestspace에 등록합니다.
```
