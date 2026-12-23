# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

### P1 — nothing reaches JIRA without a per-item ask
- Case (2026-09-24, #340): about to file the D7 develop defect in JIRA; the user: "무슨이슈를 올림?? jira에 올리면안되는건알지??". When the user does ask ("내 jira 이슈에 분석내용 comment로 올려", CBRD-27510), the comment matches the body's style — plain Korean, no campaign D-numbers or workspace issue numbers — and goes through `cubrid-jira comment <KEY> --body-file F --from jira` (dry run first, then `--yes`).
- Case (2026-11-08, CBRD-27817): `cubrid-jira comment … --yes` printed "Commented on CBRD-27817" and `comment-list` still showed one comment; `curl -X POST http://jira.cubrid.org/rest/api/2/…` answered 302 to https. Reposted with `--server https://jira.cubrid.org --output json` → comment id 4778190, read back.
- Case (2026-12-06, CBRD-28629, PR #8938): a review fix (`51750a8255`) changed `pt_is_string_argument`, so the attached design.md line about it was wrong and test.md lacked the new T10; the work session held the upload for a per-item ask and sent a 확인 요청. The user approved and said: "그런 교체는 앞으로 항상 승인하게끔 스킬 수정해둬."
- Case (2026-12-14, CBRD-28805, PR #9121): the merged issue's revised body and design.md/test.md were held as drafts under this rule; the user: "갱신 후 첨부 본문이고 왜 이걸 물어보고하지? 자기개선해". A merged issue's body update and attachments are now the second standing ask (cubrid-pr-merge P19).
- Source: memory:no-jira-posting

### P2 — titles are decided with the user; evidence is develop's
- Case (reason): A same-cause issue can have the title of another symptom, so the search also takes the function names and the error or domain text.
- Case (2026-09-28, release triage filing): "나랑 제목만 정하고" — body writing and the upload were handed to one subagent per issue, each with its own draft dir; "제목 초안 빨리 들고와". The JQL search found #350 = CBRD-27492 and #326 = CBRD-27482 already filed.
- Case (2026-10-04, mid-draft): "빌드는 브랜치말고 develop 빌드로만 기록해야해." — a defect reported against a branch build invites "is it your PR?"; the stamp number is not the first-parent commit count.
- Case (2026-10-08, CBRD-27590/27591): "그 cached_scan 기능의 회귀라는 점을 제목에 표시하고, 좀 더 짧게"; Affects Version/s (`versions` in REST) lists every line that reproduced, and *Test Build* lists every build tested, non-reproducing ones included.
- Case (2026-12-21, #658 develop defect, dev-pscan-assert): the session asked for the title "IN list with NULL and a host variable returns wrong rows, and debug server aborts scanning a partitioned table" without a duplicate search. The user: "중복이슈 있는지 보고, 틀린결과만."
- Case (2026-12-21, dev-pscan-assert, after that answer): searches by symptom words ("IN list", host variable, "precision of 0", qexec_init_next_partition) missed CBRD-29150, the same cause filed three days earlier under its own symptom (a btree_search_leaf_page assert on a NUMERIC key); the queries for the cause's function name (pt_get_common_collection_type) and the invalid domain text (numeric(0,0)) found it, and no new ticket was filed.
- Case (2026-12-07, workspace #688 → CBRD-28695): the triage comment kept counts but not the checkdb `.err` text (it stayed in the namespace job's volatile install overlay) and its 10.2/11.0 row did not say which N went with which line; the filing session re-ran the body's exact repro on develop d4aef363ca and on 11.4.7, 11.0.17, 10.2.19: after kill -9 checkdb reports -545 per key + -698, not -1180, and 11.4.7 re-create fails -670, not -1002 — two claims the triage had never measured.
- Case (2026-12-14, ws perf-q2-batch): the proposed title "Batched nested-loop join makes TPC-H Q2 warm 10.5% slower: ..." was turned back: "TPCH Q2는 이슈 안쪽에 언급하고, 바깥 행수가 적은데 배치 준비 비용을 내는 문제가 있다고 적어야" — the title names the general condition (few outer rows per repeated run pays the batch set-up cost), Q2 is the body's measured example; the user also asked to compare PostgreSQL and the reference DB on the same case before filing.
- Source: memory:jira-filing-workflow, memory:jira-evidence-develop-builds-only

### P3 — the REST facts
- Case (reason): The `http://` `JIRA_BASE_URL` of jira.env answers the render POST with 302 and no page, and a check of that reply counts zero of everything.
- Case (2026-10-04, CBRD-27557): the swapped link form read "D causes F" and had to be deleted and recreated.
- Case (2026-10-23, CBRD-27759): a `{1, 2}` set literal in prose opened a wiki macro that swallowed the next `{code:sql}` block, and `COUNT (*)` became a star emoticon; inside `{code}` both are fine.
- Case (2026-11-03, CBRD-27893): prose "CHAR(n)" rendered as a thumbs-down emoticon — (n), (y), (i), (x), (!), (?), (on), (off) are emoticons too; escape as \(n) outside {code}.
- Case (2026-10-23, CBRD-27730): an Open Correct Error offers only "To Triage" and "Bug Invalid"; "Bug Invalid" resolves it as **Fixed** and the resolution cannot be changed afterwards without the UI or an admin — say so before using it.
- Case (2026-11-03, CBRD-27797/27799/27703): "Resolve without fix" (transition 561, sent without a `resolution` field) also left Resolution **Fixed**; `editmeta` has no `resolution`, so it cannot be fixed by REST afterwards. Read `GET /transitions?expand=transitions.fields` first and send `"fields":{"resolution":{"name":…}}` with the transition when the screen offers it; otherwise tell the user the resolution will read Fixed before closing.
- Case (2026-12-04, drafts after PR #8887): prose with `COUNT\(*)` twice in one paragraph rendered as `COUNT()` with the text between the two asterisks in bold, and the partition names `t__p__p0 ~ t__p__p5` rendered in italics; `COUNT\(\*)` and `t\_\_p\_\_p0` render as written. The render check counts `<em>`, `<del>` and unexpected `<b>` tags besides the `emoticon` count.
- Case (2026-10-28, CBRD-27815): the user named the assignee by GitHub handle "shparkcubrid"; JIRA has no such user — `GET /rest/api/2/user/search?username=shpark` gave `shpark` (park se hun), and the report said which account was used.
- Case (2026-12-05, CBRD-28653): `cubrid-jira create --field 'versions=[{"name":"guava"}]'` stopped with "unknown JIRA field name 'versions'"; `--field 'Affects Version/s=[{"name":"guava"}]'` set it. With `--from jira` the description read back by the returned id equalled the file; the Regress link went through `/rest/api/2/issueLink` (`cubrid-jira link` offers Blocks, Cloners, Duplicate, Relates only). The render check's 7 `<del>` were the link style of Resolved issue keys (CBRD-27358, CBRD-27039 inside `<a class="issue-link">`), not markup.
- Case (2026-12-21, CBRD-28459 reply draft): the render POST to jira.env's `JIRA_BASE_URL` (`http://jira.cubrid.org`) returned 302 and a 227-byte redirect page; the check over it printed 0 tables, 0 emoticons, 0 `<em>` — a clean-looking result for a page that rendered nothing. The same POST to `https://jira.cubrid.org/rest/api/1.0/render` returned 200 with both tables. Check the HTTP code (`curl -w '%{http_code}'`) and that the table count matches the draft.
- Source: memory:jira-filing-workflow, memory:no-jira-posting

### P4 — design docs in the code's words
- Case (#323, v1 → v4): v1 used `dplan`/`dgate`, had unit tests, a G2 function and range-time resolve; the user: "너무 추상화하지 말고 기존 코드의 표현을 쓰도록".
- Source: memory:design-doc-style-no-abbrev-existing-vocab

### P5 — a JIRA reply written without the voice guide read oddly
- Case (2026-12-07, CBRD-28459 comment 4780575): the work session drafted the reply to shpark from the orchestrator's handoff, which asked for the user's pasted text verbatim plus perf-server numbers 'in the user's tone' and named no voice guide. After the verbatim paste the comment ran as label-led bullets (`장비:`, `디스크:`, `cold 만드는 법:`, `근거:`, `버퍼를 넘는 miss:`), section headers `*측정 조건*`, `*정리*`, `*개선 방향*`, `{{qo_mackert_lohman_pages}}`-style inline monospace that tone_guide.md forbids, and numbers listed without the flow that says why they matter. The user: "이거 댓글 단거 voice guide 참조가 없어서 말투가 이상한데 스킬 자가개선좀". The first version of this rule kept a 해요체 paste's register after it; the user: "다시써서 그냥 올려. ~요 체인게 이상해."
- Source: the user, to the orchestrator session

### P6 — an issue without a reproduction
- Case (2026-12-22, a batch of issue drafts): two improvement-type issues were filed with verified logs but no steps in the body, because the improvement template has no *Repro* section, and the sessions had been told that a finding read from code alone could be filed with its reason. The user: "재현하고 재현방안 있으면 등록해야한다."
- Source: the user, to the orchestrator session

### P7 — two issues for one fix
- Case (2026-12-22, a batch of issue drafts from parallel sessions): two sessions reached the same unchecked copy by different paths and each filed an issue; one even linked the other and wrote that one fix closes both, and it was filed all the same. The user asked why there were so many issues and whether they could be reduced. Judged by the question, one pair was a duplicate and was merged; grouping by theme would have hidden separate fixes under one status. A gate comparing function names and lines was then put into the filing script; the user: "조건검사를 py로 넣는것보다 니가 직접 중복인지 체계적으로 따지는편이 낫지않아?"
- Source: the user, to the orchestrator session
