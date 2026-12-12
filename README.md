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
