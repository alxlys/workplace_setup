#!/usr/bin/env bash
# Section 2: task workspace template (cmux "Task workspace" command, micro notes editor, jt/tasks,
# work-item folders + agent protocol, agent hooks).
# Environment toggles (all optional):
#   WORKENV_SKIP_AGENT_DOCS=1       do not install the work-item protocol into CLAUDE.md/AGENTS.md files
#   WORKENV_SKIP_HOOKS=1            do not register the Claude Code / Codex hooks or install the Pi extension
#   WORKENV_SKIP_CMUX_LAYOUT=1      do not add the "Task workspace" command to cmux.json
#   WORKENV_SKIP_MICRO=1            do not install/configure micro
set -euo pipefail

ROOT="${WORKENV_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

: "${WORKENV_SKIP_AGENT_DOCS:=0}"
: "${WORKENV_SKIP_HOOKS:=0}"
: "${WORKENV_SKIP_CMUX_LAYOUT:=0}"
: "${WORKENV_SKIP_MICRO:=0}"

prompt_config REPO_DIR "Path of your main git repo" "~/code/myrepo"
REPO_DIR="${REPO_DIR/#\~/$HOME}"; export REPO_DIR
prompt_config TICKET_PREFIX "Jira ticket key prefix (bug-style keys get the red ladybug)" "ABC for ABC-1234" '^[A-Za-z][A-Za-z0-9]*$'
TICKET_PREFIX="$(printf '%s' "$TICKET_PREFIX" | tr '[:lower:]' '[:upper:]')"; export TICKET_PREFIX


# ---------------------------------------------------------------- 1. packages
if have brew || is_dry; then
  brew_install jq
  if [ "$WORKENV_SKIP_MICRO" != "1" ]; then brew_install micro; fi
else
  warn "brew not found; skipping installs of jq and micro (install Homebrew, then re-run)"
fi

# Ensure jq is on PATH: the SessionStart and prompt hooks need it. Warn loudly, never abort.
if is_dry; then
  info "dry run: would check that jq is on PATH (command -v jq); the session hooks need it"
elif have jq; then
  ok "jq on PATH: $(command -v jq)"
else
  warn "=============================================================="
  warn "jq is NOT installed: session tracking and ticket tagging hooks will NOT work until it is."
  warn "fix: brew install jq   (no Homebrew? install it from https://brew.sh first, then re-run)"
  warn "=============================================================="
fi

# ---------------------------------------------------------------- 2. micro settings
if [ "$WORKENV_SKIP_MICRO" != "1" ]; then
  MICRO_DIR="$HOME/.config/micro"
  json_merge_file "$MICRO_DIR/settings.json" '. + {autosave: 5, saveundo: true}' || warn "micro settings not updated"
  run mkdir -p "$MICRO_DIR/backups"
else
  skip "micro setup disabled (WORKENV_SKIP_MICRO=1)"
fi

# ---------------------------------------------------------------- 3. jt / tasks
for f in "$ROOT/bin/jt" "$ROOT/bin/tasks" "$ROOT/bin/playbook" "$ROOT/bin/wi-record-session" "$ROOT"/hooks/*.sh; do
  [ -f "$f" ] && [ ! -x "$f" ] && run chmod +x "$f"
done
run mkdir -p "$HOME/.local/bin"
link_file "$ROOT/bin/jt" "$HOME/.local/bin/jt"
link_file "$ROOT/bin/tasks" "$HOME/.local/bin/tasks"
link_file "$ROOT/bin/playbook" "$HOME/.local/bin/playbook"
link_file "$ROOT/bin/wi-record-session" "$HOME/.local/bin/wi-record-session"
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) warn "$HOME/.local/bin is not on PATH; add it to your shell profile to use 'jt' and 'tasks'" ;;
esac

# ---------------------------------------------------------------- 4. work-item roots
run mkdir -p "$HOME/Documents/tasks"
run mkdir -p "$HOME/Documents/playbooks"
[ -d "$HOME/Documents/bugs" ] || run mkdir -p "$HOME/Documents/bugs"

# ---------------------------------------------------------------- 5. agent protocol block
PROTOCOL_SRC="$ROOT/templates/agents/work-item-protocol.md"

# install_protocol_block FILE: render the block (TICKET_PREFIX substituted), replace an existing
# workenv:work-item-protocol block (any version) in place, else append after a blank line.
install_protocol_block() {
  local target="$1" block merged tmpb tmpo
  [ -f "$PROTOCOL_SRC" ] || { warn "missing $PROTOCOL_SRC"; return 1; }
  block="$(awk -v p="$TICKET_PREFIX" '{ gsub(/\{\{TICKET_PREFIX\}\}/, p); print }' "$PROTOCOL_SRC")"
  tmpb="$(mktemp "${TMPDIR:-/tmp}/workenv.XXXXXX")"
  printf '%s\n' "$block" >"$tmpb"
  if [ -f "$target" ] && grep -q '<!-- workenv:work-item-protocol v[^ ]* BEGIN -->' "$target" &&
     ! grep -q '<!-- workenv:work-item-protocol v[^ ]* END -->' "$target"; then
    warn "$target has a work-item-protocol BEGIN marker but no END; leaving it unchanged"
    rm -f "$tmpb"
    return 0
  fi
  if [ -f "$target" ] && grep -q '<!-- workenv:work-item-protocol v[^ ]* BEGIN -->' "$target"; then
    tmpo="$(mktemp "${TMPDIR:-/tmp}/workenv.XXXXXX")"
    awk -v bf="$tmpb" '
      /<!-- workenv:work-item-protocol v[^ ]* BEGIN -->/ && !done {
        while ((getline line < bf) > 0) print line
        close(bf); skipping = 1; done = 1; next
      }
      skipping { if (/<!-- workenv:work-item-protocol v[^ ]* END -->/) skipping = 0; next }
      { print }' "$target" >"$tmpo"
    merged="$(cat "$tmpo"; printf x)"; merged="${merged%x}"
    rm -f "$tmpo"
  elif [ -s "$target" ]; then
    merged="$(cat "$target"; printf x)"; merged="${merged%x}"
    case "$merged" in *$'\n') ;; *) merged="$merged"$'\n' ;; esac
    merged="$merged"$'\n'"$block"$'\n'
  else
    merged="$block"$'\n'
  fi
  rm -f "$tmpb"
  printf '%s' "$merged" | write_file_if_changed "$target"
}

if [ "$WORKENV_SKIP_AGENT_DOCS" = "1" ]; then
  skip "agent protocol docs disabled (WORKENV_SKIP_AGENT_DOCS=1)"
elif [ "${WORKENV_TW_SOURCE_ONLY:-0}" != "1" ]; then
  install_protocol_block "$HOME/.claude/CLAUDE.md"
  install_protocol_block "$HOME/.codex/AGENTS.md"
  install_protocol_block "$HOME/.pi/agent/AGENTS.md"
fi

# ---------------------------------------------------------------- 6. cmux "Task workspace" command
# Schema: https://cmux.com/docs/custom-commands ("commands" array; workspace.layout split/pane tree;
# pane.surfaces[] with type/name/command/focus). Confirmed from docs text, not yet on a real machine.
# Each pane's command first runs WS_INIT (creates/reads the workspace folder, exports WORKITEM_DIR); notes pane then opens notes.md.
CMUX_CFG="$HOME/.config/cmux/cmux.json"
# T12: unconfirmed env var name; verify on Mac (CMUX_WORKSPACE_ID is assumed; read in WS_INIT below, same as lib/workitem.sh _wi_state_file)
# WS_INIT runs at the start of every pane (each pane is its own shell): under a mkdir lock (same scheme as lib
# workitem_lock: spin <= 5s, then steal) it reads the workspace state file or, if empty, runs `jt new <name>` (which
# creates and binds the folder) and records the path; a preset WORKITEM_DIR (`tasks open`) is bound instead; then exports WORKITEM_DIR. No single quotes inside.
WS_INIT='f="${XDG_STATE_HOME:-$HOME/.local/state}/workenv/workspaces/$(printf %s "$CMUX_WORKSPACE_ID" | tr -c "A-Za-z0-9._-" _)"; if [ -z "$WORKITEM_DIR" ]; then mkdir -p "$(dirname "$f")"; l="$f.lock"; i=0; while ! mkdir "$l" 2>/dev/null; do i=$((i+1)); if [ "$i" -gt 50 ]; then rmdir "$l" 2>/dev/null; mkdir "$l" 2>/dev/null; break; fi; sleep 0.1; done; if [ ! -s "$f" ]; then d="$(jt new "${CMUX_WORKSPACE_NAME:-task}" | tail -n1)"; [ -n "$d" ] && [ ! -s "$f" ] && printf "%s\n" "$d" >"$f"; fi; rmdir "$l" 2>/dev/null; WORKITEM_DIR="$(head -n1 "$f" 2>/dev/null)"; elif [ -n "$CMUX_WORKSPACE_ID" ] && [ ! -s "$f" ]; then mkdir -p "$(dirname "$f")"; printf "%s\n" "$WORKITEM_DIR" >"$f"; fi; export WORKITEM_DIR'
# Shell and agent panes: prelude only exports; the agent launch is left to the user.
SH_CMD="$WS_INIT"'; exec "$SHELL" -l'
# "Reopen task" is a one-pane workspace with the picker; it closes itself once the chosen task is open.
REOPEN_CMD='tasks open && cmux close-workspace --workspace "$CMUX_WORKSPACE_ID" --force; exec "$SHELL" -l'
NOTES_CMD="$WS_INIT"'; echo "waiting for workspace folder"; while [ ! -s "$f" ]; do sleep 2; done; exec micro "$(head -n1 "$f")/notes.md"'

if [ "$WORKENV_SKIP_CMUX_LAYOUT" = "1" ]; then
  skip "cmux Task workspace command disabled (WORKENV_SKIP_CMUX_LAYOUT=1)"
elif [ "${WORKENV_TW_SOURCE_ONLY:-0}" != "1" ]; then
  # shellcheck disable=SC2016
  TW_FILTER='
    .actions["task-workspace"] = {type: "workspaceCommand", title: "Task workspace", commandName: "Task workspace", newWorkspaceMenu: true} |
    .actions["reopen-task"] = {type: "workspaceCommand", title: "Reopen task", commandName: "Reopen task", newWorkspaceMenu: true} |
    .commands = (((.commands // []) | map(select(.name != "Task workspace" and .name != "Reopen task"))) + [{
      name: "Reopen task",
      workspace: { name: "Reopen task", cwd: $cwd, layout: { pane: { surfaces: [ { type: "terminal", name: "pick", focus: true, command: $reopen } ] } } }
    }, {
      name: "Task workspace",
      workspace: {
        name: "Task workspace",
        cwd: $cwd,
        layout: {
          direction: "vertical",
          split: 0.35,
          children: [
            { direction: "horizontal", children: [
                { pane: { surfaces: [ { type: "terminal", name: "shell", command: $shellcmd } ] } },
                { pane: { surfaces: [ { type: "terminal", name: "notes", command: $notes } ] } }
            ] },
            { pane: { surfaces: [ { type: "terminal", name: "agent", focus: true, command: $shellcmd } ] } }
          ]
        }
      }
    }])'
  if json_merge_file "$CMUX_CFG" "$TW_FILTER" --arg cwd "$REPO_DIR" --arg notes "$NOTES_CMD" --arg shellcmd "$SH_CMD" --arg reopen "$REOPEN_CMD"; then
    warn "cmux.json 'Task workspace' schema is from docs only; verify it on the Mac (RUNBOOK section 2 manual checks)"
    if have cmux && ! is_dry; then
      cmux reload-config >/dev/null 2>&1 || warn "cmux reload-config failed (press Cmd+Shift+, in cmux)"
    fi
  fi
fi

# ---------------------------------------------------------------- 7. agent hooks
if [ "$WORKENV_SKIP_HOOKS" = "1" ]; then
  skip "agent hooks disabled (WORKENV_SKIP_HOOKS=1)"
elif [ "${WORKENV_TW_SOURCE_ONLY:-0}" != "1" ]; then
  if [ -f "$ROOT/hooks/register.sh" ]; then
    # shellcheck source=hooks/register.sh
    . "$ROOT/hooks/register.sh"
    register_claude_hooks "$ROOT/hooks"
    register_codex_hooks "$ROOT/hooks"
    # Pi: TypeScript extension (session_start -> bin/wi-record-session). Symlink, so re-runs are no-ops.
    run mkdir -p "$HOME/.pi/agent/extensions"
    link_file "$ROOT/extensions/pi/workenv-sessions.ts" "$HOME/.pi/agent/extensions/workenv-sessions.ts"
  else
    warn "hooks/register.sh not found; skipping agent hooks"
  fi
fi

if is_dry; then
  ok "task workspace module complete (dry run; jq not checked)"
elif have jq; then
  ok "task workspace module complete (jq: present)"
else
  ok "task workspace module complete"
  warn "jq: MISSING; session tracking inactive until brew install jq"
fi
