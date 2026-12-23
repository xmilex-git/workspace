# Tone and markup of a CUBRID JIRA issue

The model is CBRD-27041 for an improvement and CBRD-26799 for an error. The model of the sentences is the body of CUBRID PR #8096 (CBRD-24029).

The reader is QA, a decision-maker or a developer who does not know this code. The body lets them understand what is wrong or changes, when and for whom, and what marks completion.

## Markup

The file is pasted into jira.cubrid.org. Write JIRA wiki markup, not Markdown.

| Need | Use | Not |
|---|---|---|
| Section label | `*Description*` | `# Description`, `## Description` |
| SQL block | `{code:sql} ... {code}` | fenced block |
| Shell block | `{code:bash} ... {code}` | fenced block |
| Plain output | `{noformat} ... {noformat}` | fenced block |
| Bullet | `* item` | Markdown checkbox |
| Numbered step | `# item` | Markdown heading |

Write function names, parameters and paths as plain text: no backticks, no `{{...}}`. Put no title and no `[TAG]` into the body. Use a table only for measured numbers in a comment.

## What goes in

| Include | Exclude, unless the reader needs it to understand the issue |
|---|---|
| background and impact | function flows, call graphs, data structures, algorithms |
| visible behavior and specification | file lists, line numbers, change counts |
| the smallest complete reproduction | backtraces, root-cause essays |
| the central concept and the affected scope | full regression or unit-test plans |
| a few observable results | alternatives, speculative design, a fact a second time |

- Use plain Korean instead of an internal term. Keep an identifier that the reader needs, and gloss it at its first use.
- Do not add `Issue Triage`, `AI-Generated Context`, `Summary`, TL;DR, or a tutorial.
- Use no emoji and no non-BMP characters.
- Never invent a fact, threshold, build, target, result or design choice. Write `N/A` only where the template needs a section.
- Name only commands that the reader has: `ctp.sh`, `cubrid`, `csql`, `make`, `cmake`, `bash`, `sh`. No `just <recipe>`, alias, local helper or local path.

## 설명 방식

From the body alone, the reader follows **원래 어떻게 돌아가는지 → 무엇이 어긋났는지 → 그래서 무엇이 보이는지**. Start with the normal behavior of that place, never with the defect.

1. One fact in a short sentence. Split a sentence with three clauses.
2. Write 합니다체. A list item, a table cell or a label in a `{noformat}` figure ends in a noun form (잠듦, 대기, 질의 오류).
3. Use easy Korean verbs: 넘겨주다, 잠들다, 깨우다, 챙기다, 바닥나다, 쥐다, 놓다, 몰리다, 한 바퀴 돌다. Replace 수행, 처리, 관리, 보장, 개선, 최적화, 로직 with a verb that shows the action.
4. Gloss a term at its first use, in one clause: "버퍼 풀에서 victim(재사용할 페이지 프레임)을 찾지 못한 스레드는 대기 큐에 들어가 잠들고, 누군가 victim을 넘겨줘야 깨어납니다." When roles are divided, list who does what. Keep English terms in English (victim, flush, quota).
5. Give each number its source in parentheses: (100ms 주기), (기본 300초), (page_flush_interval_in_msecs, 기본 1초, 0이면 무한 대기). Mark a measured value with "실측". Do not write an effect that was not measured.
6. Split the result by build: `debug 빌드 : ...` / `release 빌드: ...`. When only one applies, write only that one.
7. For an order, steps or a wait between parties, add a text tree in `{noformat}` (`└ ├ │`, `→`, one step in a line). The figure adds to the text and does not replace it. No code excerpt in the body.
8. In `Specification Changes`, give the visible change first ("지금은 ~했습니다. 앞으로는 ~합니다"). Then say in one line what does not change ("디스크 포맷, 로그, 프로토콜, 시스템 파라미터는 바뀌지 않습니다").
9. The length follows the size of the matter. A defect of one sentence gets no figure.

### 단어와 논리

- **The subject acts**: a thread, a daemon, a broker, an application. No passive "~되었습니다", no abstract noun as subject ("동기화 호출이 잦아집니다").
- **Each sentence answers the question of the one before**: normal behavior, who does it, their limit, what covers that limit, what went wrong, the result. A paragraph is one step, and its last sentence is the result.
- **Answer the next question of the reader** directly after the sentence: "그럼 그것만 고치면?", "다른 경로는?", "왜 그 순서?".
- **One image through the full text.** A word such as "안전망" from the start also carries the defect and the result.
- **Hedge only where the fact is probable** ("우연히 victim을 주지 않으면"). No "~로 보입니다" for a sure fact.
- **Speak with dates, counts and measurements**: "2017년 도입된 이후 한 번도 동작하지 않았습니다", not "오래된 결함".
- **Say why nobody saw it until now**, in one sentence. For what is out of scope, give the reason and the issue that has it.
- **No evaluative words or labels**: 효과적으로, 안정적으로, 명확하게, 일관되게, 적절히, 다양한, 핵심, 주요, 전반적으로, 보장합니다, 이를 통해, ~함으로써, "문제:", "원인:", "해결:".
- **Join as in speech**: 그런데, 그래서, 그 결과, 그 사이, 하더라도. Not 따라서, 또한, 이에 따라, 뿐만 아니라, 결론적으로.
- **No text about the text**: "이 이슈에서는", "정리하면". The last sentence is a fact.

An example, the `Description` of a Correct Error (from the body of PR #8096, only the part for JIRA):

```text
*Description*

버퍼 풀에서 victim(재사용할 페이지 프레임)을 찾지 못한 스레드는 대기 큐에 들어가 잠들고, 누군가 victim을 넘겨줘야 깨어납니다. flush 데몬처럼 사건이 있어야 움직이는 경로가 아무도 대기 스레드를 챙기지 않는 조용한 시점을 대비해, page maintenance 데몬(100ms 주기)이 안전망으로 victim을 넘겨줍니다.

이 안전망이 2017년 도입 이후 한 번도 동작하지 않았습니다. 다른 경로가 우연히 victim을 주지 않으면 대기 스레드는 page_latch_timeout_in_msecs(기본 300초)까지 기다립니다.

{noformat}
victim 탐색 실패 → 대기 큐 등록 → 잠듦
  300초까지 아무도 깨우지 않으면
    debug 빌드  : assert로 서버 abort
    release 빌드: 질의 오류
{noformat}
```

Why the loop condition is wrong, and which function changes, is in design.md.

## Final check

1. The template fits the work, also for a Sub-task. The body has no title.
2. From `Description` alone, a reader who never saw the code can say what normally happens, what went wrong or changes, and what they see.
3. Each term has its gloss, each number its source. No sentence chains three clauses.
4. The implementation and verification detail stays inside the limits of `SKILL.md`.
5. The `Repro` of a Correct Error is complete and minimal.
6. Claims about specification and performance come from evidence.
7. An empty `Additional Information` is omitted. Absent specification changes are `N/A`.
8. No fact stands in two sections.
