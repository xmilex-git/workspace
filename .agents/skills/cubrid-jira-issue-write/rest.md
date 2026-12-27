# Write to JIRA by REST

Use this only for an item that `SKILL.md` "What reaches JIRA" permits. `(P<n>)` points to the incident in `PITFALLS.md`.

## Rules for each write

- Credentials: `~/.config/cubrid-skills/jira.env` (`JIRA_BASE_URL`/`JIRA_USERNAME`/`JIRA_PASSWORD`), or `CUBRID_JIRA_USER`/`CUBRID_JIRA_PASSWORD`. Give them to curl on stdin (`printf 'user = "%s:%s"\n' … | curl -K -`), never on argv. (P3)
- Use `https://jira.cubrid.org`. The `http://` URL answers 302, and a POST then writes nothing but prints success. Give `cubrid-jira` writes `--server https://jira.cubrid.org`, and read each back by the id that it returns (`--output json`). (P1)
- Render a body before you file it: POST to `https://jira.cubrid.org/rest/api/1.0/render` with `rendererType: atlassian-wiki-renderer`. Check the `code-sql` panels and the `emoticon` count. Escape prose such as `\{1, 2\}`, `\(\*)`, and the underscores of `t\_\_p\_\_p0`. (P3)

## Create an issue (P3)

`POST https://jira.cubrid.org/rest/api/2/issue`:

```json
{"fields":{"project":{"key":"CBRD"},"issuetype":{"id":"40"},"summary":"…","description":"…","versions":[{"name":"11.5"}],"customfield_210565":{"value":"Not Yet"},"assignee":{"name":"…"}}}
```

- Type ids: 40 Correct Error, 41 Improve, 47 Development Subject, 126 Internal Management, 171 Refactoring, 10500 Task, 5 Sub-task (with `"parent"`).
- `versions` is Affects Version/s. `customfield_210565` is QA Scenario: "Not Yet" or "Required".
- The assignee is the one that the user names; the login of the user only by default.
- APIS (driver) tickets use the same ids and templates, with the unreleased version of the driver (JDBC-11.4.0, CCI-11.3.0) or `guava`.

## Links

- `cubrid-jira link --type Relates|Blocks …` makes the simple links.
- Else POST to `/rest/api/2/issueLink`. `inwardIssue` is the issue whose page shows the outward text of the type. A defect D that feature F caused: `{"type":{"name":"Regress"},"inwardIssue":D,"outwardIssue":F}`.
- Read the link back on both issues.

## Attachments

`cubrid-jira update/comment-update` cannot upload. Use:

```bash
source ~/.config/cubrid-skills/jira.env
printf 'user = "%s:%s"\n' "$JIRA_USERNAME" "$JIRA_PASSWORD" | curl -sS -K - -X POST \
  -H "X-Atlassian-Token: no-check" \
  -F "file=@.git_ignored_dir/jira/<TICKET_KEY>/design.md" \
  -F "file=@.git_ignored_dir/jira/<TICKET_KEY>/test.md" \
  "https://jira.cubrid.org/rest/api/2/issue/<TICKET_KEY>/attachments"
```

- Check with `GET .../issue/<TICKET_KEY>?fields=attachment`.
- To replace a file: POST the new one, compare the bytes (`cmp`), then DELETE the old id. (P1)
- For an unfiled draft, skip the upload and tell the user to attach the files after filing.
