# workplace_setup

Setup and config for my Mac laptop's cmux agentic dev tooling.

Universal, idempotent, agent-run installer for a macOS (Apple Silicon) workstation.

## Installing with an agent (Codex, Claude, pi)

**Agent: start with [`AGENTS.md`](AGENTS.md) and follow it top to bottom.** It holds the hard rules,
the preflight checks, the run order, the mandatory verification (`tests/smoke.sh` plus a re-run that should change nothing)
and the format of the final report. Do not run `install.sh` before reading it.

Human, before handing over:
1. Install Homebrew yourself (it needs an admin password): https://brew.sh
2. Clone this repo to a permanent location (not `/tmp`) and `cd` into it.
3. Start the agent in that directory with a prompt such as:
   ```text
   Install this workstation setup. Follow AGENTS.md exactly. Use REPO_DIR=<path>, TICKET_PREFIX=<PREFIX>.
   Pick the LM Studio model yourself (or use PI_MODEL_ID=<lms-model-id> if I give one). Ask me if anything
   else is missing; do not use sudo.
   ```
   Codex must be started with a sandbox/approval mode that allows network access and writes outside the repo
   (brew installs, `~/.local/bin`, `~/.zshrc`, `~/.claude`, `~/.codex`, `~/.pi`, `~/.config`, `~/.workenv-backups`),
   e.g. `codex --sandbox danger-full-access`, or approve those writes when asked.
4. When it reports back, do the manual steps it lists (Codex `/hooks` trust, a new terminal, etc.).

## Manual install

```sh
export REPO_DIR=<path-to-main-repo> TICKET_PREFIX=<PREFIX>   # required for --yes
export PI_MODEL_ID=<lms-model-id>                            # optional; default: the model loaded in LM Studio
./install.sh --dry-run --yes    # show what would happen
./install.sh --yes              # run all modules
./install.sh --only cmux        # one module (name without the NN- prefix)
./install.sh --skip cmux
```

Layout: `install.sh` (runner), `lib/common.sh` (helpers), `modules/NN-name.sh`
(one per section), `bin/` (helpers linked into
`~/.local/bin`, e.g. `wt`). Config files are backed up to `~/.workenv-backups/`
before any change. See `RUNBOOK.md` for checks, toggles and rollback.

| Section | Module | Installs |
|---|---|---|
| 1 | `modules/10-cmux.sh` (`cmux`) | cmux cask, `wt`, lazygit + git-delta with a delta pager config |
| 2 | `modules/20-task-workspace.sh` (`task-workspace`) | jq, micro, `jt`/`tasks`/`wi-record-session`, work-item folders, agent protocol blocks, cmux "Task workspace" command, Claude/Codex hooks, pi extension |
| 3 | `modules/30-shell-agent.sh` (`shell-agent`) | pi `lmstudio` provider, `~/.zshrc` block with `/agent`, `/fix`, `ask` (local LM Studio) |
| 4 | `modules/40-shell-history.sh` (`shell-history`) | zsh-autosuggestions, Atuin, `~/.zshrc` block (after section 3's) |

Required for `--yes` (exported, or saved in `~/.config/workenv/config.env`): `REPO_DIR`, `TICKET_PREFIX`.
Optional: `PI_MODEL_ID`. If unset, module 30 uses the saved value, else the LLM loaded in LM Studio, else picks a downloaded one and loads it (`WORKENV_LMS_AUTOLOAD=0` to skip loading); with no LM Studio it only warns.
Prerequisites not installed here: Homebrew (`install.sh` stops if missing), Xcode CLT, git, node/npm, pi, claude, codex, LM Studio.
Keep the clone at a stable path: hooks, `~/.local/bin` symlinks and the pi extension point into it.

Verify: `bash tests/test-zshrc-block.sh`, `bash tests/test-workitem.sh`, then `bash tests/smoke.sh` (read-only; `--only`/`--skip`/`--live`).
An agent performing the install should follow `AGENTS.md`.

Section 2 (`modules/20-task-workspace.sh`) adds a cmux "Task workspace" command (shell, `micro` notes editor, agent pane),
agent hooks, and per-ticket work items. `jt <ID> [title]` binds the current cmux workspace to a ticket and creates its folder;
`tasks` lists items, `tasks <ID>` shows one with resume commands. New folders are `~/Documents/tasks/<date>-<slug>/`
(existing `~/Documents/bugs/<ID>/` folders keep working; `jt resolve <ID>` prints the folder for a ticket) and hold `README.md`, `progress.md`, `notes.md`, `manifest.md` and `artifacts/`;
`jt done [summary]` marks the item finished and `jt reopen [reason]` takes it back (`tasks done <ID>` / `tasks reopen <ID>` from anywhere);
`tasks open [ID]` (or "Reopen task" in the cmux + menu) brings a closed workspace back with its folder and last agent session;
`playbook` keeps what past bugs taught, one file per symptom in `~/Documents/playbooks/`: written after `jt done`, suggested to agents on similar symptoms;
agents are told how to keep them current via a protocol block installed into `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`
and `~/.pi/agent/AGENTS.md`.
