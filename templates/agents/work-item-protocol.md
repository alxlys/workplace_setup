<!-- workenv:work-item-protocol v6 BEGIN -->
# Work item folders
<!-- Installed by workplace_setup (modules/20-task-workspace.sh). Edit the repo copy and re-install; do not edit in place. -->

Every ticket/task has one folder holding its full context and progress, so any fresh agent can resume in a few reads.

## Location
- The folder is what `jt resolve <ID>` prints. If `$WORKITEM_DIR` is set, that is your folder; work there. `jt resolve <other ID>` prints that ticket's own folder, not yours. Never create task folders by hand for a ticket: run `jt resolve <ID>`. Legacy bug folders under `~/Documents/bugs/` are kept as-is and resolved automatically.
- New folders: `~/Documents/tasks/<yyyy-mm-dd>-<slug>`, created by `jt new <words>` or by the cmux task workspace. Folders are never moved, renamed or deleted.
- Infer the ticket subject from the user's request, conversation context, branch/worktree, and candidate IDs surfaced by hooks. When the subject is clear, run `jt <ID>` to link it and rename the task/card/header; do not require a marker line. Ask the user only when the subject is ambiguous. Keep context-only ticket references unlinked.
- If evidence shows the work for <ID> lives in another folder (or the user asks), run `jt remap <ID> <folder|--to-current> --reason "..."`. It only edits the id->folder map (never moves files); announce it as `remapped <ID>: <old> -> <new> (<reason>)`. `jt history <ID>` shows the trail; remap back to undo. `jt unlink <ID>` removes a wrong link; `jt untag` drops the current folder's ticket and leaves a link remapped elsewhere alone.
- Marker lines remain an optional explicit override and are not required: a line starting with `jr`, `jt`, `task` or `bug`, then a Jira key or browse URL. Claude Code and Codex hooks act on them automatically; the Pi extension only records sessions, so pi runs `jt <ID>` itself.

- To name or rename the task, run `jt rename "<short title>"`; never edit titles in the files by hand. If it says the card was NOT renamed, tell the user that: do not report the rename as done.

## Investigating a bug
- Before forming hypotheses, and again whenever a new error line or symptom turns up, run `playbook find "<error lines or symptom>"` (or `playbook find --file <log>`). It prints up to 3 playbooks (score, file, symptom) from past bugs.
- A playbook gives hypotheses, not answers: the same symptom can have another cause. Confirm each one against this bug's logs and code. Causes marked unconfirmed weigh less.
- When stuck, take the next unchecked branch of the playbook instead of waiting for the user. Ask only when the branches are exhausted or a step needs their access or decision.
- Log in notes.md which playbook you used, what each check showed, and any direction the user had to give you.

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

## Finishing
- Only the user decides an item is finished. A merged PR, a closed ticket or passing tests are not enough; do not check or poll them for this.
- When the user says it is finished, bring README.md and progress.md up to date, then run `jt done "<root cause and fix in one sentence>"`. If they take it back into work: `jt reopen "<reason>"`.
- Then do the retrospective in the same session: run `playbook retro <ID>` and follow what it prints. Playbooks live in `~/Documents/playbooks/`, one file per symptom.
- If the user asks for a retrospective of past items, `playbook retro` lists the finished ones without one; take them one at a time.
- These commands own the `DONE <date>` / `REOPENED <date>` line under the README heading: keep it when rewriting README.md, never write it by hand.

## Keeping it current
- Update progress.md at each milestone, before handing off, before ending a session, and before context compaction.
- Put findings and decisions in README.md when they are made, not at the end.
- One writer: when orchestrating subagents, the orchestrator writes the folder; subagents report back.
- Keep entries short: facts, file:line, commands, results. No transcripts.
<!-- workenv:work-item-protocol v6 END -->
