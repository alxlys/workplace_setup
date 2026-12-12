#!/usr/bin/env bash
# UserPromptSubmit hook (Claude Code / Codex CLI): tag the cmux workspace only from an explicit marker line
# in the prompt (`jt|task|bug <ID>` at line start, via jt; unbound cmux workspaces get a slug folder) and point the agent at the work-item folder once per session. Never blocks the prompt.
#   prompt-submit.sh --agent claude|codex   (hook JSON on stdin; plain stdout is added as context)
# Both agents send {session_id, cwd, prompt, ...} on stdin.
# Without jq it cannot record anything: one line on stderr, then exit 0 (the prompt is not blocked).
if ! command -v jq >/dev/null 2>&1; then
  echo "workenv: jq not found; session not recorded (brew install jq)" >&2
  exit 0
fi
exec 2>/dev/null

_src="${BASH_SOURCE[0]}"
while [ -L "$_src" ]; do
  _d="$(cd -P "$(dirname "$_src")" && pwd)"
  _src="$(readlink "$_src")"
  case "$_src" in /*) ;; *) _src="$_d/$_src" ;; esac
done
ROOT="$(cd -P "$(dirname "$_src")/.." && pwd)" || exit 0
# shellcheck source=../lib/workitem.sh
. "$ROOT/lib/workitem.sh" || exit 0

# resolve PROMPT: set global DIR to the work-item folder, creating/tagging/binding as needed.
# Returns 1 when there is nothing to do. Run under the per-workspace lock.
resolve() {
  local prompt="$1" id out base
  if id="$(workitem_marker_ticket "$prompt")"; then
    # Explicit marker line (jt|task|bug <ID>): same as running `jt <ID>` by hand, even if already ticketed.
    out="$("$ROOT/bin/jt" "$id" 2>/dev/null)" || return 1
    DIR="$(printf '%s\n' "$out" | tail -n1)"
  elif DIR="$(workitem_current)" && [ -n "$DIR" ]; then
    if [ ! -d "$DIR" ]; then
      # Worktree/dir named after a ticket but no work item yet: create, bind and tag it.
      base="$(basename "$DIR")"
      workitem_is_ticket "$base" || return 1
      out="$("$ROOT/bin/jt" "$base" 2>/dev/null)" || return 1
      DIR="$(printf '%s\n' "$out" | tail -n1)"
    fi
  elif [ -n "${CMUX_WORKSPACE_ID:-}" ]; then
    # Unbound cmux workspace, no marker: bind a slug folder so early investigations have a home.
    out="$("$ROOT/bin/jt" new "$(workitem_auto_title)" 2>/dev/null)" || return 1
    DIR="$(printf '%s\n' "$out" | tail -n1)"
  else
    return 1
  fi
  return 0
}

main() {
  local agent=claude input sid cwd prompt dir marker sf locked=0
  while [ $# -gt 0 ]; do
    case "$1" in --agent) agent="${2:-claude}"; shift ;; esac
    shift
  done
  command -v jq >/dev/null || return 0
  input="$(cat)"
  sid="$(printf '%s' "$input" | jq -r '.session_id // empty')" || return 0
  cwd="$(printf '%s' "$input" | jq -r '.cwd // empty')"
  prompt="$(printf '%s' "$input" | jq -r '.prompt // empty')"
  [ -n "$cwd" ] && [ -d "$cwd" ] && cd "$cwd"

  if sf="$(_wi_state_file)"; then
    workitem_lock "$sf" || return 0
    locked=1
  fi
  if resolve "$prompt"; then dir="$DIR"; else dir=""; fi
  if [ "$locked" = 1 ]; then workitem_unlock "$sf"; fi
  [ -n "$dir" ] && [ -d "$dir" ] || return 0

  if [ -n "$sid" ]; then
    workitem_record_session "$dir" "$agent" "$sid" "$(printf '%s' "$input" | jq -r '.transcript_path // empty')"
  fi

  if [ -n "$sid" ]; then
    marker="$XDG_STATE_HOME/workenv/sessions/$agent-$(printf '%s' "$sid" | tr -c 'A-Za-z0-9._-' '_')"
    [ -e "$marker" ] && return 0
    mkdir -p "$(dirname "$marker")" && : >"$marker"
  fi
  printf 'Work item folder: %s — read README.md and progress.md there and keep them current (work-item protocol).\n' "$dir"
}

main "$@" || true
exit 0
