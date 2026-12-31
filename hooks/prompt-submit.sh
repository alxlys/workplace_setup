#!/usr/bin/env bash
# UserPromptSubmit hook (Claude Code / Codex CLI): tag only from an explicit marker line
# in the prompt (`jr|jt|task|bug <ID or Jira browse URL>` at line start, via jt); unbound cmux workspaces get a summary-titled slug folder.
# Point the agent at the work-item folder once per session. Never blocks the prompt.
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
  DIR=""
  if id="$(workitem_marker_ticket "$prompt")"; then
    # Explicit marker line (jr|jt|task|bug <ID or browse URL>): the only thing that links (source=marker, done by `jt <ID>`).
    out="$("$ROOT/bin/jt" "$id" 2>/dev/null)" || return 1
    DIR="$(printf '%s\n' "$out" | tail -n1)"
  elif [ -n "${WORKITEM_DIR:-}" ] && [ -d "$WORKITEM_DIR" ]; then
    DIR="$WORKITEM_DIR"
  elif DIR="$(workitem_current)" && [ -n "$DIR" ]; then
    if [ ! -d "$DIR" ]; then
      # Worktree/dir named after a ticket: look the folder up (read-only), never create one.
      base="$(basename "$DIR")"
      workitem_is_ticket "$base" || return 1
      out="$("$ROOT/bin/jt" resolve "$base" 2>/dev/null)" || return 1
      DIR="$(printf '%s\n' "$out" | tail -n1)"
    fi
  elif [ -n "${CMUX_WORKSPACE_ID:-}" ]; then
    : # unbound cmux workspace: a slug folder is created below (ticket ids in the prompt are only hinted)
  else
    return 1
  fi
  if [ -z "$DIR" ]; then
    # Unbound cmux workspace, no marker: bind a slug folder titled by a summary of the prompt.
    out="$("$ROOT/bin/jt" new "$(workitem_summary_title "$prompt")" 2>/dev/null)" || return 1
    DIR="$(printf '%s\n' "$out" | tail -n1)"
  fi
  return 0
}

# hint PROMPT: context-only list of ticket-shaped ids in the prompt (WORKITEM_HINT_IDS, default 1). Never links.
hint() {
  local ids
  [ "${WORKITEM_HINT_IDS:-1}" = 1 ] || return 0
  ids="$(workitem_find_tickets "$1" | paste -sd, - | sed 's/,/, /g')" || return 0
  [ -n "$ids" ] || return 0
  printf "Candidate ticket ids: %s. Use conversation context and the request to identify the subject; if clear, run 'jt <ID>' to attach/rename. Ask only if ambiguous; keep context-only ids unlinked.\n" "$ids"
}

# playbooks PROMPT [MARKER]: point at playbooks whose symptom matches the prompt, each one once per session.
playbooks() {
  local score file symptom shown="${2:+$2.playbooks}"
  "$ROOT/bin/playbook" find "$1" | while IFS="$(printf '\t')" read -r score file symptom; do
    if [ -n "$shown" ]; then
      grep -qxF -- "$file" "$shown" && continue
      printf '%s\n' "$file" >>"$shown"
    fi
    printf 'Playbook from past bugs with a similar symptom (%s): %s - read it, run its first checks, confirm each hypothesis on this bug.\n' "$symptom" "$file"
  done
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

  # A Task workspace starts with a placeholder title; the first real prompt names it. Then retry a card rename that failed.
  if [ -n "${CMUX_WORKSPACE_ID:-}" ] && [[ "$prompt" =~ ^[[:space:]]*[^/[:space:]] ]] &&
     [ -z "$(workitem_manifest_get "$dir" ticket)" ] && workitem_title_is_default "$(workitem_title "$dir")"; then
    workitem_set_title "$dir" "$(workitem_summary_title "$prompt")"
  fi
  "$ROOT/bin/jt" sync >/dev/null

  if [ -n "$sid" ]; then
    workitem_record_session "$dir" "$agent" "$sid" "$(printf '%s' "$input" | jq -r '.transcript_path // empty')" "$cwd"
  fi

  if [ -n "$sid" ]; then
    marker="$XDG_STATE_HOME/workenv/sessions/$agent-$(printf '%s' "$sid" | tr -c 'A-Za-z0-9._-' '_')"
    if [ -e "$marker" ]; then hint "$prompt"; playbooks "$prompt" "$marker"; return 0; fi
    mkdir -p "$(dirname "$marker")" && : >"$marker"
  fi
  printf "Work item folder: %s - read README.md and progress.md there; resolve other ids with 'jt resolve <ID>'.\n" "$dir"
  printf "To rename the task/card/header, run 'jt rename \"<short title>\"' (or 'jt <JIRA-ID>' to attach a ticket) instead of editing files by hand.\n"
  hint "$prompt"
  playbooks "$prompt" "${marker:-}"
}

main "$@" || true
exit 0
