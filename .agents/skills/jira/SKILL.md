---
name: jira
description: Look up CUBRID JIRA issue context. Use when a CBRD-XXXXX ticket is mentioned or when the user asks about a JIRA issue.
argument-hint: <CBRD-XXXXX>
---

Show the context of a CUBRID JIRA issue. The argument is the key (CBRD-25123). If there is none, ask for it.

$ARGUMENTS

1. Run `cubrid-jira search TICKET_ID`. It reads the local cache first, then JIRA. Show its output as it is.
2. **`cubrid-jira` is not on PATH**: stop, and give the user the installation: `uv tool install git+https://github.com/vimkim/cubrid-jira`. If `uv` is missing too: https://docs.astral.sh/uv/getting-started/installation/
3. **A JQL or HTTP error**: before any workaround, run `uv tool install --force git+https://github.com/vimkim/cubrid-jira` and try one time more. (P1)
4. **It still fails**: report the exact error. Do not guess the content.

**Write commands** (`update`, `comment`, `transition`, `assign`, `link`, `create`) do not read `jira.env`. Map its names in a subshell, print nothing of it, and read the change back with `cubrid-jira jql` (P2):

```bash
( set -a; . ~/.config/cubrid-skills/jira.env; set +a; CUBRID_JIRA_USER="$JIRA_USERNAME" CUBRID_JIRA_PASSWORD="$JIRA_PASSWORD" cubrid-jira <cmd> ... --yes )
```

`cubrid-jira-issue-write` says which writes are permitted, and which `--server` a write needs.
