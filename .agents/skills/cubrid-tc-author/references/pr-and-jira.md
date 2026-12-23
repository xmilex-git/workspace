# Branch, PR, JIRA comment

## §1 Branch (before step 3: write the case inside this worktree)

**Merged mode**: a 후속 TC PR from the fork, one for each issue:

```bash
# sql → cubrid-testcases; shell → cubrid-testcases-private-ex (both have remotes origin=CUBRID, fork=xmilex-git)
cd ~/dev/cubrid-tc-worktree/develop      # or ~/dev/cubrid-tc-ex-worktree/develop
git fetch -q origin develop
git worktree add -b cbrd_<N> ../cbrd_<N> origin/develop
# ... write the case there (Step 3), verify (Step 4), then:
git -C ../cbrd_<N> add sql/<dir>/cases sql/<dir>/answers        # shell: shell/<dir>
git -C ../cbrd_<N> commit -q -m "Add testcase for <English summary> (CBRD-<N>)" -m "<2-4 lines: what the case pins and how it is judged>"
git -C ../cbrd_<N> push -u fork cbrd_<N>
```

**Commits** follow the rulebook ("The PR" in `sql/AGENTS.md` / `shell/AGENTS.md`): one of six words and `testcase for …`.

- Add (new TC), Stabilize (same result on each run), Revise (an outside change needs it), Extend (new scenarios), Refactor (the check stays), Fix (the TC was wrong). Different words go into different commits.
- The body says why the change is necessary and what it changes. For an answer, say which lines and why. End with the attribution trailer of the harness.
- Commit only the files of the TC: no `.result`, `csql.err`, logs, volumes or cores.

**Open mode**: the TC goes into the bot branch of the engine PR.

0. No engine PR yet: write and verify on a local branch, `git worktree add -b tc-cbrd_<N> ../tc-cbrd_<N> origin/develop`. Commit locally and never push it to the fork. After the engine PR opens, do steps 1-3 and `git cherry-pick` the commits.
1. Wait until `git ls-remote origin refs/heads/tc/pr-<PR>` exists **and** its head is the bot's "chore: Initialize TC branch" commit. A push before that commit prevents the TC PR (SKILL.md P6).
2. `git fetch origin +refs/heads/tc/pr-<PR>:refs/remotes/origin/tc/pr-<PR>`, then `git worktree add ../tc-pr-<PR> origin/tc/pr-<PR>`. Write, verify, commit, `git push origin HEAD:tc/pr-<PR>`. This is the one push to upstream that is permitted.
3. The bot opened a draft TC PR in each TC repo: `gh pr list -R CUBRID/<cubrid-testcases|cubrid-testcases-private-ex> --head tc/pr-<PR> --json number,url`. Edit title and body (§2, §3) of each one that got commits: `gh pr edit <n> -R <repo> --title ... --body-file ...`. Leave an empty one to the bot.

## §2 Title

`[CBRD-<N>] Add testcase for <what the case pins, English, lower case after the first word>`. Use the words of the commits, each one time, in the order above (`Add and revise testcases for …`). Do not copy the JIRA title. For R3 in merged mode there are two PRs; each body links the other in its first lines.

## §3 Body: 합니다체

Read `.agents/skills/cubrid-pr-create/tone_guide.md` first. Save the body as `<rundir>/tc-pr-body.md` (`pr-body.md` is the engine PR). Fill every `<...>` and keep every section:

```markdown
- Issue: http://jira.cubrid.org/browse/CBRD-<N>
- Engine PR: https://github.com/CUBRID/cubrid/pull/<PR> (`develop`, `<fix sha 9>`, <merge date>)

## 개요

<2-3 문단: 수정 전 동작과 문제, 엔진 PR이 바꾼 것. 사용자 관점의 용어로.>

- **파일:** `sql/<dir>/cases/cbrd_<N>.sql`
- **정답:** `sql/<dir>/answers/cbrd_<N>.answer` (CTP 생성, 직후 빌드 optdebug)
- **판별:** <sql|shell|둘 다>, 근거 <한 줄>. <R5일 때: 정합성 TC라 직전 빌드도 통과하며, 결과가 전후 동일함을 확인하는 것이 목적입니다.>

## 설계

- **<굵은 머리말>** <판정 방법: 참조 쌍둥이와 trace 토큰, 마스킹 때문에 숫자를 쓰지 않는 이유>
- **<데이터>** <크기와 임계값, 그룹별 건수가 다르게 한 이유>
- **<정리>** <trace off, 파라미터 복원>
- **<recompile>** <trace를 읽는 질의에만 recompile을 붙인 이유 한 줄: 앞 케이스가 남긴 plan을 show trace가 출력하지 않도록>

## 커버리지 (<K> 케이스)

| 케이스 | 시나리오 | 기대 | develop(직전) |
|---|---|---|---|
| 1 | <...> | <...> | <직전 빌드의 답 또는 "동일"> |

## 커버리지에서 뺀 것

- <코드 조사 목록에서 케이스가 되지 못한 행과 이유: 지점 사이 drift, 알려진 develop assert, 결정성 부족. 작업 중 찾은 결함은 JIRA 키로 적고, 해결 뒤 더할 검사를 한 줄로.>

## 검증 (optdebug, CTP `sql` 케이스 디렉터리)

| 지점 | 커밋 | 결과 |
|---|---|---|
| 직전 | `<sha 9>` (<merge_commit>^) | NOK — <어느 케이스가 어떻게 달랐는지 한 줄> |
| 직후 | `<sha 9>` | OK ×3 |
| 최신 develop | `<sha 9>` (<날짜>) | OK |
| 직후, CCI | `<sha 9>` | OK (`.answer_cci` <없음 / 추가: 이유>) |
| 직후, `<상위 디렉터리>` 전체 | `<sha 9>` | OK (<다른 TC NOK: 없음 / 키와 develop에서도 NOK>) |
```

Write what the table shows. In an R5 PR, the row "직전 OK" gets the sentence of `판별`.

**Inline design comments**: one review (event `COMMENT`) on the TC PR, in the voice of `.agents/skills/cubrid-pr-review/voice-guide.md`.

- 1 to 3 lines of **plain text** for each comment: no title line, no inline code, no bold. Write as a team member explains a choice ("~라서 ~로 두었습니다", "수정 전에는 ~가 나왔습니다").
- Keep engine terms in English (cached scan, fixed scan, key filter, covering index, NEXT_VALUE). Never use the working words of this skill (참조 쌍둥이 → "force index로 읽는 비교 질의", 판정, 지점) or a narrated heading ("~를 타던 모양입니다", "~는 값으로 고정합니다") (user, 2026-10-11).
- A line of the case file gets the design reason ("왜 이 데이터·힌트인가"). A line of the answer gets what pre printed there ("수정 전에는 10, 55, 55였습니다.").
- Write only facts that `results.md` verifies. Correct a posted comment in place: `gh api -X PATCH repos/CUBRID/<repo>/pulls/comments/<id> -f body=...`.

```bash
gh api -X POST repos/CUBRID/<repo>/pulls/<n>/reviews --input review.json
# review.json: {"event":"COMMENT","body":"","comments":[{"path":"sql/.../cbrd_<N>.sql","line":<n>,"side":"RIGHT","body":"<title>\n\n<paragraph>"}, ...]}
```

After a 504 or `stream error: stream ID 1; CANCEL`, read `gh api repos/CUBRID/<repo>/pulls/<n>/reviews` before you post again: the review can exist.

## §5 JIRA comment: three kinds only

1. **"성능 TC 필요"**: out of scope (R4 without a twin). Or any TC PR whose issue has a time, I/O or memory target in its acceptance criteria: the PR covers the results, the comment says which performance TC is still necessary (user, 2026-10-08). With a PR, start with one line that names the TC path and what it checks (model: CBRD-27181 comment 4776759).
2. **No TC possible** (R6).
3. **Regression of the latest develop** (verify.md §6).

Any other write to JIRA is forbidden, except the comment of verify.md §6b.

- Style: `.agents/skills/cubrid-jira-issue-write/tone_guide.md`, 한다체, JIRA wiki markup (`*제목*`, `{code:sql}`, `{noformat}`, `* 항목`), identifiers as plain text (no backticks, no `{{ }}`).
- Name **only issue keys and commit hashes**: no workspace issue numbers, no local tools or paths, no run ids.
- A comment of kind 1 without a PR, or of kind 2, starts with the line `[~hikwon]` (권호일, QA) (SKILL.md P11).

Fill a template and save it as `<rundir>/jira-comment.txt`:

```
*TC 작성 판단*
이 이슈의 변경은 <함수/경로>의 <시간|I/O|메모리>만 바꾸고, 질의 결과와 실행 계획·trace 문자열은 수정 전후가 같다 (<fix sha 9>와 그 부모 <pre sha 9>의 optdebug 빌드에서 확인).
정합성 TC로는 변경을 판별할 수 없어 CTP 테스트케이스를 추가하지 않는다.
필요한 것은 성능 TC(shell_perf)다: <무엇을 어떤 데이터로 재서 어떤 비율을 기대하는지 2-3줄>. 같은 실행 안에서 옛 경로를 돌릴 힌트나 파라미터가 없어 비교 대상이 없으므로 이번에는 추가하지 않는다.
```

```
*TC 작성 판단*
이 이슈는 <관측 조건: 기존 shell 테스트가 쓰는 수단으로는 결정적으로 일으킬 수 없는 경합 | ...>에서만 드러나 CTP sql·shell 테스트케이스로 결정적으로 판별할 수 없다 (<pre sha 9> / <fix sha 9> optdebug 빌드에서 <무엇을> 시도; 공유 비교 지점을 썼으면 수정 커밋과의 관계를 함께 적는다).
테스트케이스를 추가하지 않는다. <대안이 있으면 한 줄>.
```

```
*최신 develop 회귀*
CBRD-<N>의 테스트케이스가 수정 커밋 <fix sha 9>에서는 통과하고 그 부모 <pre sha 9>에서는 의도대로 실패하지만, develop <dev sha 9>에서는 <코어|assert|결과 차이>가 난다.
{noformat}
<assert line or result diff, ≤10 lines>
{noformat}
재현 질의:
{code:sql}
<SQL>
{code}
테스트케이스 PR은 이 회귀가 정리될 때까지 보류한다.
```

Post it. First look at the dry run, then record the comment URL in `results.md`:

```bash
cubrid-jira comment CBRD-<N> --body-file <rundir>/jira-comment.txt --from jira          # prints what would be sent
cubrid-jira comment CBRD-<N> --body-file <rundir>/jira-comment.txt --from jira --yes
```

## §6 Bot reviews (greptile, codex) on a TC PR

1. List every item: inline comments, reviews, and the summary comment. Read "Last reviewed commit" of the summary: the head can already cover the item.
2. List the replies of each thread (`gh api repos/<repo>/pulls/<n>/comments`, `in_reply_to_id`). When a correct reply is there and the head pins the claim, record its URL and post nothing.
3. Else verify each claim: covered on the head, real gap, or invalid, with evidence.
   - A real gap goes through steps 3 and 4: answer on fix, pre one time, fix 3 times, dev one time. Push, correct the PR body, and write one Korean plain-text reply for each thread with the commit, the case and the three-point result ("리뷰 답글" in `cubrid-pr-create/tone_guide.md`).
   - When a bot asks for a wider range or more distinct values, run that shape against the faulty path first. A shape that the faulty path answers in the same way closes nothing (CBRD-26722 Case 15).
   - When a probe exposes an engine defect, stop the change and tell the user.
4. A commit after the PR opened answers the threads that it resolves in the same pass. Record the thread ids in `results.md`.
5. Record each real gap as SKILL.md "After the PR" says.
