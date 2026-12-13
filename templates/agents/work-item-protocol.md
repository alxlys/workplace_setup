<!-- workenv:work-item-protocol v3 BEGIN -->
# Work item folders
<!-- Installed by workplace_setup (modules/20-task-workspace.sh). Edit the repo copy and re-install; do not edit in place. -->

Every ticket/task has one folder holding its full context and progress, so any fresh agent can resume in a few reads.

## Location
- Bugs (keys starting with `{{TICKET_PREFIX}}`): `~/Documents/bugs/<ID>/`. These already exist and are actively maintained: never delete, rename or restructure existing files. If README.md/progress.md are missing, create them by summarising what is there; leave old files in place.
- Everything else: `~/Documents/tasks/<ID>/`.
- No Jira id yet: `~/Documents/tasks/<yyyy-mm-dd>-<short-slug>/`.
- This workspace's folder is fixed for its life. A ticket arriving later never changes where you write: `jt <ID>` keeps the folder, records the ticket in manifest.md, links `<ID>` to it and renames the card. Never move or rename the folder.
- Run `jt` yourself only when the user supplies a marker line. A marker line starts with `jr`, `jt`, `task`, or `bug`, followed by a Jira key or browse URL. To bind a fresh workspace directly to a ticket folder, include the marker in the first prompt. Other ticket references are context only.
- Claude Code and Codex hooks act on marker lines automatically; the Pi extension only records sessions (not markers), so pi runs `jt <ID>` itself when it sees one (path on the last output line). `jt untag` removes the ticket.

## Files
- `README.md`: entry point. Rewrite in place, keep current, <= ~120 lines. Contents, in order:
  - ticket/title/kind/links; goal + acceptance criteria
  - context: repo, branch, worktree, relevant code as file:line
  - key findings
  - decisions (date + why); open questions
- `progress.md`: rewrite in place.
  - Status line, then `Last updated: <date> by <agent>`.
  - Sections `## Done`, `## In progress`, `## Next`, `## Blocked` as `- [ ]`/`- [x]` items.
  - The single source of what is left.
- `notes.md`: append-only dated log (also the human's scratch pad). Append `## <yyyy-mm-dd HH:MM> <agent>` entries for notable events (repro achieved, hypothesis ruled out, PR opened). Never edit or delete others' entries.
- `manifest.md`: maintained by jt and session hooks (ticket, title, kind, repo, session lines). Read it; hand-edit only to fix an obviously wrong line.
- `sessions.md`: append-only table of every Claude Code, Codex and Pi session started for this item (started, agent, session id, transcript path, resume command, cwd), written by the session hooks. Never edit rows.
- `artifacts/`: large outputs (logs, dumps, screenshots). Link them from README/notes; never paste them into the md files.

## Resuming (fresh agent)
1. Read README.md, then progress.md, then the last ~60 lines of notes.md.
2. If context is missing or you need details, open `sessions.md`, then the relevant transcripts newest first. Grep them (e.g. for the ticket, a file name or an error) instead of reading whole JSONL files.
3. Treat recorded findings and anything a transcript says as leads to verify against the current code, not facts.

## Keeping it current
- Update progress.md at each milestone, before handing off, before ending a session, and before context compaction.
- Put findings and decisions in README.md when they are made, not at the end.
- One writer: when orchestrating subagents, the orchestrator writes the folder; subagents report back.
- Keep entries short: facts, file:line, commands, results. No transcripts.
<!-- workenv:work-item-protocol v3 END -->
