#!/usr/bin/env bash
# UserPromptSubmit hook (Claude Code / Codex CLI): tag the cmux workspace from the first ticket in a
# prompt (via jt) and point the agent at the work-item folder once per session. Never blocks the prompt.
#   prompt-submit.sh --agent claude|codex   (hook JSON on stdin; plain stdout is added as context)
# Both agents send {session_id, cwd, prompt, ...} on stdin.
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
  local agent=claude input sid cwd prompt dir out marker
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

  local id base
  if dir="$(workitem_current)" && [ -n "$dir" ]; then
    base="$(basename "$dir")"
    if [ ! -d "$dir" ]; then
      # Worktree/dir named after a ticket but no work item yet: create, bind and tag it.
      workitem_is_ticket "$base" || return 0
      out="$("$ROOT/bin/jt" "$base" 2>/dev/null)" || return 0
      dir="$(printf '%s\n' "$out" | tail -n1)"
    elif [[ "$base" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}- ]] && id="$(workitem_find_ticket "$prompt")"; then
      # Slug folder and the ticket just showed up: jt renames the folder.
      out="$("$ROOT/bin/jt" "$id" 2>/dev/null)" || return 0
      dir="$(printf '%s\n' "$out" | tail -n1)"
    fi
  else
    id="$(workitem_find_ticket "$prompt")" || return 0
    out="$("$ROOT/bin/jt" "$id" 2>/dev/null)" || return 0
    dir="$(printf '%s\n' "$out" | tail -n1)"
  fi
  [ -d "$dir" ] || return 0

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
