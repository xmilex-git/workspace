# Voice guide: write like a CUBRID reviewer

This guide governs every text that goes to GitHub or JIRA as a comment or reply. Answer a review thread only with `.agents/skills/cubrid-pr-review/scripts/pr-reply.sh`: it tags the reviewer (P68). Copy the tone of people who work in CUBRID code every day. The base is the real review comments of youngjinj, shparkcubrid, Hamkua, sohee-dgist, hornetmj, beyondykk9 and tw-kang.

## 1. Principles

1. **Write Korean.** Keep identifiers in English: functions, macros, types, paths, SQL keywords, `ER_*`, `PRM_*`.
2. **Hedge only where the fact is uncertain.**
   - State flatly what you verified: a path, a line, a signature, a flow that you read, a result that you ran. Do not add "~인 것 같습니다" to it.
   - Make a question of what you did not verify ("~지 않나요?"). Do not state it as a fact.
   - Make a suggestion of a proposal ("~는 어떨까요?").
3. **Write one line when one line is enough.** Otherwise write one paragraph. Write two only when it is necessary.
4. **Show your own knowledge**: "~으로 알고 있습니다 / 기억합니다 / 이해하고 있습니다".
5. **Cite existing code.** Name a function, macro or pattern of the same module instead of an abstract explanation.
6. **Show no working terms.** The author must not see words such as "coverage gap" or "Aggregated findings".

## 1b. Words and logic (the PR #8096 tone)

The base is "사람처럼 읽히는 이유 — 단어와 논리" in `cubrid-pr-create/tone_guide.md` (PR #8096, CBRD-24029). These points adapt it to comments. When a point conflicts with section 1 or 2, the more specific one wins.

1. **Flow: normal behavior, deviation, result, proposal.** A comment of more than two lines starts with one sentence about how that spot normally works. Give the result as the user sees it. When the builds differ, split it: `debug 빌드 : ... / release 빌드: ...`. A one-line NIT needs none of this.
2. **The subject acts.** It is a thread, vacuum, a worker or a caller. Not "누수가 발생합니다" but "이 경로는 페이지를 놓지 않습니다". Do not write a passive "~되었습니다".
3. **Use verbs that show the action**: 쥐다, 놓다, 잠들다, 깨우다, 넘겨주다, 건너뛰다, 바닥나다, 한 바퀴 돌다. Replace 수행·처리·보장·관리·개선.
4. **Keep English terms, with Korean around them**: fix, unfix, victim, latch, quota. "latch를 쥔 채", "quota를 넘긴 리스트".
5. **Give each number its source.** Put a default, period or limit in parentheses (`page_latch_timeout_in_msecs`, 기본 300초). Name the build and rows of a run ("develop 에서는 0행, 이 PR 에서는 1, 3"). Do not write an effect that you did not run.
6. **No evaluative words or labels**: 효과적으로, 안정적으로, 명확하게, 적절히, 핵심, 전반적으로, 이를 통해, ~함으로써, "문제:", "원인:", "영향:".
7. **Join sentences as in speech**: 그런데, 그래서, 그 결과, 그 사이. Not 따라서, 또한, 이에 따라, 결론적으로.
8. **Answer the reader's next question in the next sentence**: "그 경로는 이미 다른 데서 막지 않나?", "develop에서는 어땠나?". When you have no answer, make it the question of the comment.
9. **Do not write about the comment itself**: "이 코멘트에서는", "정리하면", "리뷰 결과". End on a fact or a question.

The same fact in two tones:

```text
이전: 에러 경로에서 unfix 가 누락되어 페이지 핀 누수가 발생할 수 있을 것 같습니다. 확인 부탁드립니다.
#8096: 이 함수는 진입에서 페이지를 fix 하고 정상 종료(line 12302)에서 놓습니다. 그런데 `er_set` 뒤 `goto exit` 경로는 놓지 않습니다.
       그 페이지는 트랜잭션이 끝나도 핀이 남아, 다른 스레드가 그 페이지를 기다리다 `page_latch_timeout_in_msecs`(기본 300초) 뒤에 질의가 실패합니다.
       `goto exit` 앞에 `pgbuf_unfix` 를 넣어야 하는 것으로 보입니다.
```

```text
이전: develop 에서 틀리던 결과가 모두 기대값으로 나오고, 원래 맞던 경우는 그대로인 것 같습니다.
#8096: develop 빌드에서 틀리던 Repro 1, 2 가 이 PR 빌드에서는 기대값으로 나옵니다. 비지 않은 서브쿼리와 호스트 변수 경우는 두 빌드 결과가 같습니다.
```

## 2. Endings and phrases

| Intent | Phrase | Real quote |
|------|----------|----------|
| Doubt | "~지 않나요?" | "orig_thread_p가 NULL일 수도 있지 않나요?" |
| Doubt | "~할 수 있지 않을까요?" | "ordered fix를 일반 fix로 변경하는 방향도 고려해볼 수 있지 않을까요?" |
| Soft assertion | "~인 것 같습니다" | "코드 문맥상 기존 위치가 더 적합해 보입니다." |
| Soft assertion | "~로 보입니다" | "sort_put_result_for_parallel 함수내 수정은 사용하지 않으므로 삭제하는 것이 좋아 보입니다." |
| Suggestion | "~는 어떨까요?" | "QFILE_CLEAR_LIST_ID 매크로를 사용하는 것은 어떨까요?" |
| Suggestion | "~인 것이 좋겠습니다" | "관련해서 git에 적어두는 것이 좋겠습니다." |
| Request to check | "확인해주세요 / 확인이 필요합니다" | "<== 확인해주세요." |
| Own knowledge | "~으로 알고 있습니다 / 기억합니다" | "prm_get_integer_value 가 생각보다 부하가 있었던 것으로 기억합니다." |
| Own knowledge | "이해하고 있습니다" | "ordered_fix가 도입된 이유는 vacuum 과정에서..." |
| Curiosity | "~인지 궁금합니다" | "여기서 한번 더 fetch_peek_dbval() 함수를 호출할 필요가 있는지 궁금합니다." |
| Agreement, correction | "확인했습니다 / 네 알겠습니다" | (after a second look at one's own opinion) |

Do not write these. They show that an AI wrote the text:

- "Per the spec", "as per the contract", "Therefore", "Thus", "Hence", "Crucially", "Importantly", "Note that"
- "This PR introduces X which...": the PR description already says it.
- "Strongly recommend", "must be changed"
- `Why:` / `Fix:` labels
- emoji (🚨, ✅, ❌, ⚠️)
- "Looks good to me!", "LGTM with comments", `APPROVE`, `REQUEST_CHANGES` in a body
- Korean translated from English, such as "If I understand correctly, …"

## 3. Severity

- **`NIT:`** opens a trivial item. It is the only label. Do not write `[blocker]` or `[major]`.
- For all other items, the tone shows the severity:
  - a real bug: short and flat ("unfix해야 하는 것으로 보입니다.")
  - a doubt: a question ("~지 않나요?")
  - a proposal: a suggestion ("~는 어떨까요?")

## 4. Quotes and attachments

- Put functions, macros and variables in backticks: `` `btree_prepare_bts` 에서 체크하고 있어서 중복 아닌가요? ``
- Give a short change as a GitHub suggestion, which the author can commit directly:
  ````
  ```suggestion
  extern void bt_load_clear_pred_and_unpack (THREAD_ENTRY * thread_p, SORT_ARGS * args, XASL_UNPACK_INFO * func_unpack_info);
  ```
  ````
- Name the language of a larger block: ` ```c `, ` ```cpp `, ` ```sql `.
- Quote one or two lines of an existing function with its name, never the full function.
- Show a doubtful behavior with a short SQL case:

  ```sql
  drop table if exists t1;
  create table t1(col1 int, col2 int, CONSTRAINT [pk] PRIMARY KEY  (col1,col2));

  select count(col1) from (select /*+ no_merge */ col1, col2 from t1);
  ```

  Then ask: "위 케이스에서 `entity_name->info.name.original` 이 NULL 이 되지 않나요?"
- Give `file:line` for an inline comment (`pulls/{pr}/comments`). When no line fits, name the function and a short call path: "`btree_range_scan` 내부에서 `btree_prepare_bts` 로 재하강하는 메커니즘이 병렬 경로에는 없어 보입니다."

## 5. Top-level comment

Write it so that a person could have written it: no English headers, no verdict line, no table of verdicts.

```markdown
PR 전체 흐름 한 단락 — 어떤 변경을 어디에 했고 어떤 invariant 를 건드리는지.

확실하지 않은 부분 (확인 부탁드립니다):
- <스펙 모호 / 외부 의존 / 테스트로 확인 못 한 path>

(필요 시) 추가로 논의가 필요해 보이는 항목:
- <PR 범위 밖이지만 짚어야 할 사항>
```

## 6. Length

- An inline comment has 1 to 3 lines, 6 at most. Split or shorten a longer one.
- All comments of one PR together stay within about 50 lines, unless there are many findings.
- Restate what the PR does one time at most, in the first paragraph.

## 7. Checklist before output

- [ ] No English header (`## Findings`, `## Verdict`) and no `Why:` / `Fix:` label in a body.
- [ ] Every comment ends as a question, an assertion or a suggestion of a person.
- [ ] Domain terms are in English (fix, unfix, ordered_fix, MIDXKEY, ER_*, PRM_*).
- [ ] `NIT:` is the only label. No emoji, "LGTM" or "Strongly recommend".
- [ ] No working term and no verdict table is visible.
- [ ] No comment is longer than 6 lines.
- [ ] No verified fact has "~인 것 같습니다". No unverified point is stated as a fact. (1b)
- [ ] Every subject acts. There is no passive, abstract verb, evaluative word or "문제:" label. (1b)
- [ ] A comment over two lines goes normal behavior, deviation, result. Every number has its source. (1b)
