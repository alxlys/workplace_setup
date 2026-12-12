# AGENTS.md: instructions for the agent running the install

## Purpose
Install this macOS workstation setup by running `install.sh`, verify it, and report. See `README.md` and `RUNBOOK.md` for detail.
Nobody may be watching: follow this file exactly.

## Hard rules
- Never run `sudo`. Never install Homebrew. If `brew` is missing, stop and ask the human.
- Never `git commit` or push in this repo.
- Never edit files outside what `install.sh` does. Do not edit this repo's code to make a run pass.
- Never delete anything under `~/.workenv-backups/`.
- Do not invent values for `REPO_DIR`, `TICKET_PREFIX` or `PI_MODEL_ID`. Ask the human, or read `~/.config/workenv/config.env`.
- Keep the clone where it is: hooks, `~/.local/bin` symlinks and the pi extension point into it. Do not move it or run it from a temp dir.
- `--only`/`--skip` accept only: `cmux`, `task-workspace`, `shell-agent`, `shell-history`.

## Preflight
```sh
uname -s                          # must be Darwin
command -v brew git               # brew missing: stop and ask
xcode-select -p                   # Xcode CLT present
command -v node npm pi claude codex   # missing ones are prerequisites, not installed here (missing pi only warns)
cat ~/.config/workenv/config.env  # REPO_DIR, TICKET_PREFIX, PI_MODEL_ID
pwd                               # stable path, not a temp dir
```
If any of the three config values is neither saved nor given by the human, ask. Then export them:
`export REPO_DIR=... TICKET_PREFIX=... PI_MODEL_ID=...` (`--yes` fails without them). Exported values are not saved to `config.env`; re-export them for every later run.

## Run
```sh
./install.sh --dry-run --yes      # review the output first
./install.sh --yes
./install.sh --yes --only <module>   # retry one module
```

## Verify (mandatory before reporting done)
```sh
bash tests/test-zshrc-block.sh
bash tests/test-workitem.sh
bash tests/smoke.sh
./install.sh --yes                # idempotency: no `wrote`/`linked`/`installing`/`backed up` lines, no new ~/.workenv-backups dir
bash tests/smoke.sh               # again
```
The re-run still prints module headers, `jq on PATH`, and recurring `[warn]` lines (Codex /hooks trust, cmux.json schema, PATH, missing pi); these are normal. `cmux hooks setup` may run again if `cmux hooks status` does not read as done.
Any `FAIL` in smoke is a failure. `WARN` goes into the report.

## Known manual steps (hand to the human)
- Codex: start `codex` and trust the hooks via `/hooks`.
- `atuin login` only if sync is wanted (the installer leaves sync off).
- Open a new terminal (or `source ~/.zshrc`) and make sure `~/.local/bin` is on PATH.
- Launch the cmux app once (GUI first run).
- Load the `PI_MODEL_ID` model in LM Studio and start its server (`bash tests/smoke.sh --live` checks reachability).
- Unconfirmed on a real Mac: `brew install --cask cmux` (if it fails set `WORKENV_CMUX_TAP=manaflow-ai/cmux`) and `cmux hooks setup`.

## Failure protocol
On a module failure: capture the last ~30 lines of output, do not hack around it (no manual edits, no skipping verification),
stop, and report. Retrying the single module with `--only` once is fine.

## Final report format
1. Per-module status: cmux, task-workspace, shell-agent, shell-history (ok / failed / skipped, one line each).
2. Smoke results: pass/fail/warn counts before and after the idempotency re-run, plus every FAIL and WARN line.
3. Manual steps remaining for the human (from the list above).
