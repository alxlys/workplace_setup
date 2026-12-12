#!/usr/bin/env bash
# Per-ticket "work item" library for the cmux Task workspace feature. Source it; do not execute it.
# One cmux workspace = one ticket; each ticket has a folder that agents keep updated so a fresh
# agent pointed at it gets full context. Sourcing has no side effects beyond setting variables.
#
# Config (env, with defaults):
#   WORKITEM_TASKS_ROOT  $HOME/Documents/tasks     WORKITEM_BUGS_ROOT  $HOME/Documents/bugs
#   TICKET_PREFIX        env, else KEY=VALUE line in $WORKENV_CONFIG (never prompts)
#   WORKITEM_TEMPLATES   <repo>/templates/workitem (resolved through symlinks)
#
# manifest.md line formats (contract with agent hook scripts):
#   started: <ISO-8601 local time>
#   ticket: <ID>
#   title: <title>
#   kind: <bug|task>
#   repo: <path>
#   notes: <dir>/notes.md
#   - session <agent> <session-id> <ISO time> resume: `<command>` transcript: <path>
#
# API: workitem_is_ticket, workitem_find_ticket, workitem_kind, workitem_dir, workitem_slug,
#      workitem_ensure, workitem_rename, workitem_manifest_append, workitem_record_session,
#      workitem_current, workitem_bind.

# _wi_realdir FILE: absolute dir of FILE after following symlinks (no readlink -f; macOS-safe).
_wi_realdir() {
  local src="$1" d
  while [ -L "$src" ]; do
    d="$(cd -P "$(dirname "$src")" && pwd)"
    src="$(readlink "$src")"
    case "$src" in /*) ;; *) src="$d/$src" ;; esac
  done
  (cd -P "$(dirname "$src")" && pwd)
}

_WI_LIB_DIR="$(_wi_realdir "${BASH_SOURCE[0]}")"
: "${WORKITEM_TASKS_ROOT:=$HOME/Documents/tasks}"
: "${WORKITEM_BUGS_ROOT:=$HOME/Documents/bugs}"
: "${WORKITEM_TEMPLATES:=$_WI_LIB_DIR/../templates/workitem}"
: "${WORKENV_CONFIG:=$HOME/.config/workenv/config.env}"
: "${XDG_STATE_HOME:=$HOME/.local/state}"

if [ -z "${TICKET_PREFIX:-}" ] && [ -f "$WORKENV_CONFIG" ]; then
  TICKET_PREFIX="$(. "$WORKENV_CONFIG" >/dev/null 2>&1; printf '%s' "${TICKET_PREFIX:-}")"
fi
TICKET_PREFIX="$(printf '%s' "${TICKET_PREFIX:-}" | tr '[:lower:]' '[:upper:]')"

_WI_DENY=" UTF SHA ISO RFC CVE X HTTP TLS SSL IPV MD AES RSA ECMA ES PEP ARM X86 WIN MAC GPT JDK JSR JEP JIRA CWE OWASP IEEE ISBN UTC GMT COVID IPV4 IPV6 H P Q V "

# _wi_esc VALUE: escape for the replacement side of sed 's|..|..|'.
_wi_esc() { printf '%s' "$1" | tr '\n' ' ' | sed -e 's/[\\&|]/\\&/g'; }

_wi_now() { date +%Y-%m-%dT%H:%M:%S%z; }

workitem_is_ticket() {
  local s="${1:-}"
  [[ "$s" =~ ^[A-Z][A-Z0-9_]+-[0-9]+$ ]] || return 1
  case "$_WI_DENY" in *" ${s%-*} "*) return 1 ;; esac
  return 0
}

workitem_find_ticket() {
  local text="${1:-}" tok pat='[A-Z][A-Z0-9_]+-[0-9]+' p="$TICKET_PREFIX"
  [ -n "$p" ] && pat="$pat|${p}[0-9]+"
  pat="(^|[^A-Za-z0-9])($pat)"
  while IFS= read -r tok; do
    tok="$(printf '%s' "${tok#[!A-Za-z0-9]}" | tr '[:lower:]' '[:upper:]')"
    case "$tok" in *-*) ;; *) tok="${p}-${tok#"$p"}" ;; esac
    if workitem_is_ticket "$tok"; then
      printf '%s\n' "$tok"
      return 0
    fi
  done < <(printf '%s\n' "$text" | grep -oEi "$pat" || true)
  return 1
}

workitem_kind() {
  if [ -n "$TICKET_PREFIX" ]; then
    case "${1:-}" in "$TICKET_PREFIX"-*) echo bug; return 0 ;; esac
  fi
  echo task
}

workitem_dir() {
  local id="$1"
  if [ -d "$WORKITEM_BUGS_ROOT/$id" ] || [ "$(workitem_kind "$id")" = bug ]; then
    printf '%s\n' "$WORKITEM_BUGS_ROOT/$id"
  else
    printf '%s\n' "$WORKITEM_TASKS_ROOT/$id"
  fi
}

workitem_slug() {
  local short
  short="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]' | sed -e 's/[^a-z0-9]\{1,\}/-/g' -e 's/^-//' -e 's/-$//')"
  printf '%s-%s\n' "$(date +%Y-%m-%d)" "${short:-task}"
}

# _wi_set_line FILE KEY VALUE: replace the "KEY:" line, or append it.
_wi_set_line() {
  local f="$1" key="$2" val="$3" tmp
  if grep -q "^$key:" "$f" 2>/dev/null; then
    tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
    sed "s|^$key:.*|$key: $(_wi_esc "$val")|" "$f" >"$tmp" && cat "$tmp" >"$f"
    rm -f "$tmp"
  elif grep -q '^kind:' "$f" 2>/dev/null; then
    tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
    awk -v l="$key: $val" '/^kind:/ && !d { print l; d = 1 } { print }' "$f" >"$tmp" && cat "$tmp" >"$f"
    rm -f "$tmp"
  else
    printf '%s: %s\n' "$key" "$val" >>"$f"
  fi
}

# _wi_ours FILE: true when the manifest was created by workitem_ensure (first line "# Manifest:").
_wi_ours() { head -n1 "$1" 2>/dev/null | grep -q '^# Manifest:'; }

workitem_ensure() {
  local id="$1" title="${2:-}" repo="${3:-}" dir kind date tpl dest m
  dir="$(workitem_dir "$id")"
  kind="$(workitem_kind "$id")"
  date="$(date +%Y-%m-%d)"
  mkdir -p "$dir"
  if [ -d "$WORKITEM_TEMPLATES" ]; then
    for tpl in "$WORKITEM_TEMPLATES"/*.md; do
      [ -f "$tpl" ] || continue
      [ "$(basename "$tpl")" = manifest.md ] && continue
      dest="$dir/$(basename "$tpl")"
      [ -e "$dest" ] && continue
      sed -e "s|{{ID}}|$(_wi_esc "$id")|g" -e "s|{{TITLE}}|$(_wi_esc "${title:-$id}")|g" \
          -e "s|{{KIND}}|$kind|g" -e "s|{{DATE}}|$date|g" -e "s|{{REPO}}|$(_wi_esc "$repo")|g" \
          "$tpl" >"$dest"
    done
  fi
  m="$dir/manifest.md"
  if [ ! -e "$m" ]; then
    {
      printf '# Manifest: %s\n' "$id"
      printf 'started: %s\n' "$(_wi_now)"
      if workitem_is_ticket "$id"; then printf 'ticket: %s\n' "$id"; fi
      if [ -n "$title" ]; then printf 'title: %s\n' "$title"; fi
      printf 'kind: %s\n' "$kind"
      if [ -n "$repo" ]; then printf 'repo: %s\n' "$repo"; fi
      printf 'notes: %s/notes.md\n' "$dir"
      printf '\n## Sessions\n'
    } >"$m"
  elif [ -n "$title" ] && _wi_ours "$m"; then
    _wi_set_line "$m" title "$title"
  fi
  printf '%s\n' "$dir"
}

workitem_rename() {
  local old="$1" new="$2" src dst tmp f
  src="$WORKITEM_TASKS_ROOT/$old"
  dst="$(workitem_dir "$new")"
  if [ ! -d "$src" ]; then
    echo "workitem: no such folder to rename: $src" >&2
    return 1
  fi
  if [ -e "$dst" ]; then
    echo "workitem: $dst already exists; leaving $src untouched" >&2
    printf '%s\n' "$dst"
    return 0
  fi
  mkdir -p "$(dirname "$dst")"
  mv "$src" "$dst"
  if [ -f "$dst/manifest.md" ] && _wi_ours "$dst/manifest.md"; then
    tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
    sed "1s|^# Manifest:.*|# Manifest: $(_wi_esc "$new")|" "$dst/manifest.md" >"$tmp" && cat "$tmp" >"$dst/manifest.md"
    rm -f "$tmp"
    _wi_set_line "$dst/manifest.md" ticket "$new"
    _wi_set_line "$dst/manifest.md" kind "$(workitem_kind "$new")"
    tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
    sed "s|^notes:.*|notes: $(_wi_esc "$dst")/notes.md|" "$dst/manifest.md" >"$tmp" && cat "$tmp" >"$dst/manifest.md"
    rm -f "$tmp"
  fi
  for f in README.md progress.md notes.md; do
    [ -f "$dst/$f" ] || continue
    tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
    sed "1s|$(printf '%s' "$old" | sed -e 's/[][\\.*^$|]/\\&/g')|$(_wi_esc "$new")|" "$dst/$f" >"$tmp" && cat "$tmp" >"$dst/$f"
    rm -f "$tmp"
  done
  printf '%s\n' "$dst"
}

workitem_manifest_append() {
  local dir="$1" line="$2"
  grep -qxF -- "$line" "$dir/manifest.md" 2>/dev/null && return 0
  printf '%s\n' "$line" >>"$dir/manifest.md"
}

# workitem_record_session DIR AGENT SESSION_ID [TRANSCRIPT]: append the session line once per id.
workitem_record_session() {
  local dir="$1" agent="$2" sid="$3" tp="${4:-}" resume line
  { [ -d "$dir" ] && [ -n "$sid" ]; } || return 0
  [ "$tp" = null ] && tp=""
  grep -q "^- session $agent $sid " "$dir/manifest.md" 2>/dev/null && return 0
  if [ "$agent" = codex ]; then resume="codex resume $sid"; else resume="claude --resume $sid"; fi
  line="- session $agent $sid $(_wi_now) resume: \`$resume\`"
  if [ -n "$tp" ]; then line="$line transcript: $tp"; fi
  workitem_manifest_append "$dir" "$line"
}

# State file key. NOTE: the exact cmux env var name (CMUX_WORKSPACE_ID per cmux docs) must be
# confirmed on the Mac.
_wi_state_file() {
  local key="${CMUX_WORKSPACE_ID:-}"
  [ -n "$key" ] || return 1
  key="$(printf '%s' "$key" | tr -c 'A-Za-z0-9._-' '_')"
  printf '%s\n' "$XDG_STATE_HOME/workenv/workspaces/$key"
}

workitem_current() {
  local sf d top
  if [ -n "${WORKITEM_DIR:-}" ]; then
    printf '%s\n' "$WORKITEM_DIR"
    return 0
  fi
  if sf="$(_wi_state_file)" && [ -f "$sf" ]; then
    d="$(head -n1 "$sf")"
    if [ -n "$d" ] && [ -d "$d" ]; then
      printf '%s\n' "$d"
      return 0
    fi
  fi
  top="$(git rev-parse --show-toplevel 2>/dev/null || printf '%s' "$PWD")"
  if workitem_is_ticket "$(basename "$top")"; then
    workitem_dir "$(basename "$top")"
    return 0
  fi
  return 1
}

workitem_bind() {
  local sf
  sf="$(_wi_state_file)" || return 0
  mkdir -p "$(dirname "$sf")"
  printf '%s\n' "$1" >"$sf"
}
