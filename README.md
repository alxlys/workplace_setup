# workplace_setup

Setup and config for my Mac laptop's cmux agentic dev tooling.

Universal, idempotent, agent-run installer for a macOS (Apple Silicon) workstation.

```sh
./install.sh --dry-run          # show what would happen
./install.sh --yes              # run all modules
./install.sh --only cmux        # one module (name without the NN- prefix)
./install.sh --skip cmux
```

Layout: `install.sh` (runner), `lib/common.sh` (helpers), `modules/NN-name.sh`
(one per section), `config/` (shipped fragments), `bin/` (helpers linked into
`~/.local/bin`, e.g. `wt`). Config files are backed up to `~/.workenv-backups/`
before any change. See `RUNBOOK.md` for checks, toggles and rollback.

Section 2 (`modules/20-task-workspace.sh`) adds a cmux "Task workspace" command (shell, `micro` notes editor, agent pane),
agent hooks, and per-ticket work items. `jt <ID> [title]` binds the current cmux workspace to a ticket and creates its folder;
`tasks` lists items, `tasks <ID>` shows one with resume commands. Folders live in `~/Documents/tasks/<ID>/` (bugs with your
ticket prefix in `~/Documents/bugs/<ID>/`) and hold `README.md`, `progress.md`, `notes.md`, `manifest.md` and `artifacts/`;
agents are told how to keep them current via a protocol block installed into `~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`
and `~/.pi/agent/AGENTS.md`.
