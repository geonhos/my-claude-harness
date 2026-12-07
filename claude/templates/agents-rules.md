## Working rules
- Review Minor and Style items are fixed in the same PR (after a FAIL with the findings, after the PASS in one Minor round).
- A lesson from a report's `## Notes` belongs in a comment on the one open `wiki inbox` issue, not in an issue of its own.
- A risky change is one whose mistake is costly or silent: code that decides permission or access (a gate, a hook, a permission rule, and the parsing of the commands or paths it decides on), code that decides whether work may go on (a verify or test gate), code that deletes user data or rewrites git history, and deploy or release steps. A repository's own rules may name more.
