# cubrid-orchestrate-notify — pitfalls

Incidents behind this skill's rules (ADR 0033). A misjudged event (a skipped request, a noisy line) found in
operation becomes an entry here and its rule a line in SKILL.md step 2; the notify scope itself is revisited with
the user from `ticks.log` and the notifier transcript's token counts (ADR 0080).

### P1 — my own TC push came back as 새 커밋
- Rule: The bot TC PR of my own engine PR is `kind: tc` even when I left a review on it, so my own pushes to `tc/pr-<N>` raise no `새 커밋`; `new_commits` is only for PRs someone else authored.
- Applies at: step 2, `scripts/collect.py` (PR grouping)
- Case (2026-12-06, first day of operation): work session cbrd-28629 pushed `193fe205a0` to `tc/pr-8938` (cubrid-testcases#4714, the bot TC PR of my engine PR #8938) and the next tick sent `[cbrd-28629] 새 커밋: CUBRID/cubrid-testcases#4714 (리뷰 중 PR)`. `collect.py` built `tc` as the bot TC PRs not already in `review`, and #4714 matched `reviewed-by:@me -author:@me` (author `app/cubrid-tc-sync-bot`, an earlier review of mine at `23a23e0915`). The grouping now removes my engine PRs' bot TC PRs from `review`.
- Source: the orchestrator session, routing that line
