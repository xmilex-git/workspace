# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

### P1 — retry a failing cubrid-jira after upgrading it
- Case (2026-11-09, PR 8432 review): `cubrid-jira attachment CBRD-27973 --list` failed with `JQL search failed (HTTP 400): ... The character '%' is a reserved JQL character ... (line 1, character 5)`. The install was `be4baac` with `JIRA_BASE = "http://jira.cubrid.org"`; `curl -sI` showed the 302 `location` carrying `jql=key+%253D+CBRD-27973`. The review worked around it through `cubrid_jira.http.fetch_issue`; `uv tool install --force git+https://github.com/vimkim/cubrid-jira` (to `e4747af`, which defaults to https) fixed `attachment` for both CBRD-27973 and CBRD-27972.

### P2 — map jira.env to the names cubrid-jira reads
- Case (reason): The write commands read only `CUBRID_JIRA_USER`/`CUBRID_JIRA_PASSWORD` or `~/.netrc`, while `jira.env` names them `JIRA_USERNAME`/`JIRA_PASSWORD`.
- Case (2026-12-17, CBRD-29057): `cubrid-jira update CBRD-29057 --summary ... --yes` stopped with "No CUBRID JIRA credentials found" in a work session; the same command in a subshell that sourced jira.env and mapped JIRA_USERNAME/JIRA_PASSWORD to CUBRID_JIRA_USER/CUBRID_JIRA_PASSWORD updated the summary, and `cubrid-jira jql` read the new summary back.
