# RUNBOOK

For the agent running the installer on the Mac. All steps are idempotent; a re-run on a
configured machine changes nothing and creates no new backups.

## Running

1. `./install.sh --dry-run` and review the output.
2. `./install.sh --yes` (add `--only cmux` to run one module).
3. Run it a second time: expect only `[skip]` lines (and the PATH warning, if any).

User settings (nothing machine- or employer-specific is hardcoded): on first run the installer prompts for
`REPO_DIR` (main git repo path) and `TICKET_PREFIX` (Jira key prefix, letters/digits, e.g. `ABC` for `ABC-1234`; keys with
this prefix are the "bug" keys). Answers are saved to `~/.config/workenv/config.env` (override with `WORKENV_CONFIG`).
Export either variable to skip its prompt. With `--yes` and no value the run fails naming the variable to export.

Modules live in `modules/NN-name.sh`. Backups: `~/.workenv-backups/<timestamp>/<original absolute path>`
(created only when a file is actually changed, once per file per run).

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

One cmux workspace = one ticket. Each ticket has a work-item folder (`~/Documents/tasks/<ID>/`, or
`~/Documents/bugs/<ID>/` for keys starting with `TICKET_PREFIX`) with README.md, progress.md, notes.md, manifest.md and
`artifacts/`, kept current by agents so a fresh agent can resume from it. Commands: `jt <ID> [title]` (tag the workspace,
create/bind the folder; `jt new <words>` before a ticket exists; a workspace keeps its first folder for life, so on a bound workspace `jt <slug>`/`jt new` only rename the card), `tasks` (list), `tasks <ID>`, `tasks attach <ID>`.

Toggles (environment variables):

| Variable | Effect |
|---|---|
| `WORKENV_SKIP_AGENT_DOCS=1` | do not install the protocol block into the agent instruction files |
| `WORKENV_SKIP_HOOKS=1` | do not register the Claude Code / Codex hooks |
| `WORKENV_SKIP_CMUX_LAYOUT=1` | do not add the "Task workspace" command to `cmux.json` |
| `WORKENV_SKIP_MICRO=1` | do not install/configure micro |

What it does:
1. `brew install jq micro` (skipped if present).
2. `~/.config/micro/settings.json`: jq-merged to contain `"autosave": 5` and `"saveundo": true` (other keys kept; written only
   if changed). `~/.config/micro/backups` is created.
3. `bin/jt` and `bin/tasks` symlinked into `~/.local/bin`; `~/Documents/tasks` created (`~/Documents/bugs` only if missing).
4. The protocol block (`templates/agents/work-item-protocol.md`, `{{TICKET_PREFIX}}` substituted) is installed into
   `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md` and `~/.pi/agent/AGENTS.md`. An existing block between
   `<!-- workenv:work-item-protocol vN BEGIN -->` and `END -->` (any version) is replaced in place; otherwise it is appended
   after a blank line. Files are created if missing, backed up before change, untouched if the content is identical.
   To change the protocol, edit the repo template and bump `vN`; re-run.
5. cmux "Task workspace" command in `~/.config/cmux/cmux.json` (`commands` array, entry replaced by name so re-runs do not
   duplicate): top-left shell, top-right `micro <work item>/notes.md`, bottom agent pane focused, cwd = `REPO_DIR`. The notes
   pane waits until `jt <ID>` has bound the workspace, then opens that item's notes.md. Then `cmux reload-config` (non-fatal).
   Schema follows https://cmux.com/docs/custom-commands (names/structure confirmed from the docs text; not run on a Mac yet).
6. `hooks/register.sh` is sourced and `register_claude_hooks` / `register_codex_hooks` are called (skipped with a warning if
   the file is missing). Codex only runs hooks you have trusted: start `codex` and review them once via `/hooks`.

### Checks

- `jt TEST-1` in a cmux workspace: workspace renamed/coloured, folder created, path printed last; `tasks` lists it; `tasks TEST-1`.
- Tagging is explicit only: a prompt line starting with `jt`, `task` or `bug` (any case, optional `:`) plus a ticket key tags the workspace. A bare mention (`see ABC-1`, `check bug ABC-1`) must not. `jt untag` clears it (the `clear-status jira` cmux call is unverified).
- Late ticket: in a cmux workspace run `jt new demo`, then `jt TEST-1`: the card is renamed `TEST-1 demo`, the folder is unchanged
  (same path printed), and `~/Documents/tasks/TEST-1` (or `bugs/TEST-1`) is a symlink to it; `tasks TEST-1` shows that folder.
- `micro` edit a file, wait ~5 s: autosave happens; files appear in `~/.config/micro/backups` while editing, and undo history
  survives reopening (`saveundo`).
- `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`, `~/.pi/agent/AGENTS.md` each contain exactly one protocol block, with your prefix.
- Re-run `./install.sh --yes --only task-workspace`: all `[skip]`, no new backup directory.

### Manual checks on the Mac (unconfirmed)

- The "Task workspace" command shows up in cmux (command palette / "+" menu) with the right layout, focus on the agent pane,
  and the notes pane opening `notes.md` after `jt <ID>`. If cmux rejects the JSON, compare with
  https://cmux.com/docs/custom-commands and adjust `TW_FILTER` in the module.
- `CMUX_WORKSPACE_ID` is the env var name `lib/workitem.sh` and the notes pane use to key the workspace; confirm it exists in
  cmux terminals (`env | grep CMUX`).
- `jt` cmux calls (rename / colour / status) use guessed subcommand names; it warns once if they fail.
- Hooks: start a Claude Code session in a ticket workspace and confirm the manifest gains a session line.

### Rollback

- Restore changed files from `~/.workenv-backups/<timestamp>/<original path>`; delete files that did not exist before.
- `rm ~/.local/bin/jt ~/.local/bin/tasks`. Work-item folders are your data: leave or delete by hand.
- Remove the block between the `workenv:work-item-protocol` markers in the three agent files; remove the "Task workspace"
  entry from `cmux.json` (`cmux reload-config`); remove hook entries via the backups of the Claude/Codex hook configs.
- Packages (only if wanted): `brew uninstall micro jq`.
