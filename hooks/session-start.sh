#!/usr/bin/env bash
# SessionStart hook (Claude Code / Codex CLI): record the session (id, resume command, transcript) in
# the work item's manifest.md and point the agent at the folder. Never fails.
#   session-start.sh --agent claude|codex   (hook JSON on stdin: session_id, transcript_path, cwd, source)
# Without jq it cannot record anything: one line on stderr, then exit 0 (the agent is not disrupted).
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

main() {
  local agent=claude input sid cwd tp dir marker
  while [ $# -gt 0 ]; do
    case "$1" in --agent) agent="${2:-claude}"; shift ;; esac
    shift
  done
  command -v jq >/dev/null || return 0
  input="$(cat)"
  sid="$(printf '%s' "$input" | jq -r '.session_id // empty')" || return 0
  [ -n "$sid" ] || return 0
  cwd="$(printf '%s' "$input" | jq -r '.cwd // empty')"
  tp="$(printf '%s' "$input" | jq -r '.transcript_path // empty')"
  [ -n "$cwd" ] && [ -d "$cwd" ] && cd "$cwd"

  dir="$(workitem_current)" || return 0
  [ -d "$dir" ] || return 0

  workitem_record_session "$dir" "$agent" "$sid" "$tp" "$cwd"

  marker="$XDG_STATE_HOME/workenv/sessions/$agent-$(printf '%s' "$sid" | tr -c 'A-Za-z0-9._-' '_')"
  if [ ! -e "$marker" ]; then
    mkdir -p "$(dirname "$marker")" && : >"$marker"
    printf "Work item folder: %s - read README.md and progress.md there; resolve other ids with 'jt resolve <ID>'.\n" "$dir"
    printf "To rename the task/card/header, run 'jt rename \"<short title>\"' (or 'jt <JIRA-ID>' to attach a ticket) instead of editing files by hand.\n"
  fi
}

main "$@" || true
exit 0
