---
type: troubleshooting
status: active
updated: 2026-11-30
sources: ["#383", "#385", ask 1796015126-62649-17552, "GH_DEBUG=api gh issue list --label wiki --limit 3"]
verified_by: GH_DEBUG=api gh issue list --label wiki --limit 3 (the request is the GraphQL IssueSearch query)
---
# `gh issue list --label/--search` can miss an issue created seconds earlier

**Symptom.** A check that lists issues by label does not see an issue made a few seconds before, so a title check against it does not dedupe back-to-back runs. #379 and #380 (also #383's twelve pairs) are the same Note filed twice 5-8 s apart.

**Cause.** `gh issue list --label X` runs on GitHub's search index: `GH_DEBUG=api gh issue list --label wiki --limit 3` shows a GraphQL `IssueSearch` query using `search(type: $type, ...)`. That index is eventually consistent, so a just-created issue may be absent.

**Fix.** For a read that must see a recent write, use `gh issue view <n> --json comments` or another read from the database (not a search). Do not use `--label` or `--search` listings as a dedupe guard for issues created in the same minute.

**Evidence.** Analyst ask 1796015126-62649-17552 (#385); issue #383 for the duplicates.
