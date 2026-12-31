#!/usr/bin/env bash
# Tests for late-ticket behaviour (jt, tasks, prompt hook). Usage: bash tests/test-workitem.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/wi-test.XXXXXX")"
mkdir "$T/pt"; ln -s "$T/pt" "$T/pl" 2>/dev/null; if [ -L "$T/pl" ]; then SYM=1; else SYM=0; echo "NOTE: symlinks unavailable here; alias checks skipped"; fi; rm -rf "$T/pl" "$T/pt"
trap '[ -n "${KEEP:-}" ] || rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME" "$T/bin"
export XDG_STATE_HOME="$HOME/.local/state" WORKENV_CONFIG="$HOME/none.env"
export WORKITEM_TASKS_ROOT="$HOME/Documents/tasks" WORKITEM_BUGS_ROOT="$HOME/Documents/bugs"
export TICKET_PREFIX=ABC
unset WORKITEM_DIR
export CMUX_LOG="$T/cmux.log"
cat >"$T/bin/cmux" <<'EOF'
#!/bin/sh
echo "$*" >>"$CMUX_LOG"
EOF
chmod +x "$T/bin/cmux"
export PATH="$T/bin:$PATH"
JT="$ROOT/bin/jt"; TASKS="$ROOT/bin/tasks"
. "$ROOT/lib/workitem.sh"

fails=0
ok()   { echo "PASS: $1"; }
bad()  { echo "FAIL: $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
newws() { export CMUX_WORKSPACE_ID="ws-$1"; : >"$CMUX_LOG"; }

# 1. jt new -> jt ABC-123 keeps folder, tags manifest (no alias symlink), renames card
newws 1
slug_dir="$("$JT" new fix login crash | tail -n1)"
out="$("$JT" ABC-123 2>/dev/null | tail -n1)"
check "1 folder unchanged" '[ "$out" = "$slug_dir" ] && [ -d "$slug_dir" ]'
check "1 manifest ticket" 'grep -q "^ticket: ABC-123$" "$slug_dir/manifest.md"'
check "1 no alias symlink" '[ ! -e "$WORKITEM_BUGS_ROOT/ABC-123" ] && [ ! -L "$WORKITEM_BUGS_ROOT/ABC-123" ]'
check "1 card renamed" 'grep -q "ABC-123 fix login crash" "$CMUX_LOG"'
check "1 no second folder" '[ "$(ls "$WORKITEM_TASKS_ROOT" | wc -l | tr -d " ")" = 1 ]'
check "1 binding kept" '[ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-1")" = "$slug_dir" ]'

# 2. non-prefixed id: no alias symlink anywhere, explicit title used
newws 2
d2="$("$JT" new other work | tail -n1)"
"$JT" XYZ-9 "Custom title" >/dev/null 2>&1
check "2 no alias under tasks/" '[ ! -e "$WORKITEM_TASKS_ROOT/XYZ-9" ] && [ ! -L "$WORKITEM_TASKS_ROOT/XYZ-9" ]'
check "2 explicit title used" 'grep -q "XYZ-9 Custom title" "$CMUX_LOG"'

# 3. a real legacy dir at bugs/<ID> is never clobbered or replaced by a symlink
newws 3
d3="$("$JT" new third thing | tail -n1)"
mkdir -p "$WORKITEM_BUGS_ROOT/ABC-777"; echo keep >"$WORKITEM_BUGS_ROOT/ABC-777/f"
"$JT" ABC-777 >/dev/null 2>&1
check "3 no clobber" '[ ! -L "$WORKITEM_BUGS_ROOT/ABC-777" ] && [ -f "$WORKITEM_BUGS_ROOT/ABC-777/f" ]'

# 4. prompt hook: unbound workspace, no ticket -> folder created and bound
if command -v jq >/dev/null 2>&1; then
  newws 4
  printf '{"session_id":"s1","cwd":"%s","prompt":"investigate the thing"}' "$T" | "$ROOT/hooks/prompt-submit.sh" --agent codex >/dev/null
  sf="$XDG_STATE_HOME/workenv/workspaces/ws-4"
  check "4 hook binds slug folder" '[ -f "$sf" ] && [ -d "$(head -n1 "$sf")" ]'
  # D: later ticket tags once; a second ticket does not re-tag
  printf '{"session_id":"s1","cwd":"%s","prompt":"see ABC-500 for context"}' "$T" | "$ROOT/hooks/prompt-submit.sh" --agent claude >/dev/null
  check "4 bare mention does not tag" '! grep -q "^ticket:" "$(head -n1 "$sf")/manifest.md"'
  printf '{"session_id":"s1","cwd":"%s","prompt":"jt ABC-500"}' "$T" | "$ROOT/hooks/prompt-submit.sh" --agent claude >/dev/null
  check "4 marker tags" 'grep -q "^ticket: ABC-500$" "$(head -n1 "$sf")/manifest.md"'
  printf '{"session_id":"s1","cwd":"%s","prompt":"bug: ABC-501"}' "$T" | "$ROOT/hooks/prompt-submit.sh" --agent claude >/dev/null
  check "4 marker retags" 'grep -q "^ticket: ABC-501$" "$(head -n1 "$sf")/manifest.md"'
else
  echo "SKIP: 4 prompt hook (jq not installed)"
fi

# 5. tasks <ticket> resolves to the slug folder; listing does not double-list alias
out="$("$TASKS" ABC-123 | head -n1)"
[ "$SYM" = 1 ] && check "5 tasks ABC-123 -> slug folder" '[ "$(cd -P "$out" && pwd)" = "$(cd -P "$slug_dir" && pwd)" ]'
rm -rf "$WORKITEM_BUGS_ROOT/ABC-123"
out="$("$TASKS" ABC-123 | head -n1)"
check "5 manifest fallback without alias" '[ "$out" = "$slug_dir" ]'
[ "$SYM" = 1 ] && check "5 listing shows ticket" '"$TASKS" | grep -q "\[ABC-123\]"'


# 6. two workspaces auto-creating through the same path get different folders
newws 6a
d6a="$("$JT" new "$(workitem_auto_title)" | tail -n1)"
newws 6b
d6b="$("$JT" new "$(workitem_auto_title)" | tail -n1)"
check "6 distinct auto folders" '[ -n "$d6a" ] && [ -n "$d6b" ] && [ "$d6a" != "$d6b" ]'
# same words from two workspaces: jt new itself must not share
newws 6c; d6c="$("$JT" new same words | tail -n1)"
newws 6d; d6d="$("$JT" new same words | tail -n1)"
check "6 jt new never shares a folder" '[ "$d6c" != "$d6d" ] && [ -d "$d6d" ]'
newws 6c; d6c2="$("$JT" new same words | tail -n1)"
check "6 jt new idempotent in same workspace" '[ "$d6c" = "$d6c2" ]'

# 7. workspace bound to a ticket folder keeps it when a different ticket arrives
newws 7
d7="$("$JT" ABC-1 first | tail -n1)"
out7="$("$JT" ABC-2 2>/dev/null | tail -n1)"
check "7 binding kept" '[ "$out7" = "$d7" ] && [ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-7")" = "$d7" ]'
check "7 manifest updated with note" 'grep -q "^ticket: ABC-2$" "$d7/manifest.md" && grep -q "ticket changed ABC-1 -> ABC-2" "$d7/manifest.md"'
check "7 no ABC-2 alias or folder" '[ ! -e "$WORKITEM_BUGS_ROOT/ABC-2" ] && [ ! -e "$WORKITEM_TASKS_ROOT/ABC-2" ]'
check "7 card renamed" 'grep -q "ABC-2 first" "$CMUX_LOG"'

# 8. lock: second taker fails while held, succeeds after release; atomic bind leaves no temp files
sfl="$T/lockbase"
workitem_lock "$sfl"
if [ "$(date +%s)" ]; then ( workitem_lock "$sfl" ) && bad "8 lock excludes" || ok "8 lock excludes"; fi
workitem_unlock "$sfl"
check "8 lock reusable after unlock" 'workitem_lock "$sfl" && workitem_unlock "$sfl"'
newws 8; workitem_bind "$d7"
check "8 atomic bind, no temp" '[ -z "$(ls "$XDG_STATE_HOME/workenv/workspaces" | grep tmp)" ]'

# 9. hung cmux cannot stall jt (stub sleeps 30s)
printf '#!/bin/sh\nsleep 30\n' >"$T/bin/cmux"
newws 9; s0=$(date +%s)
"$JT" new hang test >/dev/null 2>&1
check "9 hung cmux bounded" '[ $(( $(date +%s) - s0 )) -lt 25 ]'
cat >"$T/bin/cmux" <<'EOS'
#!/bin/sh
echo "$*" >>"$CMUX_LOG"
EOS

# 10. marker matcher (no jq needed)
mk() { workitem_marker_ticket "$1" 2>/dev/null || true; }
check "10 jt ABC-123"          '[ "$(mk "jt ABC-123")" = ABC-123 ]'
check "10 task ABC-123"        '[ "$(mk "task ABC-123")" = ABC-123 ]'
check "10 Bug: abc-123 (lowercase key)" '[ "$(mk "Bug: abc-123")" = ABC-123 ]'
check "10 leading whitespace"  '[ "$(mk "   JT ABC-5 more")" = ABC-5 ]'
check "10 marker on line 2"    '[ "$(mk "$(printf "hello\ntask ABC-1\n")")" = ABC-1 ]'
check "10 first marker wins"   '[ "$(mk "$(printf "jt ABC-1\njt ABC-2\n")")" = ABC-1 ]'
check "10 no: check bug mid-line" '[ -z "$(mk "check bug ABC-1 for context")" ]'
check "10 no: bare mention"    '[ -z "$(mk "see ABC-1")" ]'
check "10 no: UTF-8 look-alike" '[ -z "$(mk "task UTF-8")" ]'
check "10 no: SHA-256 look-alike" '[ -z "$(mk "jt SHA-256")" ]'
check "10 UTF-8 line skipped, next marker used" '[ "$(mk "$(printf "jt UTF-8\njt ABC-9\n")")" = ABC-9 ]'
check "10 no: key glued to text" '[ -z "$(mk "jt ABC-12x")" ] || [ "$(mk "jt ABC-12x")" != ABC-12 ]'

check "10 jr with browse URL" '[ "$(mk "jr https://jira.example.com/browse/ABC-42")" = ABC-42 ]'
check "10 candidates: real ids only" '[ "$(workitem_find_tickets "see ABC-7, arm-64, x86-64, win-11, pr-12 and XYZ-8" | tr "\n" " ")" = "ABC-7 XYZ-8 " ]'

# 11. jt untag
newws 11
d11="$("$JT" new untag demo | tail -n1)"
"$JT" ABC-300 >/dev/null 2>&1
: >"$CMUX_LOG"
"$JT" untag >/dev/null 2>&1
check "11 ticket line removed" '! grep -q "^ticket:" "$d11/manifest.md" && grep -q "ticket removed (was ABC-300)" "$d11/manifest.md"'
check "11 folder and binding kept" '[ -d "$d11" ] && [ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-11")" = "$d11" ]'
check "11 card reset to title" 'grep -q "^rename-workspace untag demo$" "$CMUX_LOG"'
check "11 no alias ever created" '[ ! -e "$WORKITEM_BUGS_ROOT/ABC-300" ]'
check "11 real dir alias not removed" 'mkdir -p "$WORKITEM_BUGS_ROOT/ABC-301" && "$JT" ABC-301 >/dev/null 2>&1; "$JT" untag >/dev/null 2>&1; [ -d "$WORKITEM_BUGS_ROOT/ABC-301" ]'
# 12. bound workspace never gets a new folder or rebind from jt <slug> / jt new
newws 12
d12="$("$JT" new first topic | tail -n1)"
n12="$(ls "$WORKITEM_TASKS_ROOT" | wc -l | tr -d " ")"
: >"$CMUX_LOG"
o12="$("$JT" new other words 2>/dev/null | tail -n1)"
check "12 new keeps folder, no rebind" '[ "$o12" = "$d12" ] && [ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-12")" = "$d12" ]'
check "12 new made no folder" '[ "$(ls "$WORKITEM_TASKS_ROOT" | wc -l | tr -d " ")" = "$n12" ]'
check "12 new renames card, no status" 'grep -q "^rename-workspace other words$" "$CMUX_LOG" && ! grep -q set-status "$CMUX_LOG"'
check "12 new notes folder on stderr" '"$JT" new more words 2>&1 >/dev/null | grep -q "keeps $d12"'
: >"$CMUX_LOG"
o12="$("$JT" my-slug Some title 2>/dev/null | tail -n1)"
check "12 slug keeps folder, no rebind" '[ "$o12" = "$d12" ] && [ "$(head -n1 "$XDG_STATE_HOME/workenv/workspaces/ws-12")" = "$d12" ] && [ "$(ls "$WORKITEM_TASKS_ROOT" | wc -l | tr -d " ")" = "$n12" ]'
check "12 slug card renamed" 'grep -q "^rename-workspace my-slug Some title$" "$CMUX_LOG" && ! grep -q set-status "$CMUX_LOG"'
"$JT" ABC-400 >/dev/null 2>&1; : >"$CMUX_LOG"
"$JT" new newer words >/dev/null 2>&1
check "12 tagged folder: card gets ticket" 'grep -q "^rename-workspace ABC-400 newer words$" "$CMUX_LOG" && grep -q "^ticket: ABC-400$" "$d12/manifest.md" && ! grep -q set-status "$CMUX_LOG"'

# ---- db-backed resolve / link / remap / unlink / history / reindex (isolated roots per case) ----
unset CMUX_WORKSPACE_ID WORKITEM_DIR
nfresh=0
fresh() {
  nfresh=$((nfresh + 1)); D="$T/db$nfresh"
  export WORKITEM_DB="$D/state/workitems.db" WORKITEM_TASKS_ROOT="$D/tasks" WORKITEM_BUGS_ROOT="$D/bugs"
  mkdir -p "$D/state" "$WORKITEM_TASKS_ROOT" "$WORKITEM_BUGS_ROOT"
}
# Queries below use "..." for strings (they sit in single-quoted shell); newer sqlite3 builds only accept '...'.
dbq() { sqlite3 "$WORKITEM_DB" "$(printf '%s' "$1" | tr '"' "'")"; }
flist() { (cd "$WORKITEM_TASKS_ROOT" && find . -type f | sort); }
if command -v sqlite3 >/dev/null 2>&1; then

# 13. resolve order: current folder (env, else state file) if it is the ID's > db > legacy probe > create
fresh
r13="$("$JT" resolve ABC-901 2>/dev/null | tail -n1)"
check "13 create under tasks/" '[ -d "$r13" ] && case "$r13" in "$WORKITEM_TASKS_ROOT"/*) true ;; *) false ;; esac && [ -z "$(ls "$WORKITEM_BUGS_ROOT")" ]'
check "13 create is stable" '[ "$("$JT" resolve ABC-901 2>/dev/null | tail -n1)" = "$r13" ] && [ "$(ls "$WORKITEM_TASKS_ROOT" | wc -l | tr -d " ")" = 1 ]'
mkdir -p "$WORKITEM_BUGS_ROOT/ABC-902"
check "13 legacy probe" '[ "$("$JT" resolve ABC-902 2>/dev/null | tail -n1)" = "$(workitem_realpath "$WORKITEM_BUGS_ROOT/ABC-902")" ]'
check "13 legacy backfilled legacy=1" '[ "$(dbq "select f.legacy from folder_ref r join folder f on f.id=r.folder_id where r.ref=\"ABC-902\"")" = 1 ]'
check "13 --no-create: empty, rc 1" 'o="$("$JT" resolve ABC-903 --no-create 2>/dev/null)"; rc=$?; [ -z "$o" ] && [ "$rc" = 1 ] && [ -z "$(ls "$WORKITEM_TASKS_ROOT" | grep -i abc-903)" ]'
# db hit beats legacy probe
dA="$("$JT" new res db a | tail -n1)"; mkdir -p "$WORKITEM_BUGS_ROOT/ABC-904"
"$JT" link ABC-904 --folder "$dA" --source agent --evidence t13 >/dev/null 2>&1
check "13 db beats legacy" '[ "$("$JT" resolve ABC-904 2>/dev/null | tail -n1)" = "$(workitem_realpath "$dA")" ]'
dE="$("$JT" new res env | tail -n1)"   # created while unbound: a bound workspace never gets a second folder
# state file (bound folder whose manifest ticket matches) beats db
dB="$("$JT" new res db b | tail -n1)"; workitem_tag "$dB" ABC-904
newws 13; workitem_bind "$dB"
check "13 bound folder beats db" '[ "$("$JT" resolve ABC-904 2>/dev/null | tail -n1)" = "$dB" ]'
unset CMUX_WORKSPACE_ID
# WORKITEM_DIR (set in every Task workspace pane) answers only for its own ticket
rE() { WORKITEM_DIR="$dE" "$JT" resolve "$@" 2>/dev/null | tail -n1; }
check "13 WORKITEM_DIR: other ID gives its own folder" '[ "$(rE ABC-904)" = "$(workitem_realpath "$dA")" ]'
check "13 WORKITEM_DIR without ticket takes a new ID" '[ "$(rE ABC-905)" = "$dE" ]'
check "13 WORKITEM_DIR without ticket: --no-create finds nothing" '[ -z "$(rE ABC-905 --no-create)" ]'
"$JT" link ABC-906 --folder "$dE" --source agent --evidence own >/dev/null 2>&1
check "13 WORKITEM_DIR: own ID" '[ "$(rE ABC-906)" = "$dE" ]'
o13="$(rE ABC-907)"
check "13 WORKITEM_DIR with a ticket: new other ID gets a new folder" '[ -d "$o13" ] && [ "$o13" != "$dE" ] && grep -q "^ticket: ABC-906$" "$dE/manifest.md"'
"$JT" link ABC-904 --folder "$dE" --related --source agent --evidence rel >/dev/null 2>&1
check "13 WORKITEM_DIR: related ID still gives its primary folder" '[ "$(rE ABC-904)" = "$(workitem_realpath "$dA")" ]'

# 14. two folders for one ref: warns, still prints one folder
fresh
dA="$("$JT" new two a | tail -n1)"; dB="$("$JT" new two b | tail -n1)"
"$JT" link ABC-910 --folder "$dA" --source agent --evidence first >/dev/null 2>&1
workitem_db_ref_add ABC-910 "$dB" primary 1 agent second
w14="$("$JT" resolve ABC-910 2>&1 >"$T/o14")"
check "14 ambiguity warns" 'printf "%s" "$w14" | grep -q "maps to 2 folders"'
check "14 still resolves to one existing folder" '[ "$(wc -l <"$T/o14" | tr -d " ")" = 1 ] && [ -d "$(cat "$T/o14")" ]'

# 15. link: second primary refused (rc 1); related allowed; announces on stderr
fresh
dA="$("$JT" new link a | tail -n1)"; dB="$("$JT" new link b | tail -n1)"
e15="$("$JT" link ABC-920 --folder "$dA" --source agent --evidence why 2>&1 >/dev/null)"
check "15 link announces" 'printf "%s" "$e15" | grep -q "^jt: linked ABC-920 -> "'
check "15 link writes manifest ticket, no symlink" 'grep -q "^ticket: ABC-920$" "$dA/manifest.md" && [ -z "$(find "$WORKITEM_TASKS_ROOT" "$WORKITEM_BUGS_ROOT" -type l)" ]'
e15="$("$JT" link ABC-920 --folder "$dB" --source agent --evidence again 2>&1 >/dev/null)"; rc15=$?
check "15 second primary refused" '[ "$rc15" = 1 ] && printf "%s" "$e15" | grep -q "already maps to" && [ "$(dbq "select count(*) from folder_ref where ref=\"ABC-920\"")" = 1 ]'
"$JT" link ABC-920 --folder "$dB" --related --source agent --evidence rel >/dev/null 2>&1
check "15 related link allowed" '[ "$(dbq "select count(*) from folder_ref where ref=\"ABC-920\" and is_primary=0")" = 1 ]'
check "15 link history row" '[ "$(dbq "select count(*) from ref_history where ref=\"ABC-920\" and action=\"link\"")" = 2 ]'

# 16. remap: reason mandatory, history row, files untouched, undo is another remap
fresh
dA="$("$JT" new remap a | tail -n1)"; dB="$("$JT" new remap b | tail -n1)"
"$JT" link ABC-930 --folder "$dA" --source agent --evidence r16 >/dev/null 2>&1
before="$(flist)"
"$JT" remap ABC-930 "$dB" >/dev/null 2>&1; rc16=$?
check "16 remap without reason rc 2" '[ "$rc16" = 2 ] && [ "$(dbq "select count(*) from ref_history where ref=\"ABC-930\" and action=\"remap\"")" = 0 ]'
e16="$("$JT" remap ABC-930 "$dB" --reason "wrong folder" 2>&1 >/dev/null)"
check "16 remap announces" 'printf "%s" "$e16" | grep -q "^jt: remapped ABC-930: .* -> .* (reason: wrong folder)"'
check "16 remap moved primary" '[ "$("$JT" resolve ABC-930 2>/dev/null | tail -n1)" = "$(workitem_realpath "$dB")" ]'
check "16 remap history row" '[ "$(dbq "select count(*) from ref_history where ref=\"ABC-930\" and action=\"remap\" and reason=\"wrong folder\"")" = 1 ]'
check "16 history shows 2 rows" '[ "$("$JT" history ABC-930 2>/dev/null | grep -c "| link |\|| remap |")" = 2 ]'
check "16 tasks <ID> follows the remap, even with WORKITEM_DIR set" '[ "$(WORKITEM_DIR="$dA" "$TASKS" ABC-930 2>/dev/null | head -n1)" = "$(workitem_realpath "$dB")" ]'
check "16 resolve follows the remap from inside the old folder" '[ "$(WORKITEM_DIR="$dA" "$JT" resolve ABC-930 2>/dev/null | tail -n1)" = "$(workitem_realpath "$dB")" ]'
check "16 file listing identical" '[ "$(flist)" = "$before" ]'
"$JT" remap ABC-930 "$dA" --reason undo >/dev/null 2>&1
check "16 remap back restores" '[ "$("$JT" resolve ABC-930 2>/dev/null | tail -n1)" = "$(workitem_realpath "$dA")" ] && [ "$(flist)" = "$before" ]'

# 17. unlink: row removed, history row, ticket line cleared, folder kept
fresh
dA="$("$JT" new unlink a | tail -n1)"
"$JT" link ABC-940 --folder "$dA" --source agent --evidence r17 >/dev/null 2>&1
e17="$("$JT" unlink ABC-940 --reason "not it" 2>&1 >/dev/null)"
check "17 unlink announces" 'printf "%s" "$e17" | grep -q "^jt: unlinked ABC-940"'
check "17 db row gone, folder kept" '[ "$(dbq "select count(*) from folder_ref where ref=\"ABC-940\"")" = 0 ] && [ -d "$dA" ]'
check "17 ticket line cleared" '! grep -q "^ticket: ABC-940$" "$dA/manifest.md"'
check "17 unlink history row" '[ "$(dbq "select count(*) from ref_history where ref=\"ABC-940\" and action=\"unlink\"")" = 1 ]'
check "17 resolve --no-create rc 1 after unlink" '"$JT" resolve ABC-940 --no-create >/dev/null 2>&1; [ $? = 1 ]'

# 17b. untag in the old folder after a remap keeps the link to the new one
fresh
dA="$("$JT" new untag a | tail -n1)"; dB="$("$JT" new untag b | tail -n1)"
"$JT" link ABC-945 --folder "$dA" --source agent --evidence r17 >/dev/null 2>&1
"$JT" remap ABC-945 "$dB" --reason moved >/dev/null 2>&1
WORKITEM_DIR="$dA" "$JT" untag >/dev/null 2>&1; rc17=$?
check "17 untag after remap: rc 0, old ticket line cleared" '[ "$rc17" = 0 ] && ! grep -q "^ticket:" "$dA/manifest.md"'
check "17 untag after remap: new link kept" '[ "$("$JT" resolve ABC-945 --no-create 2>/dev/null | tail -n1)" = "$(workitem_realpath "$dB")" ]'
"$JT" link ABC-946 --folder "$dA" --source agent --evidence r17 >/dev/null 2>&1
WORKITEM_DIR="$dA" "$JT" untag >/dev/null 2>&1
check "17 plain untag still drops the db link" '[ "$(dbq "select count(*) from folder_ref where ref=\"ABC-946\"")" = 0 ]'

# 18. reindex: idempotent, adopts legacy dirs, does not re-add refs after remap/unlink
fresh
mkdir -p "$WORKITEM_BUGS_ROOT/ABC-950" "$WORKITEM_TASKS_ROOT/2026-01-01-old"
printf '# Manifest: old\nkind: task\nticket: ABC-951\n' >"$WORKITEM_TASKS_ROOT/2026-01-01-old/manifest.md"
"$JT" reindex >/dev/null 2>&1
n1="$(dbq "select count(*) from folder")/$(dbq "select count(*) from folder_ref")"
last="$("$JT" reindex 2>/dev/null | tail -n1)"
n2="$(dbq "select count(*) from folder")/$(dbq "select count(*) from folder_ref")"
check "18 reindex adopted dirs and refs" '[ "$n1" = 2/2 ]'
check "18 reindex idempotent" '[ "$n1" = "$n2" ] && printf "%s" "$last" | grep -q "^reindex: 0 folders, 0 refs"'
check "18 dry-run writes nothing" 'mkdir "$WORKITEM_BUGS_ROOT/ABC-952"; "$JT" reindex --dry-run 2>/dev/null | grep -q "would add"; [ "$(dbq "select count(*) from folder")" = 2 ]'
rm -rf "$WORKITEM_BUGS_ROOT/ABC-952"
dA="$WORKITEM_TASKS_ROOT/2026-01-01-old"; dB="$("$JT" new reidx b | tail -n1)"
"$JT" remap ABC-951 "$dB" --reason moved >/dev/null 2>&1
"$JT" reindex >/dev/null 2>&1
check "18 reindex skips ref after remap" '[ "$(dbq "select count(*) from folder_ref where ref=\"ABC-951\"")" = 1 ] && [ "$("$JT" resolve ABC-951 2>/dev/null | tail -n1)" = "$(workitem_realpath "$dB")" ]'
"$JT" unlink ABC-950 --reason gone >/dev/null 2>&1
"$JT" reindex >/dev/null 2>&1
check "18 reindex skips ref after unlink" '[ "$(dbq "select count(*) from folder_ref where ref=\"ABC-950\"")" = 0 ]'
else
  echo "SKIP: 13-18 db cases (sqlite3 not installed)"
fi

# 19. sqlite3 absent (PATH stripped): jt resolve exits 0 with a warning and still yields a folder
if [ "$SYM" = 1 ]; then
fresh
mkdir -p "$T/nosql"
for c in env bash sh sed grep awk date mkdir cat head tail tr sort ls rm mv cp mktemp basename dirname readlink find wc uniq cut printf touch ln chmod id uname jq cmux sleep rmdir expr; do
  p="$(command -v "$c" 2>/dev/null)"; [ -n "$p" ] && [ ! -e "$T/nosql/$c" ] && ln -s "$p" "$T/nosql/$c" 2>/dev/null
done
r19="$(PATH="$T/nosql" "$JT" resolve ABC-960 2>"$T/e19")"; rc19=$?
check "19 no sqlite3: rc 0, folder printed" '[ "$rc19" = 0 ] && [ -d "$(printf "%s" "$r19" | tail -n1)" ]'
check "19 no sqlite3: warning printed" 'grep -q "db unavailable" "$T/e19"'
check "19 no sqlite3: no db file" '[ ! -e "$WORKITEM_DB" ]'
else
  echo "SKIP: 19 stripped PATH (symlinks unavailable)"
fi

# 20. workitem_tag creates no symlink; an existing symlink is left untouched
fresh
dT="$("$JT" new tag only | tail -n1)"
workitem_tag "$dT" ABC-970
check "20 tag writes ticket line" 'grep -q "^ticket: ABC-970$" "$dT/manifest.md"'
check "20 tag creates no symlink" '[ -z "$(find "$WORKITEM_TASKS_ROOT" "$WORKITEM_BUGS_ROOT" -type l)" ] && [ ! -e "$WORKITEM_BUGS_ROOT/ABC-970" ]'
if [ "$SYM" = 1 ]; then
  other="$WORKITEM_TASKS_ROOT/other-target"; mkdir -p "$other"
  ln -s "$other" "$WORKITEM_BUGS_ROOT/ABC-971"
  workitem_tag "$dT" ABC-971
  check "20 existing symlink untouched" '[ -L "$WORKITEM_BUGS_ROOT/ABC-971" ] && [ "$(readlink "$WORKITEM_BUGS_ROOT/ABC-971")" = "$other" ] && [ -z "$(ls "$other")" ]'
fi

# 21. done / reopen: only on command, reversible, history kept, README content untouched
fresh; newws 21
d21="$("$JT" new finish me | tail -n1)"
"$JT" ABC-500 >/dev/null 2>&1
today="$(date +%Y-%m-%d)"
echo "Status: my own line" >>"$d21/README.md"
cp "$d21/README.md" "$T/readme.before"
"$JT" done 'race in A|B & \n "quoted"' >/dev/null
check "21 done in manifest" 'grep -q "^done: $today$" "$d21/manifest.md"'
check "21 README line under heading" '[ "$(sed -n 2p "$d21/README.md")" = "DONE $today: race in A|B & \\n \"quoted\"" ]'
check "21 rest of README untouched" 'sed 2d "$d21/README.md" | cmp -s - "$T/readme.before"'
check "21 list shows done" '"$TASKS" | grep "ABC-500" | grep -q "  done$"'
"$JT" done second summary >/dev/null
check "21 repeat keeps one line" '[ "$(grep -c "^DONE " "$d21/README.md")" = 1 ] && [ "$(grep -c "^done:" "$d21/manifest.md")" = 1 ]'
r21="$("$TASKS" reopen "$(basename "$d21")" came back)"
check "21 reopen by ID" '[ "$r21" = "$d21" ] && ! grep -q "^done:" "$d21/manifest.md" && [ "$(sed -n 2p "$d21/README.md")" = "REOPENED $today: came back" ]'
check "21 history kept" 'grep -q "^- note .*: done: second summary$" "$d21/manifest.md" && grep -q "^- note .*: reopened: came back$" "$d21/manifest.md"'
check "21 list no longer done" '! "$TASKS" | grep "ABC-500" | grep -q "  done$"'
check "21 reopen when not done fails" '! "$JT" reopen >/dev/null 2>&1'
mkdir -p "$WORKITEM_BUGS_ROOT/ABC-502"; echo x >"$WORKITEM_BUGS_ROOT/ABC-502/log.md"; touch -t 203001010000 "$WORKITEM_BUGS_ROOT/ABC-502/log.md"
check "21 folder without manifest does not cut the list" '[ "$("$TASKS" | sed -n 1p | cut -d" " -f1)" = ABC-502 ] && "$TASKS" | grep "ABC-500" >/dev/null'
check "21 folder without manifest can be shown" '"$TASKS" ABC-502 | grep "^sessions:" >/dev/null'
mkdir -p "$WORKITEM_BUGS_ROOT/ABC-501"; echo "old notes" >"$WORKITEM_BUGS_ROOT/ABC-501/log.md"
"$TASKS" done ABC-501 >/dev/null
check "21 old bug folder without our files" 'grep -q "^DONE $today$" "$WORKITEM_BUGS_ROOT/ABC-501/README.md" && grep -q "^old notes$" "$WORKITEM_BUGS_ROOT/ABC-501/log.md"'
check "21 unknown ID fails, creates nothing" '! "$TASKS" done ABC-999 >/dev/null 2>&1 && [ ! -e "$WORKITEM_BUGS_ROOT/ABC-999" ]'

[ "$fails" = 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
