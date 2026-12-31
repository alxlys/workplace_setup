# RUNBOOK

For the agent running the installer on the Mac. All steps are idempotent; a re-run on a
configured machine changes nothing and creates no new backups.

## Running

Agent doing the install: follow `AGENTS.md` (hard rules, preflight, verification, final report).

1. `./install.sh --dry-run --yes` and review the output.
2. `./install.sh --yes` (add `--only cmux` to run one module; valid names: `cmux`, `task-workspace`, `shell-agent`, `shell-history`; unknown names are rejected).
3. Run it a second time: expect no `wrote`/`linked`/`installing`/`backed up` lines and no new backup dir (module headers, `jq on PATH` and the recurring Codex-trust, cmux.json-schema and PATH warnings still print).
4. `bash tests/smoke.sh` (see "Tests and smoke test" below).

Homebrew is a prerequisite and is never installed by this repo (it needs sudo): `install.sh` stops early if `brew` is missing
(not in dry-run). Also not installed here: Xcode CLT, git, node/npm, pi, claude, codex, LM Studio (a missing pi only warns).

Required settings (nothing machine- or employer-specific is hardcoded): on first run the installer prompts for
`REPO_DIR` (main git repo path) and `TICKET_PREFIX` (letters and digits at the start of a Jira key, such as `ABC`
for `ABCPLAT-1234`). Matching keys are treated as bugs. Answers are saved to
`~/.config/workenv/config.env` (override with `WORKENV_CONFIG`). Export a variable to skip its prompt. With `--yes` and no
value (exported or saved) the run fails naming the variable to export. `PI_MODEL_ID` (module 30) is optional and never prompts or fails (see section 3):

```sh
export REPO_DIR=<path-to-main-repo> TICKET_PREFIX=<PREFIX>    # optionally also PI_MODEL_ID=<lms-model-id>
./install.sh --yes
```

Stable repo path: hooks, the `~/.local/bin` symlinks and the pi extension point into this clone. Keep it where it is after
installing; if you move it, re-run `./install.sh --yes` from the new location. `install.sh` warns when the repo is in a temp dir.

Modules live in `modules/NN-name.sh`. Backups: `~/.workenv-backups/<timestamp>/<original absolute path>`
(created only when a file is actually changed, once per file per run).

### Environment variables

| Variable | Used by | Meaning |
|---|---|---|
| `REPO_DIR`, `TICKET_PREFIX` | install.sh, 20 | required settings above |
| `PI_MODEL_ID` | 30 | optional LM Studio model id; if unset: config.env, loaded model, auto-pick (section 3) |
| `WORKENV_LMS_AUTOLOAD` | 30 | `0` = do not `lms load` an auto-picked model (default `1`) |
| `WORKENV_CONFIG` | all | config file (default `~/.config/workenv/config.env`) |
| `WORKENV_BACKUP_ROOT` | all | backup root (default `~/.workenv-backups`) |
| `WORKENV_ROOT` | modules | repo root; set by `install.sh` |
| `WORKENV_ZSHRC` | 30, 40 | zshrc to edit instead of `~/.zshrc` |
| `WORKENV_LMSTUDIO_URL` | 30 | LM Studio base URL (default `http://127.0.0.1:1234/v1`) |
| `WORKENV_INSTALL_ZED`, `WORKENV_INSTALL_SMERGE`, `WORKENV_INSTALL_GLOW` | 10, 30 | install optional casks/formulae |
| `WORKENV_SKIP_*` and other toggles | per module | see each section below |

## Section 1: cmux (`modules/10-cmux.sh`)

Toggles (environment variables):

| Variable | Effect |
|---|---|
| `WORKENV_SKIP_CMUX_INSTALL=1` | never install cmux; cmux-dependent steps skip with a warning |
| `WORKENV_CMUX_CASK` (default `cmux`), `WORKENV_CMUX_TAP` (default empty) | install method when cmux is missing |
| `WORKENV_DELTA_SIDE_BY_SIDE=1` | add `--side-by-side` to delta |
| `WORKENV_LAZYGIT_EDITOR=zed\|idea` | editor for `e` in lazygit (unset by default) |
| `WORKENV_INSTALL_ZED=1`, `WORKENV_INSTALL_SMERGE=1` | install Zed / Sublime Merge casks (off by default) |

What it does:
1. cmux: skipped if `cmux` is on PATH, `/Applications/cmux.app` exists, or `brew list --cask cmux` succeeds. Otherwise
   `brew install --cask cmux` (optionally after `brew tap $WORKENV_CMUX_TAP`).
   **TODO: unconfirmed on a real machine.** Homebrew lists a `cmux` cask (formulae.brew.sh/cask/cmux) and the
   manaflow-ai README documents a tap (`manaflow-ai/cmux`); if the plain cask fails, set `WORKENV_CMUX_TAP=manaflow-ai/cmux`.
2. `cmux hooks setup` (Claude Code + Codex). Assumption: `cmux hooks --help` mentions `status`; if so `cmux hooks status` is
   used and a non-empty output without "not installed/missing/none" counts as already set up. Otherwise setup is simply
   re-run (assumed safe to repeat). If the app is installed but the CLI is not on PATH, use the command palette
   "Shell Command: Install 'cmux' in PATH", then re-run.
3. `bin/wt` is symlinked to `~/.local/bin/wt` (ensure that directory is on PATH).
4. `brew install lazygit git-delta` (skipped if present).
5. lazygit config at `~/Library/Application Support/lazygit/config.yml` (or `$LG_CONFIG_FILE` first entry, or
   `$XDG_CONFIG_HOME/lazygit/config.yml`). Pager: `delta --dark --paging=never --line-numbers`, colorArg always.
   Format chosen from `lazygit --version`: `git.pagers` list for >= 0.57.0 (per the lazygit 0.57.0 Custom_Pagers docs),
   legacy `git.paging` for older. The exact cut-over release is not confirmed in official notes (multiple pagers landed around
   0.56-0.58); newer lazygit migrates old `paging` configs. Existing config: skipped if it already has `paging`/`pagers`;
   otherwise backed up and the block appended; if a `git:` key already exists, a warning with the snippet is printed
   (or `yq` is used to merge if installed; the yq path is untested). Same logic for `os:` when an editor is requested.
   Editor: `zed` uses `os.editPreset: zed`; `idea` has no preset so `os.edit`/`editAtLine` use the `idea` launcher.

`wt` usage: `wt <TICKET> [base]` creates/reuses `<repo-parent>/<repo>-worktrees/<TICKET>` on branch `<TICKET>` (base defaults
to origin/HEAD, else main/master, else current) and prints the path; `wt ls`; `wt rm <TICKET> [--branch]` (branch deleted
with `git branch -d`). Override the location with `WT_ROOT`.

### Checks

- `cmux --version` works.
- Hooks present: `cmux hooks status` (if available), or confirm Claude Code/Codex sessions resume after restarting cmux.
- `wt TEST-1` in a real repo; open a split in that path, run `lazygit`; confirm the diff view is delta-highlighted with line
  numbers (open a Java file diff and check syntax colours).
- Press `e` on a file in lazygit: your editor opens (only if `WORKENV_LAZYGIT_EDITOR` is set).
- Re-run `./install.sh --yes`: all `[skip]`, no new directory in `~/.workenv-backups/`.

### Manual check: Codex forks (not automated)

In cmux, start Codex in a tab, fork the session, and confirm the fork opens as a separate split (as Claude Code
teammates do). Record the result here. Also test Claude Code teammates opening as their own splits.

### Editor decision (manual)

Test Zed's Java extension (jdtls) on one real worktree: go-to-definition, find references, Maven/Gradle import time. If good,
`WORKENV_LAZYGIT_EDITOR=zed ./install.sh --only cmux` (add `WORKENV_INSTALL_ZED=1` if not installed); otherwise use `idea`.

### Rollback

- Config files: copy from `~/.workenv-backups/<timestamp>/<original path>` back to the original path (the backup is the
  pre-change copy). If the file did not exist before, there is no backup: delete it.
- `rm ~/.local/bin/wt`.
- Packages (only if wanted): `brew uninstall lazygit git-delta`; `brew uninstall --cask cmux zed sublime-merge`.
- cmux hooks: see `cmux hooks --help` for an uninstall/remove subcommand.

## Section 2: task workspace (`modules/20-task-workspace.sh`)

One cmux workspace = one ticket. Each ticket has a work-item folder (new ones are
`~/Documents/tasks/<yyyy-mm-dd>-<slug>/`; existing `tasks/<ID>` and `bugs/<ID>` folders are kept and found automatically) with README.md, progress.md, notes.md, manifest.md and
`artifacts/`, kept current by agents so a fresh agent can resume from it. Commands: `jt <ID> [title]` (tag the workspace,
create/bind the folder; `jt new <words>` before a ticket exists; a workspace keeps its first folder for life, so on a bound workspace `jt <slug>`/`jt new` only rename the card), `tasks` (list), `tasks <ID>`, `tasks attach <ID>`, `jt done [summary]` / `jt reopen [reason]` (or `tasks done|reopen <ID>`).
The ticket-to-folder map is a SQLite db (`~/.local/state/workenv/workitems.db`, override `WORKITEM_DB`; needs `sqlite3`, which macOS ships; without it everything still works from the folders, with a warning). `jt resolve|link|remap|unlink|history <ID>` read and edit it; none of them moves files. Run `jt reindex --dry-run`, then `jt reindex`, once to adopt folders that predate the map.
If `jt <ID>` names a ticket already linked to another folder, the workspace is bound to that folder instead.
Ticket hints: the prompt hook never links a bare mention. It lists ticket-shaped ids as candidates for the agent, which runs `jt <ID>` when the subject is clear (`utf-8`, `sha-256`, `pr-…` and similar are ignored; `WORKITEM_HINT_IDS=0` turns hints off). Without a marker line, a new workspace's folder/card is titled from the prompt's first line (~40 chars) instead of `task NNNNNN`. `jt rename "<title>"` retitles the current item and card (`<ID> <title>` when linked) without moving the folder.
Card renames: the title in manifest.md is the source; `jt sync` puts it on the card if cmux does not have it yet. The prompt and Stop hooks run it, so a rename that failed in the agent's sandbox (Codex may block the cmux socket) lands when the turn ends. `jt rename` exits 1 and prints cmux's error when the card was not renamed.
Reopening: `tasks open <ID>` switches to the item's workspace if it is still open, else opens a new Task workspace on the same folder and resumes the last recorded agent session (`--no-resume` to skip). Without an ID it shows a picker; cmux's + menu has it as "Reopen task". cmux itself can also undo a recent close: Cmd+Shift+T (last closed), Cmd+Shift+O (previous app session).
Learning: after `jt done` the agent runs `playbook retro <ID>` in the same session and records symptom, signatures, first checks, causes and dead ends in `~/Documents/playbooks/<symptom>.md` (private, not in this repo). The prompt hook and `playbook find` match new bugs against them by literal signatures and symptom words, no model involved. `jt reopen` marks that item's cause unconfirmed. `playbook retro` lists finished items without a lesson. Nothing runs on a schedule.
Ticket cards are titled `<ID> <Jira summary>`, fetched using the Python Jira API script specified by `WORKENV_JIRA_API` (also needs `JIRA_TOKEN`; falls back to the bare id).

Toggles (environment variables):

| Variable | Effect |
|---|---|
| `WORKENV_SKIP_AGENT_DOCS=1` | do not install the protocol block into the agent instruction files |
| `WORKENV_SKIP_HOOKS=1` | do not register the Claude Code / Codex hooks |
| `WORKENV_SKIP_CMUX_LAYOUT=1` | do not add the "Task workspace" command to `cmux.json` |
| `WORKENV_SKIP_MICRO=1` | do not install/configure micro |

What it does:
1. `brew install jq micro` (skipped if present).
2. The installer checks that jq is on PATH (`command -v jq`). If not, it prints a loud warning: session tracking and ticket
   tagging hooks will not work until `brew install jq` is run (the hooks themselves print one line and exit 0 without jq).
3. `~/.config/micro/settings.json`: jq-merged to contain `"autosave": 5` and `"saveundo": true` (other keys kept; written only
   if changed). `~/.config/micro/backups` is created.
4. `bin/jt`, `bin/tasks` and `bin/playbook` symlinked into `~/.local/bin`; `~/Documents/tasks` and `~/Documents/playbooks` created (`~/Documents/bugs` only if missing).
5. The protocol block (`templates/agents/work-item-protocol.md`, `{{TICKET_PREFIX}}` substituted) is installed into
   `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md` and `~/.pi/agent/AGENTS.md`. An existing block between
   `<!-- workenv:work-item-protocol vN BEGIN -->` and `END -->` (any version) is replaced in place; otherwise it is appended
   after a blank line. Files are created if missing, backed up before change, untouched if the content is identical.
   To change the protocol, edit the repo template and bump `vN`; re-run.
6. cmux "Task workspace" command in `~/.config/cmux/cmux.json` (`commands` array, entry replaced by name so re-runs do not
   duplicate): top-left shell, top-right `micro <work item>/notes.md`, bottom agent pane focused, cwd = `REPO_DIR`. Each pane
   first creates or reads the workspace's folder (`jt new`) and exports `WORKITEM_DIR`; the notes pane then opens its notes.md. Then `cmux reload-config` (non-fatal).
   Schema follows https://cmux.com/docs/custom-commands (names/structure confirmed from the docs text; not run on a Mac yet).
7. `hooks/register.sh` is sourced and `register_claude_hooks` / `register_codex_hooks` are called (skipped with a warning if
   the file is missing). Codex only runs hooks you have trusted: start `codex` and review them once via `/hooks`.
   To bind a fresh workspace directly to a Jira item, start the first prompt with a marker line such as
   `jr https://jira.example.com/browse/ABCPLAT-1234`. The `jr`, `jt`, `task`, and `bug` markers accept a key or
   a Jira browse URL. Tagging a workspace that already has a folder keeps the original folder and its notes file.
8. `sessions.md` in every work-item folder (created by `workitem_ensure` and, for old bug folders, on the first recorded
   session; never restructures anything else): header line + append-only table
   `| started | agent | session id | transcript | resume | cwd |`, one row per distinct (agent, session id), so repeat
   SessionStart events (resume/clear/compact) add nothing. The Claude and Codex SessionStart hooks write it through the single
   shared function `workitem_record_session` (`lib/workitem.sh`), which still writes the `- session ...` lines in manifest.md;
   `tasks` keeps reading manifest.md, so it needs no change and old folders keep working. Agents are told (protocol block and
   the README template) to open `sessions.md` and grep the transcripts newest first when context is missing.
9. Pi: `extensions/pi/workenv-sessions.ts` is symlinked to `~/.pi/agent/extensions/workenv-sessions.ts` (skipped with
   `WORKENV_SKIP_HOOKS=1`). On `session_start` it calls `bin/wi-record-session` (symlinked into `~/.local/bin`, which must be
   on pi's PATH) with the session id, `ctx.sessionManager.getSessionFile()` and `ctx.cwd`; the helper resolves the folder like
   the other hooks and records `pi --session <transcript path>` as the resume command. Ephemeral sessions (no file) are skipped.
   Verified against the installed `@earendil-works/pi-coding-agent` 0.74.2 docs (`session_start`, `getSessionFile`,
   `getSessionId`, `pi.exec`, `--session <path|id>`, `~/.pi/agent/extensions/*.ts`). Not run inside pi on the Mac yet: **unverified on the Mac**.

### Checks

- `command -v jq` succeeds after install (if not, run `brew install jq`; the session hooks need it).
- `jt TEST-1` in a cmux workspace: workspace renamed/coloured, folder created, path printed last; `tasks` lists it; `tasks TEST-1`.
- The hook tags only on a marker: a prompt line starting with `jr`, `jt`, `task` or `bug` (any case, optional `:`) plus a ticket key or Jira browse URL. A bare mention (`see ABC-1`, `check bug ABC-1`) only adds a "Candidate ticket ids" hint. `jt untag` clears it (the `clear-status jira` cmux call is unverified).
- `tasks done TEST-1 trying it`: README.md gets `DONE <date>: trying it` under its heading, `tasks` shows `done`; `tasks reopen TEST-1` reverts it to `REOPENED <date>`.
- Late ticket: in a cmux workspace run `jt new demo`, then `jt TEST-1`: the card is renamed `TEST-1 demo`, the folder is unchanged
  (same path printed) and no symlink is created; `jt resolve TEST-1` and `tasks TEST-1` show that folder.
- `micro` edit a file, wait ~5 s: autosave happens; files appear in `~/.config/micro/backups` while editing, and undo history
  survives reopening (`saveundo`).
- `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`, `~/.pi/agent/AGENTS.md` each contain exactly one protocol block, with your prefix.
- Re-run `./install.sh --yes --only task-workspace`: all `[skip]`, no new backup directory.

### Manual checks on the Mac (unconfirmed)

- The "Task workspace" command shows up in cmux (command palette / "+" menu) with the right layout, focus on the agent pane,
  and the notes pane opening `notes.md`. If cmux rejects the JSON, compare with
  https://cmux.com/docs/custom-commands and adjust `TW_FILTER` in the module.
- `CMUX_WORKSPACE_ID` is the env var name `lib/workitem.sh` and the notes pane use to key the workspace; confirm it exists in
  cmux terminals (`env | grep CMUX`).
- `jt` cmux calls (rename / colour / status) and `tasks open` (`new-workspace --name --cwd --layout --focus`) follow the cmux CLI source; not run on a Mac yet.
- Rename from inside each agent: ask it to run `jt rename "card test"`; the card changes at once or, if the sandbox blocks cmux, when the turn ends.
- `tasks open <ID>` after closing a workspace: layout, notes and resumed session are back; run again: it only switches. "Reopen task" in the + menu: the picker closes itself.
- Codex: the new Stop hook needs trusting once via `/hooks`.
- Hooks: start a Claude Code session in a ticket workspace and confirm the manifest gains a session line.
- sessions.md: start Claude Code, Codex and pi once each in a ticket workspace; `sessions.md` gets exactly one row per agent
  (transcript path exists, resume command works). Restart/`/clear`/resume the same Claude session: no duplicate row. For pi
  (unverified on the Mac): confirm the extension loads (no error at startup, `/reload` ok), that a symlinked extension file is
  picked up (else copy it), that `wi-record-session` is on the PATH pi sees, and that `pi --session <path>` reopens it. A new
  pi session records its row at startup, even before the first prompt; confirm the file path is final by then.

### Rollback

- Restore changed files from `~/.workenv-backups/<timestamp>/<original path>`; delete files that did not exist before.
- `rm ~/.local/bin/jt ~/.local/bin/tasks ~/.local/bin/playbook ~/.local/bin/wi-record-session ~/.pi/agent/extensions/workenv-sessions.ts`. Work-item folders are your data: leave or delete by hand.
- Remove the block between the `workenv:work-item-protocol` markers in the three agent files; remove the "Task workspace"
  entry from `cmux.json` (`cmux reload-config`); remove hook entries via the backups of the Claude/Codex hook configs.
- Packages (only if wanted): `brew uninstall micro jq`.

## Section 3: shell agent, pi + LM Studio (`modules/30-shell-agent.sh`)

Adds a marked block (`# workenv:shell-agent v1 BEGIN/END`, source `templates/shell-agent/agent.zsh`) to `~/.zshrc` and an
`lmstudio` provider to `~/.pi/agent/models.json`. Terminal context only goes to the local LM Studio server.

- `PI_MODEL_ID` is optional and never prompts or fails. Resolution order: (a) exported; (b) saved in `~/.config/workenv/config.env`; (c) the LLM loaded in LM Studio (`GET <base>/api/v0/models`, base = `WORKENV_LMSTUDIO_URL` minus `/v1`, curl 3s timeout; fallback `lms ps --json`; several loaded: prefer `tool_use`); (d) else the best downloaded LLM (embeddings excluded; ranked: `tool_use`, id matching `coder|instruct`, then sorted), loaded with `lms load <id>` unless `WORKENV_LMS_AUTOLOAD=0` (a failed load only warns). Sources (c)/(d) are saved to `config.env` so re-runs are stable. The result is logged as `PI_MODEL_ID=<id> (source: exported|config|loaded|auto-picked)`. In `--dry-run` nothing is loaded or saved. If nothing is found the module warns and skips the model entry in `models.json` (the provider and zsh block are still installed); load a model and re-run `./install.sh --yes --only shell-agent`, or export `PI_MODEL_ID`. The id is baked into the block as the default `AGENT_MODEL`; when it is empty the block falls back at runtime to the first model of the `lmstudio` provider in `models.json` (needs jq), else pi's own default.
- `models.json` is merged with jq (backed up first): only `providers.lmstudio` (`baseUrl` `http://127.0.0.1:1234/v1`, override `WORKENV_LMSTUDIO_URL`; `api` `openai-completions`; `apiKey` `lm-studio`) is set and the model id added if missing. Other providers/models are untouched. Invalid JSON is left alone with a warning.
- The `~/.zshrc` block is replaced in place on re-run. First install inserts it ABOVE a `source ...zsh-autosuggestions...` line if one exists (and also above module 40's `# >>> workplace_setup: shell-history >>>` marker if present), else appends. **Section 4 (autosuggestions) must add its source line AFTER this block** (the widget wrapper must exist before autosuggestions wraps `accept-line`).
- `WORKENV_INSTALL_GLOW=1` installs glow; if glow is on PATH answers are piped through `glow -`, else printed plain. pi itself is not installed by the module (warns; `npm install -g @earendil-works/pi-coding-agent`).
- Commands: `/agent <prompt>` (one-shot answer in the terminal, normal pi session so `pi -c` reopens it), `/agent` (pi UI), `/fix [prompt]` (suggestion placed on the prompt with `print -z`, never run), `ask <q>` (no terminal context).
  Context = last command, exit code (preexec/precmd hooks), last `AGENT_LINES` (default 80) pane lines via `cmux capture-pane --scrollback --lines N`; skipped silently outside cmux.
- One-shot mode is read-only (`--tools read,grep,find,ls`). `AGENT_TOOLS=read,bash,edit,write` enables more; pi does not ask before running bash.
- Dispatch: `/agent` and `/fix` are handled by a ZLE `accept-line` wrapper that rewrites the buffer to `_pi_agent '<rest>'` / `_pi_fix '<rest>'` (rest single-quoted). Reason: zsh does not reliably resolve function names containing `/`. History therefore records the `_pi_agent '...'` form.
- Open: bare `/agent` with terminal context preloaded. Opt-in via `AGENT_UI_CONTEXT=1` (passes the context as pi's initial message; pi may answer it immediately). Not the default until confirmed.

### Checks

- `source ~/.zshrc`; `grep -c 'workenv:shell-agent v1 BEGIN' ~/.zshrc` is 1; `python3 -m json.tool ~/.pi/agent/models.json` is valid and has `providers.lmstudio`.
- `cmux capture-pane --scrollback --lines 20` by hand: prints the last 20 lines of the pane.
- LM Studio server running with the model loaded; `/agent hi` prints an answer; `pi -c` reopens it in the full UI.
- `ls /nonexistent` then `/fix`: a corrected command appears on the prompt, not executed. `/fix list files by size` also works. `/agent what failed?` after a failure mentions the exit code.
- `/agent` alone opens pi. `/agent it's a "test"?` (quotes, `?`) does not produce a zsh parse error.
- `AGENT_TOOLS=read,bash,edit,write /agent ...` allows bash; default run must refuse to write. `AGENT_LINES=10` shrinks the context. Outside cmux (or with cmux off PATH) `/agent hi` still works.
- Re-run `./install.sh --yes --only shell-agent`: all `[skip]`, no new backup directory.

### Still to confirm on the Mac

- pi flags: `-p`, `-c`, `--provider`, `--model` (some builds want `--model lmstudio/<id>`), `--tools`; that `-p` writes a resumable session (not ephemeral).
- `models.json` schema (`providers.<name>.baseUrl/api/apiKey/models[].id`, `api: "openai-completions"`) as accepted by the installed pi.
- Exact output of `cmux capture-pane --scrollback --lines N` (flags, and whether it includes the current `/agent` line).
- zsh details not run here (no zsh on the dev box): `${(qq)}` rewrite, `print -z` from inside an accept-line-run function, `precmd` exit-code capture alongside your other precmd hooks.
- `AGENT_UI_CONTEXT=1` behaviour (initial message auto-submits?).

### Rollback

- Restore `~/.zshrc` and `~/.pi/agent/models.json` from `~/.workenv-backups/<timestamp>/<original path>`, or delete the block between the `workenv:shell-agent` markers and the `lmstudio` provider entry. Remove `PI_MODEL_ID` from `~/.config/workenv/config.env` if wanted.

Section 3 addenda:
- Known limitation: a user-defined `precmd()` function runs before `precmd_functions`; if it changes `$?`, the exit code sent as context can be wrong. Prefer `add-zsh-hook precmd` for your own hooks.
- Only a top-level (unindented) `source`/`.` autosuggestions line counts as the insertion point; an indented one (inside an `if`) is ignored and the block is appended instead, so move that line below the block by hand.
- Also to confirm on the Mac: model ids containing `:` or `/` in `--model`, and prompts starting with `-` or `@` (not guarded with `--`).

## Section 4: shell history (`modules/40-shell-history.sh`)

Installs `zsh-autosuggestions` and `atuin` (skipped if present), and keeps one managed block in `~/.zshrc`, delimited by
`# >>> workplace_setup: shell-history >>>` / `# <<< workplace_setup: shell-history <<<`. A re-run replaces the block in place; text
outside it is never touched. The block is appended at the end of the file on first install, so the section 3 (`30-`) "pi" block
precedes autosuggestions. The block sets `ZSH_AUTOSUGGEST_STRATEGY=(history completion)`, sources autosuggestions from the brew
prefix, then runs `atuin init zsh --disable-up-arrow`.
Existing history is imported once with `atuin import auto`; success writes `~/.local/state/workenv/atuin-imported` (a failed
import warns and is retried next run; `WORKENV_SKIP_ATUIN_IMPORT=1` disables it). Atuin sync is left off: no `atuin register/login`,
and no Atuin config file is written.

### Checks on the Mac

- Open a new zsh: typing the start of an earlier command shows a grey inline suggestion; Right arrow accepts it.
- Ctrl-R opens the Atuin fuzzy search UI, with your old history in it.
- Up arrow recalls the previous command like plain zsh history (not the Atuin UI).
- `atuin status` reports not logged in / no sync; `~/.config/atuin/config.toml` has no `sync_address` or `auto_sync = true`.
- `grep -c 'workplace_setup: shell-history >>>' ~/.zshrc` prints `1`, also after `./install.sh --yes --only shell-history` a second time
  (all `[skip]`, no new backup, import skipped).

### Rollback

- Delete the block between the `shell-history` markers in `~/.zshrc` (or restore from `~/.workenv-backups/<timestamp>/`); `rm ~/.local/state/workenv/atuin-imported`.
- Packages (only if wanted): `brew uninstall atuin zsh-autosuggestions`.

## Tests and smoke test

- `bash tests/test-zshrc-block.sh` and `bash tests/test-workitem.sh`: unit-style tests, safe anywhere.
- `bash tests/smoke.sh`: read-only post-install check of commands, symlinks, managed blocks (each exactly once, section 3
  before section 4 in `~/.zshrc`), JSON files, hooks, lazygit pager and `config.env`. Prints `PASS`/`FAIL`/`WARN` per check,
  exits 1 on any FAIL. `--only <module>` / `--skip <module>` mirror `install.sh`; `--live` adds WARN-only checks (LM Studio
  endpoint, `cmux hooks status`, `atuin status`). Safe to re-run.
