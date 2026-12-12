# AGENTS.md: instructions for the agent running the install

## Purpose
Install this macOS workstation setup by running `install.sh`, verify it, and report. See `README.md` and `RUNBOOK.md` for detail.
Nobody may be watching: follow this file exactly.

## Hard rules
- Never run `sudo`. Never install Homebrew. If `brew` is missing, stop and ask the human.
- Never `git commit` or push in this repo.
- Never edit files outside what `install.sh` does. Do not edit this repo's code to make a run pass.
- Never delete anything under `~/.workenv-backups/`.
- Do not invent values for `REPO_DIR` or `TICKET_PREFIX`. Ask the human, or read `~/.config/workenv/config.env`. (`PI_MODEL_ID` is optional; see below.)
- `REPO_DIR` is the human's main work git repository (used for worktrees/task workspaces), not this workplace_setup clone.
- If a brew install, network call or write to `$HOME` is denied by the sandbox, stop and report it to the human. Do not work around it.
- Keep the clone where it is: hooks, `~/.local/bin` symlinks and the pi extension point into it. Do not move it or run it from a temp dir.
- `--only`/`--skip` accept only: `cmux`, `task-workspace`, `shell-agent`, `shell-history`.

## Preflight
```sh
uname -s                          # must be Darwin
command -v brew git               # brew missing: stop and ask
xcode-select -p                   # Xcode CLT present
command -v node npm pi claude codex   # missing ones are prerequisites, not installed here (missing pi only warns)
cat ~/.config/workenv/config.env  # REPO_DIR, TICKET_PREFIX (PI_MODEL_ID optional)
pwd                               # stable path, not a temp dir
```
If `REPO_DIR` or `TICKET_PREFIX` is neither saved nor given by the human, ask. Then export them:
`export REPO_DIR=... TICKET_PREFIX=...` (`--yes` fails without them). Exported values are not saved to `config.env`; re-export them for every later run.

`PI_MODEL_ID` (LM Studio model for the shell agent) is optional. If the human did not give one and `config.env` has none, decide before running install:
1. `lms ps` and `lms ls` (or `curl -s http://127.0.0.1:1234/api/v0/models`). If an LLM is loaded, use it.
2. Otherwise choose the most suitable downloaded LLM (not embeddings) for a local coding/shell agent: tool-use support, instruct/coder tuned, the largest that leaves RAM headroom (check `sysctl hw.memsize`). Load it with `lms load <id>`.
3. `export PI_MODEL_ID=<id>`, and state the choice and the reason in the final report.
4. No LM Studio or no models: proceed without it and list loading a model plus `./install.sh --yes --only shell-agent` as a manual step. The installer only warns.
(Without an export, the installer applies the same idea itself: config.env, then the loaded model, then a heuristic pick; `WORKENV_LMS_AUTOLOAD=0` stops it from loading.)

## Run
```sh
./install.sh --dry-run --yes      # review the output first; it does not stop on missing Homebrew (only the real run does), so the `command -v brew` preflight check is mandatory. A clean dry-run does not prove brew is present.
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
If the config values were passed as exported env vars, `~/.config/workenv/config.env` is not written, so smoke's config.env `WARN`(s) are expected: note them in the report as expected, not as problems.
If `bash tests/test-workitem.sh` runs longer than 5 minutes, stop it and report that. Do not skip it silently.

## Known manual steps (hand to the human)
- Codex: start `codex` and trust the hooks via `/hooks`.
- `atuin login` only if sync is wanted (the installer leaves sync off).
- Open a new terminal (or `source ~/.zshrc`) and make sure `~/.local/bin` is on PATH.
- Launch the cmux app once (GUI first run).
- Make sure the chosen model is loaded in LM Studio and its server is started (`bash tests/smoke.sh --live` checks reachability and the model). If no model was found, load one and re-run `./install.sh --yes --only shell-agent`.
- Unconfirmed on a real Mac: `brew install --cask cmux` (if it fails set `WORKENV_CMUX_TAP=manaflow-ai/cmux`) and `cmux hooks setup`.

## Failure protocol
On a module failure: capture the last ~30 lines of output, do not hack around it (no manual edits, no skipping verification),
stop, and report. Retrying the single module with `--only` once is fine.

## Final report format
1. Per-module status: cmux, task-workspace, shell-agent, shell-history (ok / failed / skipped, one line each).
2. Smoke results: pass/fail/warn counts before and after the idempotency re-run, plus every FAIL and WARN line.
3. Manual steps remaining for the human (from the list above).
