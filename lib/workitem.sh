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
#   sessions.md (same data as a table, one row per session id) is written by workitem_record_session.
#   - session <agent> <session-id> <ISO time> resume: `<command>` transcript: <path>
#
# API: workitem_is_ticket, workitem_find_ticket, workitem_kind, workitem_dir, workitem_slug,
#      workitem_ensure, workitem_manifest_get, workitem_title, workitem_tag, workitem_manifest_append, workitem_record_session,
#      workitem_current, workitem_bind, workitem_realpath, workitem_auto_title, workitem_lock/unlock, workitem_marker_ticket, workitem_untag.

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
    case "${1:-}" in "$TICKET_PREFIX"*) echo bug; return 0 ;; esac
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
  workitem_sessions_file "$dir"
  printf '%s\n' "$dir"
}

# workitem_manifest_get DIR KEY: first value of "KEY:" in DIR/manifest.md (empty if none).
workitem_manifest_get() {
  sed -n "s/^$2: *//p" "$1/manifest.md" 2>/dev/null | head -n1
}

# workitem_title DIR: manifest title, else the folder name's words (date prefix stripped, dashes -> spaces).
workitem_title() {
  local t base
  t="$(workitem_manifest_get "$1" title)"
  if [ -z "$t" ]; then
    base="$(basename "$1")"
    t="$(printf '%s' "$base" | sed -e 's/^[0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}-//' -e 's/-/ /g')"
  fi
  printf '%s\n' "$t"
}

# workitem_tag DIR ID: record ticket ID in DIR's manifest and link workitem_dir ID -> DIR. Never moves DIR.
# Warns on stderr (and still succeeds) when the alias path is already taken by something else.
workitem_tag() {
  local dir="$1" id="$2" m="$1/manifest.md" old alias
  if [ ! -e "$m" ]; then
    printf '# Manifest: %s\nstarted: %s\nkind: %s\n' "$(basename "$dir")" "$(_wi_now)" "$(workitem_kind "$id")" >"$m"
  fi
  old="$(workitem_manifest_get "$dir" ticket)"
  if [ "$old" != "$id" ]; then
    _wi_set_line "$m" ticket "$id"
    if [ -n "$old" ]; then workitem_manifest_append "$dir" "- note $(_wi_now): ticket changed $old -> $id"; fi
  fi
  alias="$(workitem_dir "$id")"
  if [ -L "$alias" ]; then
    [ "$(cd -P "$alias" 2>/dev/null && pwd)" = "$(cd -P "$dir" && pwd)" ] ||
      echo "workitem: $alias already links elsewhere; workspace stays on $dir" >&2
  elif [ -e "$alias" ]; then
    echo "workitem: $alias already exists; workspace stays on $dir" >&2
  else
    mkdir -p "$(dirname "$alias")" && { ln -s "$dir" "$alias" || echo "workitem: could not link $alias" >&2; }
  fi
  return 0
}

# workitem_marker_ticket TEXT: ticket from the first line that starts with a marker word
# (jr|jt|task|bug, any case) + optional ":" + whitespace + a ticket key or Jira browse URL.
workitem_marker_ticket() {
  local line key p="$TICKET_PREFIX" kre='[A-Za-z][A-Za-z0-9_]+-[0-9]+' ret=1 nc
  [ -n "$p" ] && kre="$kre|${p}[0-9]+"
  nc="$(shopt -p nocasematch)"
  shopt -s nocasematch
  while IFS= read -r line; do
    line="${line%$'\r'}"
    if [[ "$line" =~ ^[[:space:]]*(jr|jt|task|bug):?[[:space:]]+(https?://[^/[:space:]]+/browse/)?($kre)($|[^A-Za-z0-9_-]) ]]; then
      if key="$(workitem_find_ticket "${BASH_REMATCH[3]}")"; then
        printf '%s\n' "$key"; ret=0; break
      fi
    fi
  done <<EOT
${1:-}
EOT
  eval "$nc"
  return "$ret"
}

# workitem_untag DIR: clear the ticket from DIR's manifest (dated note) and drop its alias symlink if it points at DIR.
workitem_untag() {
  local dir="$1" m="$1/manifest.md" old alias tmp
  old="$(workitem_manifest_get "$dir" ticket)"
  [ -n "$old" ] || return 0
  tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
  grep -v '^ticket:' "$m" >"$tmp"; cat "$tmp" >"$m"; rm -f "$tmp"
  workitem_manifest_append "$dir" "- note $(_wi_now): ticket removed (was $old)"
  alias="$(workitem_dir "$old")"
  if [ -L "$alias" ] && [ "$(workitem_realpath "$alias")" = "$(workitem_realpath "$dir")" ]; then rm -f "$alias"; fi
  return 0
}

workitem_manifest_append() {
  local dir="$1" line="$2"
  grep -qxF -- "$line" "$dir/manifest.md" 2>/dev/null && return 0
  printf '%s\n' "$line" >>"$dir/manifest.md"
}

# workitem_sessions_file DIR: create DIR/sessions.md (header + table head) when missing; never rewrites it.
workitem_sessions_file() {
  local f="$1/sessions.md"
  [ -d "$1" ] || return 0
  [ -e "$f" ] && return 0
  {
    printf '# Sessions\n'
    printf 'Agent sessions (Claude Code, Codex, Pi) started for this work item, append-only. If context is missing, open the transcripts newest first and grep them (do not read whole JSONL files); treat what they say as leads to verify.\n\n'
    printf '| started | agent | session id | transcript | resume | cwd |\n'
    printf '|---|---|---|---|---|---|\n'
  } >"$f"
}

# _wi_cell VALUE: one markdown table cell (no newlines, pipes escaped).
_wi_cell() { printf '%s' "$1" | tr '\n' ' ' | sed 's/|/\\|/g'; }

# workitem_record_session DIR AGENT SESSION_ID [TRANSCRIPT [CWD]]: record a session once per id in
# DIR/manifest.md (a line) and DIR/sessions.md (a table row). Shared by the claude, codex and pi hooks.
workitem_record_session() {
  local dir="$1" agent="$2" sid="$3" tp="${4:-}" cwd="${5:-}" resume line now
  { [ -d "$dir" ] && [ -n "$sid" ]; } || return 0
  [ "$tp" = null ] && tp=""
  case "$agent" in
    codex) resume="codex resume $sid" ;;
    pi) if [ -n "$tp" ]; then resume="pi --session $tp"; else resume="pi --session $sid"; fi ;;
    *) resume="claude --resume $sid" ;;
  esac
  now="$(_wi_now)"
  if ! grep -q "^- session $agent $sid " "$dir/manifest.md" 2>/dev/null; then
    line="- session $agent $sid $now resume: \`$resume\`"
    if [ -n "$tp" ]; then line="$line transcript: $tp"; fi
    workitem_manifest_append "$dir" "$line"
  fi
  workitem_sessions_file "$dir"
  if ! grep -qF -- "| $agent | $(_wi_cell "$sid") |" "$dir/sessions.md" 2>/dev/null; then
    printf '| %s | %s | %s | %s | `%s` | %s |\n' "$now" "$agent" "$(_wi_cell "$sid")" \
      "$(_wi_cell "${tp:--}")" "$(_wi_cell "$resume")" "$(_wi_cell "${cwd:--}")" >>"$dir/sessions.md"
  fi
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

# workitem_realpath PATH: physical absolute path of an existing dir (empty if none).
workitem_realpath() { [ -d "${1:-}" ] && (cd -P "$1" 2>/dev/null && pwd) || true; }

# workitem_auto_title: words for an auto-created slug folder, unique per workspace
# (workspace name or "task", plus 6 digits of cksum of CMUX_WORKSPACE_ID).
workitem_auto_title() {
  local h
  h="$(printf '%s' "${CMUX_WORKSPACE_ID:-}" | cksum | cut -d' ' -f1 | cut -c1-6)"
  printf '%s %s\n' "${CMUX_WORKSPACE_NAME:-task}" "$h"
}

# workitem_lock BASE / workitem_unlock BASE: mkdir lock, spins <= 2s, steals a lock older than 10s.
# Returns 1 if the lock could not be taken (caller should skip).
workitem_lock() {
  local l="$1.lock" i=0 m now
  mkdir -p "$(dirname "$l")" 2>/dev/null
  while ! mkdir "$l" 2>/dev/null; do
    i=$((i + 1))
    if [ "$i" -gt 20 ]; then
      m="$(stat -c %Y "$l" 2>/dev/null || stat -f %m "$l" 2>/dev/null || echo 0)"
      now="$(date +%s)"
      if [ $((now - m)) -gt 10 ]; then rmdir "$l" 2>/dev/null; mkdir "$l" 2>/dev/null && return 0; fi
      return 1
    fi
    sleep 0.1
  done
  return 0
}
workitem_unlock() { rmdir "$1.lock" 2>/dev/null || true; }

workitem_bind() {
  local sf tmp
  sf="$(_wi_state_file)" || return 0
  mkdir -p "$(dirname "$sf")"
  tmp="$sf.tmp.$$"
  printf '%s\n' "$1" >"$tmp" && mv "$tmp" "$sf"
}
