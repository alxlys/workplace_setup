#!/usr/bin/env bash
# Per-ticket "work item" library for the cmux Task workspace feature. Source it; do not execute it.
# One cmux workspace = one ticket; each ticket has a folder that agents keep updated so a fresh
# agent pointed at it gets full context. Sourcing has no side effects beyond setting variables.
#
# Config (env, with defaults):
#   WORKITEM_TASKS_ROOT  $HOME/Documents/tasks     WORKITEM_BUGS_ROOT  $HOME/Documents/bugs
#   TICKET_PREFIX        env, else KEY=VALUE line in $WORKENV_CONFIG (never prompts)
#   WORKITEM_PLAYBOOKS   $HOME/Documents/playbooks (one file per bug symptom, see bin/playbook)
#   WORKITEM_TEMPLATES   <repo>/templates/workitem (resolved through symlinks)
#   WORKITEM_DB          $XDG_STATE_HOME/workenv/workitems.db (SQLite id<->folder map; every db call fails soft)
#
# manifest.md line formats (contract with agent hook scripts):
#   started: <ISO-8601 local time>
#   ticket: <ID>
#   done: <yyyy-mm-dd>   (only while the item is finished; removed on reopen)
#   retro: <yyyy-mm-dd>  (its lesson is in a playbook, or there was none; removed on reopen)
#   title: <title>
#   kind: <bug|task>
#   repo: <path>
#   notes: <dir>/notes.md
#   sessions.md (same data as a table, one row per session id) is written by workitem_record_session.
#   - session <agent> <session-id> <ISO time> resume: `<command>` transcript: <path>
#
# API: workitem_is_ticket, workitem_find_ticket, workitem_kind, workitem_dir (legacy path only, not authoritative),
#      workitem_slug, workitem_ensure (wrapper), workitem_ensure_at, workitem_new, workitem_manifest_get, workitem_title,
#      workitem_tag, workitem_untag, workitem_manifest_ticket_lines, workitem_manifest_append, workitem_record_session,
#      workitem_current, workitem_bind, workitem_realpath, workitem_auto_title, workitem_summary_title, workitem_set_title,
#      workitem_lock/unlock, workitem_marker_ticket, workitem_jira_summary, workitem_done, workitem_reopen,
#      workitem_label, workitem_title_is_default, workitem_find_item, workitem_cmux_bin, workitem_playbooks_unconfirm.
# DB layer (SQLite, fail soft: warn on stderr, never fatal): _wi_sql, _wi_q, _wi_qn, _wi_actor, workitem_db_init,
#      workitem_db_folder_id, workitem_db_register, workitem_db_ref_add, workitem_db_lookup, workitem_db_primary_paths,
#      workitem_db_history_add.
# Resolver and mapping: workitem_resolve ID [--no-create] [--title T] [--repo R] [--name SLUG],
#      workitem_link ID DIR SOURCE EVIDENCE [related], workitem_remap ID DIR REASON, workitem_unlink ID [REASON [DIR]],
#      workitem_history ID, workitem_reindex [--dry-run].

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
: "${WORKITEM_PLAYBOOKS:=$HOME/Documents/playbooks}"
: "${WORKITEM_TEMPLATES:=$_WI_LIB_DIR/../templates/workitem}"
: "${WORKENV_CONFIG:=$HOME/.config/workenv/config.env}"
: "${XDG_STATE_HOME:=$HOME/.local/state}"
: "${WORKITEM_DB:=$XDG_STATE_HOME/workenv/workitems.db}"

if [ -z "${TICKET_PREFIX:-}" ] && [ -f "$WORKENV_CONFIG" ]; then
  TICKET_PREFIX="$(. "$WORKENV_CONFIG" >/dev/null 2>&1; printf '%s' "${TICKET_PREFIX:-}")"
fi
TICKET_PREFIX="$(printf '%s' "${TICKET_PREFIX:-}" | tr '[:lower:]' '[:upper:]')"

_WI_DENY=" UTF SHA ISO RFC CVE X HTTP TLS SSL IPV MD AES RSA ECMA ES PEP PR ARM X86 WIN MAC GPT JDK JSR JEP JIRA CWE OWASP IEEE ISBN UTC GMT COVID IPV4 IPV6 H P Q V "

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

# workitem_find_tickets TEXT: every ticket-shaped id in TEXT, unique, in order, max 5 (one per line).
workitem_find_tickets() {
  local text="${1:-}" tok pat='[A-Z][A-Z0-9_]+-[0-9]+' p="$TICKET_PREFIX" seen=" " n=0
  [ -n "$p" ] && pat="$pat|${p}[0-9]+"
  pat="(^|[^A-Za-z0-9])($pat)"
  while IFS= read -r tok; do
    tok="$(printf '%s' "${tok#[!A-Za-z0-9]}" | tr '[:lower:]' '[:upper:]')"
    case "$tok" in *-*) ;; *) tok="${p}-${tok#"$p"}" ;; esac
    workitem_is_ticket "$tok" || continue
    case "$seen" in *" $tok "*) continue ;; esac
    seen="$seen$tok "
    printf '%s\n' "$tok"
    n=$((n + 1))
    [ "$n" -ge 5 ] && break
  done < <(printf '%s\n' "$text" | grep -oEi "$pat" || true)
  [ "$n" -gt 0 ]
}

workitem_kind() {
  if [ -n "$TICKET_PREFIX" ]; then
    case "${1:-}" in "$TICKET_PREFIX"*) echo bug; return 0 ;; esac
  fi
  echo task
}

# workitem_dir ID: LEGACY path helper (bugs/<ID> or tasks/<ID>). Not authoritative: it is only used by the legacy
# probe and old callers. Use workitem_resolve to find the folder for an ID.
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

# workitem_ensure_at DIR KIND TITLE REPO [TICKET]: create DIR (templates copied only if missing, manifest only if
# missing, sessions.md ensured) and print DIR. TICKET (optional) names the manifest/templates ID and, when it is
# ticket-shaped, adds the "ticket:" line; without it the folder basename is used and no ticket line is written.
workitem_ensure_at() {
  local dir="$1" kind="${2:-task}" title="${3:-}" repo="${4:-}" id="${5:-}" date tpl dest m
  [ -n "$dir" ] || return 1
  [ -n "$id" ] || id="$(basename "$dir")"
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

# workitem_ensure ID TITLE REPO: backwards-compatible wrapper, folder = legacy workitem_dir ID.
workitem_ensure() {
  local id="$1" title="${2:-}" repo="${3:-}"
  workitem_ensure_at "$(workitem_dir "$id")" "$(workitem_kind "$id")" "$title" "$repo" "$id"
}

# workitem_manifest_get DIR KEY: first value of "KEY:" in DIR/manifest.md (empty if none).
workitem_manifest_get() {
  [ -f "$1/manifest.md" ] || return 0   # old folders have none; must not fail under set -e + pipefail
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

# workitem_label DIR: the sidebar card text, "<ID> <title>" when linked, else the title. An id-only title gives the bare id.
workitem_label() {
  local t tl id_lc tl_lc
  t="$(workitem_manifest_get "$1" ticket)"
  tl="$(workitem_title "$1")"
  if [ -n "$t" ]; then
    id_lc="$(printf '%s' "$t" | tr '[:upper:]' '[:lower:]')"
    tl_lc="$(printf '%s' "$tl" | tr '[:upper:]' '[:lower:]')"
    case "$tl_lc" in
      ""|"$id_lc"|"${id_lc//-/ }") tl="$t" ;;
      "$id_lc"[!0-9a-z]*) ;;
      *) tl="$t $tl" ;;
    esac
  fi
  printf '%s\n' "$tl"
}

# workitem_title_is_default TITLE: true for the placeholder names a fresh workspace gets before anyone names it.
workitem_title_is_default() {
  printf '%s' "$1" | grep -qiE '^((new )?task|task workspace)( [0-9]+)?$'
}

# workitem_cmux_bin: path of the cmux CLI (PATH, else the copy inside the app). Returns 1 if there is none.
workitem_cmux_bin() {
  local c
  if command -v cmux 2>/dev/null; then return 0; fi
  for c in "${CMUX_BUNDLED_CLI_PATH:-}" /Applications/cmux.app/Contents/Resources/bin/cmux; do
    if [ -n "$c" ] && [ -x "$c" ]; then printf '%s\n' "$c"; return 0; fi
  done
  return 1
}

# workitem_set_title DIR TITLE: rewrite DIR's title: line (newlines flattened). The folder name never changes.
workitem_set_title() {
  local m="$1/manifest.md"
  [ -d "$1" ] || return 1
  [ -e "$m" ] || printf '# Manifest: %s\n' "$(basename "$1")" >"$m"
  _wi_set_line "$m" title "$(printf '%s' "$2" | tr '\n' ' ')"
}

# workitem_jira_summary ID: print ID's Jira summary (whitespace collapsed, max 80 chars, cut on a word boundary).
# Return 1 silently when JIRA_TOKEN, WORKENV_JIRA_API or python3 is missing, the lookup fails or takes over 5 s, or the summary is empty.
workitem_jira_summary() {
  local id="${1:-}" json s
  [ -n "${JIRA_TOKEN:-}" ] && [ -n "${WORKENV_JIRA_API:-}" ] || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  workitem_is_ticket "$id" || return 1
  # macOS has no timeout(1); perl's alarm survives exec, so the 5 s limit kills python3 if it hangs.
  json="$(perl -e 'alarm 5; exec @ARGV' python3 "$WORKENV_JIRA_API" issue view "$id" --json 2>/dev/null)" || return 1
  s="$(printf '%s' "$json" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    s = " ".join(str((d.get("fields") or {}).get("summary") or d.get("summary") or "").split())
except Exception:
    sys.exit(1)
if len(s) > 80:
    k = s[:81].rfind(" ")
    s = s[:k] if k > 0 else s[:80]
    s = s.rstrip()
if not s:
    sys.exit(1)
print(s)
' 2>/dev/null)" || return 1
  [ -n "$s" ] || return 1
  printf '%s\n' "$s"
}

# workitem_manifest_ticket_lines DIR: print every "ticket:" value of DIR/manifest.md, one per line.
workitem_manifest_ticket_lines() {
  sed -n 's/^ticket: *//p' "$1/manifest.md" 2>/dev/null || true
}

# workitem_tag DIR ID: record ticket ID in DIR's manifest (ticket: line, dated note when it changes).
# Never moves DIR and creates no alias symlinks; the id<->folder map lives in the db (jt link).
workitem_tag() {
  local dir="$1" id="$2" m="$1/manifest.md" old
  if [ ! -e "$m" ]; then
    printf '# Manifest: %s\nstarted: %s\nkind: %s\n' "$(basename "$dir")" "$(_wi_now)" "$(workitem_kind "$id")" >"$m"
  fi
  old="$(workitem_manifest_get "$dir" ticket)"
  if [ "$old" != "$id" ]; then
    _wi_set_line "$m" ticket "$id"
    if [ -n "$old" ]; then workitem_manifest_append "$dir" "- note $(_wi_now): ticket changed $old -> $id"; fi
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

# workitem_untag DIR: clear the ticket from DIR's manifest (dated note). Existing alias symlinks are left alone.
workitem_untag() {
  local dir="$1" m="$1/manifest.md" old tmp
  old="$(workitem_manifest_get "$dir" ticket)"
  [ -n "$old" ] || return 0
  tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
  grep -v '^ticket:' "$m" >"$tmp"; cat "$tmp" >"$m"; rm -f "$tmp"
  workitem_manifest_append "$dir" "- note $(_wi_now): ticket removed (was $old)"
  return 0
}

# _wi_readme_state DIR LINE: put LINE under the README's first heading, replacing our previous DONE/REOPENED line.
_wi_readme_state() {
  local f="$1/README.md" tmp
  [ -e "$f" ] || printf '# %s\n' "$(basename "$1")" >"$f"
  tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
  WI_LINE="$2" awk '
    /^(DONE|REOPENED) [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9](:|$)/ { next }
    { l[++n] = $0; if (!h && /^# /) h = n }
    END {
      if (!h) print ENVIRON["WI_LINE"]
      for (i = 1; i <= n; i++) { print l[i]; if (i == h) print ENVIRON["WI_LINE"] }
    }' "$f" >"$tmp" && cat "$tmp" >"$f"
  rm -f "$tmp"
}

# workitem_done DIR [SUMMARY]: mark the item finished (manifest "done:" + dated note, README line). Repeat to change the summary.
workitem_done() {
  local dir="$1" m="$1/manifest.md" text day
  text="$(printf '%s' "${2:-}" | tr '\n' ' ')"
  day="$(date +%Y-%m-%d)"
  [ -e "$m" ] || printf '# Manifest: %s\n' "$(basename "$dir")" >"$m"
  _wi_set_line "$m" done "$day"
  workitem_manifest_append "$dir" "- note $(_wi_now): done${text:+: $text}"
  _wi_readme_state "$dir" "DONE $day${text:+: $text}"
}

# workitem_reopen DIR [REASON]: undo workitem_done; returns 1 if the item is not done. History stays in the manifest.
workitem_reopen() {
  local dir="$1" m="$1/manifest.md" text tmp
  [ -n "$(workitem_manifest_get "$dir" done)" ] || return 1
  text="$(printf '%s' "${2:-}" | tr '\n' ' ')"
  tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
  grep -v -e '^done:' -e '^retro:' "$m" >"$tmp"; cat "$tmp" >"$m"; rm -f "$tmp"
  workitem_manifest_append "$dir" "- note $(_wi_now): reopened${text:+: $text}"
  workitem_playbooks_unconfirm "$dir"
  _wi_readme_state "$dir" "REOPENED $(date +%Y-%m-%d)${text:+: $text}"
}

# workitem_playbooks_unconfirm DIR: the item came back, so its cause may be wrong: in every playbook turn its
# "- <ID>: ... [confirmed]" lines into "[unconfirmed: reopened <date>]".
workitem_playbooks_unconfirm() {
  local f tmp t b
  t="$(workitem_manifest_get "$1" ticket)"; b="$(basename "$1")"
  for f in "$WORKITEM_PLAYBOOKS"/*.md; do
    [ -f "$f" ] || continue
    tmp="$(mktemp "${TMPDIR:-/tmp}/workitem.XXXXXX")"
    awk -v t="$t" -v b="$b" -v r="[unconfirmed: reopened $(date +%Y-%m-%d)]" '
      (t != "" && index($0, "- " t ":") == 1) || index($0, "- " b ":") == 1 { sub(/\[confirmed\]/, r) }
      { print }' "$f" >"$tmp" && { cmp -s "$tmp" "$f" || cat "$tmp" >"$f"; }
    rm -f "$tmp"
  done
}

# workitem_find_item ID: real folder of a work item, by id->folder map, folder name, alias or manifest ticket. 1 if none.
workitem_find_item() {
  local id="$1" dir="" d
  # Tickets: the id->folder map decides (links and remaps); WORKITEM_DIR is unset: the current task must not influence the answer.
  if workitem_is_ticket "$id"; then dir="$(unset WORKITEM_DIR; workitem_resolve "$id" --no-create)" || dir=""; fi
  [ -n "$dir" ] || dir="$(workitem_dir "$id")"
  if [ ! -d "$dir" ]; then
    # Slug folder tagged with this ticket in its manifest (no map entry).
    dir=""
    for d in "$WORKITEM_TASKS_ROOT"/*/; do
      d="${d%/}"
      if [ -d "$d" ] && [ ! -L "$d" ] && [ "$(workitem_manifest_get "$d" ticket)" = "$id" ]; then dir="$d"; break; fi
    done
    [ -n "$dir" ] || { echo "no work item: $id" >&2; return 1; }
  fi
  if [ -L "$dir" ]; then dir="$(cd -P "$dir" && pwd)"; fi
  printf '%s\n' "$dir"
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

# workitem_summary_title TEXT: short title from the first non-empty line of TEXT (markdown marks, quotes and bare
# paths stripped, whitespace collapsed, cut to ~40 chars at a word boundary with "…"). Empty -> workitem_auto_title.
workitem_summary_title() {
  local s="" line
  while IFS= read -r line; do
    if [[ "$line" =~ [^[:space:]] ]]; then s="$line"; break; fi
  done <<EOT
${1:-}
EOT
  s="$(printf '%s' "$s" | sed -e 's/[`*_#>"|]//g' -e "s/'//g" -e 's/[][]//g' -e 's/^[[:space:]]*[-+][[:space:]]*//' |
    tr -s '[:space:]' ' ' | sed -e 's/^ //' -e 's/ $//')"
  case "$s" in [~/.]*/*) case "$s" in *" "*) ;; *) s="" ;; esac ;; esac
  if [ "${#s}" -gt 40 ]; then
    s="${s:0:40}"
    case "$s" in *" "*) s="${s% *}" ;; esac
    s="${s}…"
  fi
  printf '%s\n' "${s:-$(workitem_auto_title)}"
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

# ---------------------------------------------------------------------------------------------------------
# SQLite id<->folder map. Source of truth ONLY for ticket-id <-> folder; folder files stay the content source.
# Every function fails soft: warn on stderr and return 0 (only _wi_sql returns 1 = "no db answer").
# ---------------------------------------------------------------------------------------------------------

# _wi_sql SQL: run SQL against $WORKITEM_DB (busy timeout 5000 ms), print stdout. rc 1 + warning on any failure.
_wi_sql() {
  local out rc
  if ! command -v sqlite3 >/dev/null 2>&1; then
    echo "workitem: db unavailable (sqlite3 not found); continuing without it" >&2
    return 1
  fi
  out="$(sqlite3 -batch -bail -cmd ".timeout 5000" "$WORKITEM_DB" "$1" 2>&1)"
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "workitem: db unavailable (${out%%$'\n'*}); continuing without it" >&2
    return 1
  fi
  if [ -n "$out" ]; then printf '%s\n' "$out"; fi
  return 0
}

# _wi_q VALUE: SQL string literal.
_wi_q() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"; }

# _wi_qn VALUE: SQL string literal, or NULL when empty.
_wi_qn() { if [ -n "${1:-}" ]; then _wi_q "$1"; else printf 'NULL'; fi; }

# _wi_qid VALUE: integer literal, or NULL when empty / not numeric.
_wi_qid() { case "${1:-}" in ''|*[!0-9]*) printf 'NULL' ;; *) printf '%s' "$1" ;; esac; }

# _wi_actor: session id of the calling agent, else $WORKITEM_ACTOR, else "user".
_wi_actor() { printf '%s' "${CLAUDE_SESSION_ID:-${CODEX_SESSION_ID:-${WORKITEM_ACTOR:-user}}}"; }

workitem_db_init() {
  local ddl
  mkdir -p "$(dirname "$WORKITEM_DB")" 2>/dev/null || true
  IFS= read -r -d '' ddl <<'SQL' || true
PRAGMA journal_mode=WAL;
PRAGMA foreign_keys=ON;
CREATE TABLE IF NOT EXISTS folder (
  id          INTEGER PRIMARY KEY,
  path        TEXT NOT NULL UNIQUE,          -- realpath
  kind        TEXT NOT NULL DEFAULT 'task' CHECK (kind IN ('bug','task')),
  title       TEXT,
  created_at  TEXT NOT NULL,
  created_by  TEXT,                          -- agent/session or 'user'/'reindex'
  legacy      INTEGER NOT NULL DEFAULT 0     -- 1 = pre-existing folder adopted, never touched
);
CREATE TABLE IF NOT EXISTS folder_ref (
  folder_id   INTEGER NOT NULL REFERENCES folder(id),
  ref         TEXT NOT NULL,                 -- ticket id e.g. PROJECT-123
  ref_type    TEXT NOT NULL DEFAULT 'primary' CHECK (ref_type IN ('primary','related')),
  is_primary  INTEGER NOT NULL DEFAULT 1,
  source      TEXT NOT NULL CHECK (source IN ('marker','agent','branch','user-request','reindex')),
  evidence    TEXT,
  added_at    TEXT NOT NULL,
  PRIMARY KEY (folder_id, ref)
);
CREATE INDEX IF NOT EXISTS folder_ref_ref ON folder_ref(ref);
CREATE TABLE IF NOT EXISTS ref_history (
  id            INTEGER PRIMARY KEY,
  ref           TEXT NOT NULL,
  old_folder_id INTEGER,
  new_folder_id INTEGER,
  action        TEXT NOT NULL CHECK (action IN ('link','remap','unlink')),
  source        TEXT,
  reason        TEXT,
  actor_session TEXT,
  at            TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS ref_history_ref ON ref_history(ref, at);
CREATE TABLE IF NOT EXISTS session (          -- optional
  agent TEXT NOT NULL, session_id TEXT NOT NULL, folder_id INTEGER REFERENCES folder(id),
  started_at TEXT NOT NULL, PRIMARY KEY (agent, session_id)
);
SQL
  _wi_sql "$ddl" >/dev/null || true
  return 0
}

# _wi_db_ready: rc 0 when sqlite3 exists and the db file exists (created lazily). Warns once per call otherwise.
_wi_db_ready() {
  if ! command -v sqlite3 >/dev/null 2>&1; then
    echo "workitem: db unavailable (sqlite3 not found); continuing without it" >&2
    return 1
  fi
  [ -f "$WORKITEM_DB" ] && return 0
  workitem_db_init
  [ -f "$WORKITEM_DB" ]
}

# _wi_kind_for DIR [ID]: manifest kind if valid, else workitem_kind ID.
_wi_kind_for() {
  local k
  k="$(workitem_manifest_get "$1" kind)"
  case "$k" in bug|task) ;; *) k="$(workitem_kind "${2:-}")" ;; esac
  printf '%s\n' "$k"
}

# _wi_ticket_matches DIR ID: DIR's manifest has "ticket: ID".
_wi_ticket_matches() { workitem_manifest_ticket_lines "$1" | grep -qxF -- "$2"; }

# _wi_owns DIR ID HAVE_DB: DIR is ID's folder: primary db link, or a manifest "ticket: ID" line that is not a
# leftover (remap edits only the db, so the old folder keeps its line; ref_history tells).
_wi_owns() {
  local rp fid gone=""
  if [ "$3" = 1 ]; then
    rp="$(workitem_realpath "$1")"
    if workitem_db_primary_paths "$2" | grep -qxF -- "$rp"; then return 0; fi
  fi
  _wi_ticket_matches "$1" "$2" || return 1
  if [ "$3" = 1 ]; then
    fid="$(workitem_db_folder_id "$rp")"
    if [ -n "$fid" ]; then
      gone="$(_wi_sql "SELECT 1 FROM ref_history WHERE ref=$(_wi_q "$2") AND old_folder_id=$fid AND action IN ('remap','unlink') LIMIT 1;")" || gone=""
    fi
  fi
  [ -z "$gone" ]
}

# _wi_unique_dir BASE: BASE, else BASE-2, BASE-3, ... (first that does not exist).
_wi_unique_dir() {
  local base="$1" d="$1" n=1
  while [ -e "$d" ]; do n=$((n + 1)); d="$base-$n"; done
  printf '%s\n' "$d"
}

# workitem_db_folder_id DIR: folder.id for realpath(DIR), empty if unknown.
workitem_db_folder_id() {
  local p
  [ -n "${1:-}" ] || return 0
  _wi_db_ready || return 0
  p="$(workitem_realpath "$1")"; [ -n "$p" ] || p="$1"
  _wi_sql "SELECT id FROM folder WHERE path=$(_wi_q "$p");" || true
}

# workitem_db_register DIR KIND TITLE CREATED_BY LEGACY: INSERT OR IGNORE the folder row; prints its id.
workitem_db_register() {
  local dir="${1:-}" kind="${2:-task}" title="${3:-}" by="${4:-}" legacy="${5:-0}" p
  [ -n "$dir" ] || return 0
  _wi_db_ready || return 0
  p="$(workitem_realpath "$dir")"; [ -n "$p" ] || p="$dir"
  case "$kind" in bug|task) ;; *) kind=task ;; esac
  case "$legacy" in 1) ;; *) legacy=0 ;; esac
  [ -n "$by" ] || by="$(_wi_actor)"
  _wi_sql "INSERT OR IGNORE INTO folder(path,kind,title,created_at,created_by,legacy)
VALUES($(_wi_q "$p"),'$kind',$(_wi_qn "$title"),$(_wi_q "$(_wi_now)"),$(_wi_qn "$by"),$legacy);
SELECT id FROM folder WHERE path=$(_wi_q "$p");" || true
}

# workitem_db_history_add REF OLD_FOLDER_ID NEW_FOLDER_ID ACTION SOURCE REASON: append one ref_history row.
workitem_db_history_add() {
  local ref="${1:-}" old="${2:-}" new="${3:-}" action="${4:-link}" src="${5:-}" reason="${6:-}"
  [ -n "$ref" ] || return 0
  case "$action" in link|remap|unlink) ;; *) return 0 ;; esac
  _wi_db_ready || return 0
  _wi_sql "INSERT INTO ref_history(ref,old_folder_id,new_folder_id,action,source,reason,actor_session,at)
VALUES($(_wi_q "$ref"),$(_wi_qid "$old"),$(_wi_qid "$new"),'$action',$(_wi_qn "$src"),$(_wi_qn "$reason"),$(_wi_q "$(_wi_actor)"),$(_wi_q "$(_wi_now)"));" >/dev/null || true
  return 0
}

# workitem_db_ref_add ID DIR REF_TYPE IS_PRIMARY SOURCE EVIDENCE: add (folder,ref) if missing (folder row auto
# registered) and, only when a row was inserted, a ref_history "link" row. Existing rows are left alone.
workitem_db_ref_add() {
  local id="${1:-}" dir="${2:-}" rtype="${3:-primary}" prim="${4:-1}" src="${5:-agent}" ev="${6:-}" p fid now
  [ -n "$id" ] && [ -n "$dir" ] || return 0
  _wi_db_ready || return 0
  case "$rtype" in primary|related) ;; *) rtype=primary ;; esac
  case "$prim" in 0) ;; *) prim=1 ;; esac
  case "$src" in marker|agent|branch|user-request|reindex) ;; *) src=agent ;; esac
  p="$(workitem_realpath "$dir")"; [ -n "$p" ] || p="$dir"
  fid="$(workitem_db_folder_id "$p")"
  if [ -z "$fid" ]; then
    fid="$(workitem_db_register "$p" "$(_wi_kind_for "$p" "$id")" "$(workitem_title "$p")" "" 0)"
  fi
  [ -n "$fid" ] || return 0
  now="$(_wi_q "$(_wi_now)")"
  _wi_sql "BEGIN IMMEDIATE;
INSERT OR IGNORE INTO folder_ref(folder_id,ref,ref_type,is_primary,source,evidence,added_at)
VALUES($fid,$(_wi_q "$id"),'$rtype',$prim,'$src',$(_wi_qn "$ev"),$now);
INSERT INTO ref_history(ref,old_folder_id,new_folder_id,action,source,reason,actor_session,at)
SELECT $(_wi_q "$id"),NULL,$fid,'link','$src',$(_wi_qn "$ev"),$(_wi_q "$(_wi_actor)"),$now WHERE changes()=1;
COMMIT;" >/dev/null || true
  return 0
}

# workitem_db_lookup REF: folder paths for REF, one per line (primary first, newest first). Empty if none.
workitem_db_lookup() {
  [ -n "${1:-}" ] || return 0
  _wi_db_ready || return 0
  _wi_sql "SELECT f.path FROM folder_ref r JOIN folder f ON f.id=r.folder_id WHERE r.ref=$(_wi_q "$1") ORDER BY r.is_primary DESC, r.added_at DESC;" || true
}

# workitem_db_primary_paths REF: paths where REF is the primary ref, one per line.
workitem_db_primary_paths() {
  [ -n "${1:-}" ] || return 0
  _wi_db_ready || return 0
  _wi_sql "SELECT f.path FROM folder_ref r JOIN folder f ON f.id=r.folder_id WHERE r.ref=$(_wi_q "$1") AND r.is_primary=1 ORDER BY r.added_at DESC;" || true
}

# _wi_db_create_ref_folder ID PATH KIND TITLE: one BEGIN IMMEDIATE transaction that (unless a primary row for ID
# appeared meanwhile) inserts folder + primary ref + history; prints the path that holds ID's primary ref after COMMIT.
_wi_db_create_ref_folder() {
  local id="$1" p="$2" kind="$3" title="$4" now qi qp act
  case "$kind" in bug|task) ;; *) kind=task ;; esac
  now="$(_wi_q "$(_wi_now)")"; qi="$(_wi_q "$id")"; qp="$(_wi_q "$p")"; act="$(_wi_q "$(_wi_actor)")"
  _wi_sql "BEGIN IMMEDIATE;
INSERT OR IGNORE INTO folder(path,kind,title,created_at,created_by,legacy)
  SELECT $qp,'$kind',$(_wi_qn "$title"),$now,$act,0
  WHERE NOT EXISTS (SELECT 1 FROM folder_ref WHERE ref=$qi AND is_primary=1);
INSERT OR IGNORE INTO folder_ref(folder_id,ref,ref_type,is_primary,source,evidence,added_at)
  SELECT id,$qi,'primary',1,'agent','created by resolve',$now FROM folder
  WHERE path=$qp AND NOT EXISTS (SELECT 1 FROM folder_ref WHERE ref=$qi AND is_primary=1);
INSERT INTO ref_history(ref,old_folder_id,new_folder_id,action,source,reason,actor_session,at)
  SELECT $qi,NULL,(SELECT id FROM folder WHERE path=$qp),'link','agent','created by resolve',$act,$now WHERE changes()=1;
COMMIT;
SELECT f.path FROM folder_ref r JOIN folder f ON f.id=r.folder_id WHERE r.ref=$qi ORDER BY r.is_primary DESC, r.added_at DESC LIMIT 1;" || true
}

# workitem_resolve ID [--no-create] [--title T] [--repo R] [--name SLUG]: print the absolute folder for ID.
# Order: $WORKITEM_DIR, then the cmux binding (each only if it is ID's folder); db; legacy probe (backfills db, legacy=1);
# manifest scan (only when sqlite3 is absent); $WORKITEM_DIR when it has no ticket yet (ID is new, so it is this task's);
# create $WORKITEM_TASKS_ROOT/<date>-<slug> (never under bugs/).
# rc 1 only with --no-create and nothing found. Warns on stderr when ID maps to several folders.
workitem_resolve() {
  local id="${1:-}" nocreate=0 title="" repo="" name="" have_db=0
  local cur rp p n=0 first="" rows base cand kind out m
  if [ -z "$id" ]; then
    echo "usage: workitem_resolve ID [--no-create] [--title T] [--repo R] [--name SLUG]" >&2
    return 2
  fi
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-create) nocreate=1; shift ;;
      --title) title="${2:-}"; if [ $# -ge 2 ]; then shift 2; else shift; fi ;;
      --repo) repo="${2:-}"; if [ $# -ge 2 ]; then shift 2; else shift; fi ;;
      --name) name="${2:-}"; if [ $# -ge 2 ]; then shift 2; else shift; fi ;;
      *) shift ;;
    esac
  done

  if _wi_db_ready; then have_db=1; fi

  # 1-2. current folder ($WORKITEM_DIR, else the cmux workspace binding), only when it is ID's folder
  cur="$(workitem_current 2>/dev/null || true)"
  if [ -n "$cur" ] && [ -d "$cur" ] && _wi_owns "$cur" "$id" "$have_db"; then
    printf '%s\n' "$cur"
    return 0
  fi

  # 3. db
  if [ "$have_db" = 1 ]; then
    rows="$(workitem_db_lookup "$id")"
    if [ -n "$rows" ]; then
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        n=$((n + 1))
        if [ -z "$first" ] && [ -d "$p" ]; then first="$p"; fi
      done <<EOF
$rows
EOF
      if [ -n "$first" ]; then
        if [ "$n" -gt 1 ]; then echo "workitem: $id maps to $n folders (using $first); see: jt history $id" >&2; fi
        printf '%s\n' "$first"
        return 0
      fi
    fi
  fi

  # 4. legacy probe, backfills the db
  for base in "$WORKITEM_BUGS_ROOT" "$WORKITEM_TASKS_ROOT"; do
    [ -d "$base/$id" ] || continue
    rp="$(workitem_realpath "$base/$id")"
    [ -n "$rp" ] || continue
    if [ "$have_db" = 1 ]; then
      kind="$(_wi_kind_for "$rp" "$id")"
      workitem_db_register "$rp" "$kind" "$(workitem_title "$rp")" reindex 1 >/dev/null
      workitem_db_ref_add "$id" "$rp" primary 1 reindex "legacy folder $base/$id"
    fi
    printf '%s\n' "$rp"
    return 0
  done

  # 4b. no db: manifest "ticket:" scan
  if [ "$have_db" = 0 ]; then
    for base in "$WORKITEM_TASKS_ROOT" "$WORKITEM_BUGS_ROOT"; do
      for m in "$base"/*/manifest.md; do
        [ -f "$m" ] || continue
        if grep -qxF -- "ticket: $id" "$m" 2>/dev/null; then
          rp="$(workitem_realpath "$(dirname "$m")")"
          [ -n "$rp" ] || continue
          printf '%s\n' "$rp"
          return 0
        fi
      done
    done
  fi

  # 5. create
  if [ "$nocreate" = 1 ]; then return 1; fi
  if [ -n "${WORKITEM_DIR:-}" ] && [ -d "$WORKITEM_DIR" ] && [ -z "$(workitem_manifest_get "$WORKITEM_DIR" ticket)" ]; then
    printf '%s\n' "$WORKITEM_DIR"
    return 0
  fi
  if [ -n "$name" ]; then base="$WORKITEM_TASKS_ROOT/$(workitem_slug "$name")"
  else base="$WORKITEM_TASKS_ROOT/$(workitem_slug "$id $title")"; fi
  cand="$base"
  if [ -e "$cand" ] && ! _wi_ticket_matches "$cand" "$id"; then cand="$(_wi_unique_dir "$base")"; fi
  mkdir -p "$cand" || { echo "workitem: cannot create $cand" >&2; return 1; }
  rp="$(workitem_realpath "$cand")"; [ -n "$rp" ] || rp="$cand"
  kind="$(workitem_kind "$id")"
  if [ "$have_db" = 1 ]; then
    out="$(_wi_db_create_ref_folder "$id" "$rp" "$kind" "${title:-$id}")"
    if [ -n "$out" ]; then rp="$out"; fi
  fi
  workitem_ensure_at "$rp" "$kind" "$title" "$repo" "$id" >/dev/null
  printf '%s\n' "$rp"
}

# workitem_new SLUG_WORDS...: create $WORKITEM_TASKS_ROOT/<date>-<slug> (collision -> -2, -3), ensure it, register a
# db folder row (no ref, no manifest ticket line), print the path.
workitem_new() {
  local base d n=1 title="$*" rp
  [ -n "$title" ] || title="task"
  base="$WORKITEM_TASKS_ROOT/$(workitem_slug "$title")"
  mkdir -p "$WORKITEM_TASKS_ROOT" || return 1
  d="$base"
  until mkdir "$d" 2>/dev/null; do
    [ -e "$d" ] || { echo "workitem: cannot create $d" >&2; return 1; }
    n=$((n + 1)); d="$base-$n"
  done
  workitem_ensure_at "$d" task "$title" "" >/dev/null
  rp="$(workitem_realpath "$d")"; [ -n "$rp" ] || rp="$d"
  workitem_db_register "$rp" task "$title" "$(_wi_actor)" 0 >/dev/null
  printf '%s\n' "$d"
}

# workitem_link ID DIR SOURCE EVIDENCE [related]: map ID -> DIR in the db (history row), set the manifest ticket:
# line (or a "related" note). rc 1 (nothing written) when ID is already primary-linked to a different folder;
# rc 2 on bad args. Prints DIR's realpath on stdout, one announcement line on stderr.
workitem_link() {
  local id="${1:-}" dir="${2:-}" src="${3:-agent}" ev="${4:-}" rel="${5:-}" rp other fid out now
  if [ -z "$id" ] || [ ! -d "$dir" ]; then
    echo "workitem: link needs an ID and an existing folder" >&2
    return 2
  fi
  case "$src" in marker|agent|branch|user-request) ;; *) echo "workitem: bad link source '$src'" >&2; return 2 ;; esac
  case "$rel" in related|--related) rel=related ;; *) rel="" ;; esac
  rp="$(workitem_realpath "$dir")"; [ -n "$rp" ] || rp="$dir"
  if [ -z "$rel" ] && _wi_db_ready; then
    other="$(workitem_db_primary_paths "$id" | grep -vxF -- "$rp" | head -n1 || true)"
    if [ -n "$other" ]; then
      echo "jt: $id already maps to $other; use: jt remap $id <folder> --reason \"...\"" >&2
      return 1
    fi
  fi
  if [ -n "$rel" ]; then
    workitem_db_ref_add "$id" "$rp" related 0 "$src" "$ev"
    if [ -f "$rp/manifest.md" ] && ! grep -qE -- "^- note .*: related $id\$" "$rp/manifest.md" 2>/dev/null; then
      workitem_manifest_append "$rp" "- note $(_wi_now): related $id"
    fi
    echo "jt: linked $id -> $rp as related (source=$src: $ev)" >&2
  else
    workitem_db_ref_add "$id" "$rp" primary 1 "$src" "$ev"
    # promote an existing related row on this folder to primary
    if _wi_db_ready; then
      fid="$(workitem_db_folder_id "$rp")"
      if [ -n "$fid" ]; then
        now="$(_wi_q "$(_wi_now)")"
        out="$(_wi_sql "UPDATE folder_ref SET ref_type='primary',is_primary=1,source=$(_wi_q "$src"),evidence=$(_wi_qn "$ev"),added_at=$now WHERE folder_id=$fid AND ref=$(_wi_q "$id") AND is_primary=0; SELECT changes();" || true)"
        if [ "$out" = 1 ]; then workitem_db_history_add "$id" "" "$fid" link "$src" "$ev"; fi
      fi
    fi
    workitem_tag "$rp" "$id"
    echo "jt: linked $id -> $rp (source=$src: $ev)" >&2
  fi
  printf '%s\n' "$rp"
  return 0
}

# workitem_remap ID DIR REASON: move ID's PRIMARY ref to DIR (db rows only, nothing on disk changes), with a
# history row. rc 2 without a reason / bad args; rc 1 when ID has no primary link yet.
workitem_remap() {
  local id="${1:-}" dir="${2:-}" reason="${3:-}" rp old new oldp src qi now act
  if [ -z "$id" ] || [ -z "$dir" ]; then
    echo "usage: workitem_remap ID DIR REASON" >&2
    return 2
  fi
  if [ -z "$reason" ]; then
    echo "workitem: remap requires a reason" >&2
    return 2
  fi
  if [ ! -d "$dir" ]; then
    echo "workitem: remap target is not a directory: $dir" >&2
    return 2
  fi
  _wi_db_ready || return 0
  rp="$(workitem_realpath "$dir")"; [ -n "$rp" ] || rp="$dir"
  qi="$(_wi_q "$id")"
  old="$(_wi_sql "SELECT folder_id FROM folder_ref WHERE ref=$qi AND is_primary=1 ORDER BY added_at DESC LIMIT 1;")" || return 0
  if [ -z "$old" ]; then
    echo "jt: $id has no primary link to remap; use: jt link $id --folder <dir> --evidence \"...\"" >&2
    return 1
  fi
  new="$(workitem_db_folder_id "$rp")"
  if [ -z "$new" ]; then
    new="$(workitem_db_register "$rp" "$(_wi_kind_for "$rp" "$id")" "$(workitem_title "$rp")" "" 0)"
  fi
  [ -n "$new" ] || return 0
  oldp="$(_wi_sql "SELECT path FROM folder WHERE id=$old;")" || oldp="folder#$old"
  if [ "$old" = "$new" ]; then
    echo "jt: $id already maps to $rp" >&2
    printf '%s\n' "$rp"
    return 0
  fi
  if [ "$(_wi_actor)" = user ]; then src=user-request; else src=agent; fi
  now="$(_wi_q "$(_wi_now)")"; act="$(_wi_q "$(_wi_actor)")"
  _wi_sql "BEGIN IMMEDIATE;
DELETE FROM folder_ref WHERE ref=$qi AND folder_id=$new;
UPDATE folder_ref SET folder_id=$new, evidence=$(_wi_q "$reason"), added_at=$now WHERE ref=$qi AND folder_id=$old AND is_primary=1;
INSERT INTO ref_history(ref,old_folder_id,new_folder_id,action,source,reason,actor_session,at)
VALUES($qi,$old,$new,'remap','$src',$(_wi_q "$reason"),$act,$now);
COMMIT;" >/dev/null || return 0
  echo "jt: remapped $id: $oldp -> $rp (reason: $reason)" >&2
  printf '%s\n' "$rp"
  return 0
}

# workitem_unlink ID [REASON [DIR]]: delete ID's db link (primary row, else the newest row) with a history row, and clear
# the manifest ticket: line when it equals ID. rc 1 when ID has no link. Nothing on disk is moved or deleted.
# With DIR only ID's link to that folder is dropped; a link to another folder (after a remap) is kept.
workitem_unlink() {
  local id="${1:-}" reason="${2:-}" only="${3:-}" qi row fid p now cond=""
  if [ -z "$id" ]; then
    echo "usage: workitem_unlink ID [REASON [DIR]]" >&2
    return 2
  fi
  _wi_db_ready || return 0
  qi="$(_wi_q "$id")"
  if [ -n "$only" ]; then
    p="$(workitem_realpath "$only")"
    cond=" AND f.path=$(_wi_q "${p:-$only}")"
  fi
  row="$(_wi_sql "SELECT r.folder_id||'|'||f.path FROM folder_ref r JOIN folder f ON f.id=r.folder_id WHERE r.ref=$qi$cond ORDER BY r.is_primary DESC, r.added_at DESC LIMIT 1;")" || return 0
  if [ -z "$row" ] && [ -n "$only" ]; then
    echo "jt: $id is not linked to $only; other links kept" >&2
    return 1
  fi
  if [ -z "$row" ]; then
    echo "jt: $id is not linked to any folder" >&2
    return 1
  fi
  fid="${row%%|*}"; p="${row#*|}"
  now="$(_wi_q "$(_wi_now)")"
  _wi_sql "BEGIN IMMEDIATE;
DELETE FROM folder_ref WHERE ref=$qi AND folder_id=$fid;
INSERT INTO ref_history(ref,old_folder_id,new_folder_id,action,source,reason,actor_session,at)
VALUES($qi,$fid,NULL,'unlink',NULL,$(_wi_qn "$reason"),$(_wi_q "$(_wi_actor)"),$now);
COMMIT;" >/dev/null || return 0
  if [ -d "$p" ] && _wi_ticket_matches "$p" "$id"; then workitem_untag "$p"; fi
  echo "jt: unlinked $id from $p${reason:+ (reason: $reason)}" >&2
  return 0
}

# workitem_history ID: table "at | action | old -> new | source | reason | actor", newest first.
workitem_history() {
  local id="${1:-}" out
  if [ -z "$id" ]; then
    echo "usage: workitem_history ID" >&2
    return 2
  fi
  _wi_db_ready || return 0
  out="$(_wi_sql "SELECT h.at||' | '||h.action||' | '||COALESCE(o.path,'-')||' -> '||COALESCE(n.path,'-')||' | '||COALESCE(h.source,'-')||' | '||COALESCE(h.reason,'-')||' | '||COALESCE(h.actor_session,'-')
FROM ref_history h LEFT JOIN folder o ON o.id=h.old_folder_id LEFT JOIN folder n ON n.id=h.new_folder_id
WHERE h.ref=$(_wi_q "$id") ORDER BY h.at DESC, h.id DESC;")" || return 0
  if [ -z "$out" ]; then
    echo "jt: no history for $id" >&2
    return 0
  fi
  printf '%s\n' 'at | action | old -> new | source | reason | actor'
  printf '%s\n' "$out"
}

# _wi_ri_ref REF RP PRIM EVIDENCE: reindex helper (dynamic scope of workitem_reindex: dry have nr planned pprim).
# PRIM is 1, 0 or alias (primary only when no other primary exists for REF). Skips known rows and refs the user
# remapped/unlinked away from this folder.
_wi_ri_ref() {
  local ref="$1" rp="$2" prim="$3" ev="$4" fid="" exists="" rtype=primary
  if [ "$have" = 1 ]; then
    fid="$(workitem_db_folder_id "$rp")"
    if [ -n "$fid" ]; then
      exists="$(_wi_sql "SELECT 1 FROM folder_ref WHERE folder_id=$fid AND ref=$(_wi_q "$ref") UNION ALL SELECT 1 FROM ref_history WHERE ref=$(_wi_q "$ref") AND old_folder_id=$fid AND action IN ('remap','unlink') LIMIT 1;")" || exists=""
      if [ -n "$exists" ]; then return 0; fi
    fi
  fi
  if printf '%s' "$planned" | grep -qxF -- "$ref|$rp"; then return 0; fi
  if [ "$prim" = alias ]; then
    prim=1
    if printf '%s' "$pprim" | grep -qxF -- "$ref"; then prim=0; fi
    if [ "$prim" = 1 ] && [ "$have" = 1 ]; then
      exists="$(_wi_sql "SELECT 1 FROM folder_ref WHERE ref=$(_wi_q "$ref") AND is_primary=1 LIMIT 1;")" || exists=""
      if [ -n "$exists" ]; then prim=0; fi
    fi
  fi
  if [ "$prim" = 1 ]; then rtype=primary; else rtype=related; fi
  nr=$((nr + 1))
  if [ "$dry" = 1 ]; then
    echo "would add ref $ref -> $rp"
    planned="$planned$ref|$rp"$'\n'
  else
    workitem_db_ref_add "$ref" "$rp" "$rtype" "$prim" reindex "$ev"
  fi
  if [ "$prim" = 1 ]; then pprim="$pprim$ref"$'\n'; fi
  return 0
}

# workitem_reindex [--dry-run]: adopt existing folders and refs into the db. Read-only on the filesystem,
# idempotent. Last line: "reindex: N folders, M refs, K ambiguous (ref maps to >1 folder)".
workitem_reindex() {
  local dry=0 have=0 first_run=0 nf=0 nr=0 planned="" pprim="" aliases="" root e rp kind legacy fid t name tgt a
  local cands c rows all amb namb=0 defkind
  while [ $# -gt 0 ]; do
    case "$1" in
      --dry-run) dry=1 ;;
      *) echo "workitem: reindex: unknown option $1" >&2; return 2 ;;
    esac
    shift
  done
  if ! command -v sqlite3 >/dev/null 2>&1; then
    echo "workitem: db unavailable (sqlite3 not found); continuing without it" >&2
    echo "reindex: 0 folders, 0 refs, 0 ambiguous (ref maps to >1 folder)"
    return 0
  fi
  [ -f "$WORKITEM_DB" ] || first_run=1
  if [ "$dry" = 0 ]; then
    if ! _wi_db_ready; then
      echo "reindex: 0 folders, 0 refs, 0 ambiguous (ref maps to >1 folder)"
      return 0
    fi
  fi
  [ -f "$WORKITEM_DB" ] && have=1

  for root in "$WORKITEM_BUGS_ROOT" "$WORKITEM_TASKS_ROOT"; do
    [ -d "$root" ] || continue
    if [ "$root" = "$WORKITEM_BUGS_ROOT" ]; then defkind=bug; else defkind=task; fi
    for e in "$root"/*; do
      case "$e" in *.lock) continue ;; esac
      [ -d "$e" ] || continue
      if [ -L "$e" ]; then
        tgt="$(workitem_realpath "$e")"
        [ -n "$tgt" ] && aliases="$aliases$(basename "$e")|$tgt|$e"$'\n'
        continue
      fi
      rp="$(workitem_realpath "$e")"; [ -n "$rp" ] || continue
      kind="$(workitem_manifest_get "$rp" kind)"
      case "$kind" in bug|task) ;; *) kind="$defkind" ;; esac
      legacy=0
      if [ "$root" = "$WORKITEM_BUGS_ROOT" ] || [ "$first_run" = 1 ]; then legacy=1; fi
      fid=""
      if [ "$have" = 1 ]; then fid="$(workitem_db_folder_id "$rp")"; fi
      if [ -z "$fid" ]; then
        nf=$((nf + 1))
        if [ "$dry" = 1 ]; then
          echo "would add folder $rp"
        else
          workitem_db_register "$rp" "$kind" "$(workitem_title "$rp")" reindex "$legacy" >/dev/null
          have=1
        fi
      fi
      cands=""
      while IFS= read -r t; do
        [ -n "$t" ] || continue
        case "$t" in *" "*) continue ;; esac
        cands="$cands$t|$rp/manifest.md"$'\n'
      done <<EOF
$(workitem_manifest_ticket_lines "$rp")
EOF
      name="$(basename "$e")"
      if workitem_is_ticket "$name"; then cands="$cands$name|$e"$'\n'; fi
      while IFS= read -r c; do
        [ -n "$c" ] || continue
        _wi_ri_ref "${c%%|*}" "$rp" 1 "${c#*|}"
      done <<EOF
$cands
EOF
    done
  done

  # symlink aliases (after all real folders)
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    name="${a%%|*}"; tgt="${a#*|}"; e="${tgt#*|}"; tgt="${tgt%%|*}"
    _wi_ri_ref "$name" "$tgt" alias "$e"
  done <<EOF
$aliases
EOF

  rows=""
  if [ "$have" = 1 ]; then
    rows="$(_wi_sql "SELECT r.ref||'|'||f.path FROM folder_ref r JOIN folder f ON f.id=r.folder_id;" 2>/dev/null)" || rows=""
  fi
  all="$(printf '%s\n%s\n' "$rows" "$planned" | grep -v '^$' | sort -u || true)"
  amb="$(printf '%s\n' "$all" | awk -F'|' 'NF>=2 { c[$1]++; p[$1]=(p[$1]==""?$2:p[$1] ", " $2) } END { for (r in c) if (c[r]>1) printf "ambiguous ref %s -> %s\n", r, p[r] }' | sort)"
  if [ -n "$amb" ]; then
    namb="$(printf '%s\n' "$amb" | grep -c . || true)"
    printf '%s\n' "$amb"
  fi
  echo "reindex: $nf folders, $nr refs, $namb ambiguous (ref maps to >1 folder)"
  return 0
}
