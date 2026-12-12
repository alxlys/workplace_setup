#!/usr/bin/env bash
# Tests for managed_block in lib/common.sh. Usage: bash tests/test-zshrc-block.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(mktemp -d "${TMPDIR:-/tmp}/zb-test.XXXXXX")"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" WORKENV_BACKUP_ROOT="$T/bk"; mkdir -p "$HOME"
. "$ROOT/lib/common.sh" >/dev/null
set +e
F="$T/zshrc"
fails=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fails=$((fails + 1)); fi; }
count() { grep -cxF "$1" "$F"; }
B='# >>> workplace_setup: x >>>'

printf 'export A=1\nalias l=ls\n' >"$F"
printf 'one\ntwo\n' | managed_block "$F" x >/dev/null
check "inserted once" '[ "$(count "$B")" = 1 ] && grep -qx two "$F"'
check "surrounding preserved" 'head -n2 "$F" | cmp -s - <(printf "export A=1\nalias l=ls\n")'

printf 'other\n' | managed_block "$F" y >/dev/null
printf 'ONE\n' | managed_block "$F" x >/dev/null
check "re-run replaces, no duplicate" '[ "$(count "$B")" = 1 ] && grep -qx ONE "$F" && ! grep -qx two "$F"'
check "replaced in place (before y block)" '[ "$(grep -n "workplace_setup: x >>>" "$F" | cut -d: -f1)" -lt "$(grep -n "workplace_setup: y >>>" "$F" | cut -d: -f1)" ]'
check "other block intact" 'grep -qx other "$F"'

cp "$F" "$T/before"
printf 'ONE\n' | managed_block "$F" x >/dev/null
check "identical re-run is no-op" 'cmp -s "$F" "$T/before"'

rm -f "$F"; printf 'a\n' | managed_block "$F" x >/dev/null
check "creates missing file" '[ "$(count "$B")" = 1 ]'
printf 'noeol' >"$F"; printf 'a\n' | managed_block "$F" x >/dev/null
check "file without trailing newline" 'head -n1 "$F" | grep -qx noeol && [ "$(count "$B")" = 1 ]'


# backslashes in body survive (awk -v would mangle them) and re-apply is a byte-identical no-op
F3="$T/zshrc3"; printf 'export A=1\n' >"$F3"
BS="$(printf 'X=1\n[ -r /p/z.zsh ] && \\\n  source /p/z.zsh\nlit \\n here')"
printf '%s\n' "$BS" | managed_block "$F3" bs >/dev/null
rm -rf "$T/bk"; cp "$F3" "$T/bs-before"
printf '%s\n' "$BS" | managed_block "$F3" bs >/dev/null
check "backslash body verbatim" 'grep -qxF -- "[ -r /p/z.zsh ] && \\" "$F3" && grep -qxF -- "  source /p/z.zsh" "$F3" && grep -qxF -- "lit \\n here" "$F3"'
check "backslash body re-run byte-identical" 'cmp -s "$F3" "$T/bs-before"'
check "backslash body re-run makes no backup" '[ -z "$(find "$T/bk" -type f 2>/dev/null)" ]'

# order: module 40's block present first, then 30's installer must insert before it
cat >"$T/m30.sh" <<'M30'
ROOT="$1"; PI_MODEL_ID=m; WORKENV_ZSHRC="$2"
. "$ROOT/lib/common.sh" >/dev/null
src="$(sed -n '/^AUTOSUG_RE=/p;/^install_zsh_block()/,/^}/p;/^BLOCK_SRC=/p;/^BEGIN_RE=/p;/^END_RE=/p' "$ROOT/modules/30-shell-agent.sh")"
eval "$src"; install_zsh_block "$WORKENV_ZSHRC"
M30
F2="$T/zshrc2"; printf 'export A=1\n' >"$F2"
printf 'X=1\n[ -r /p/zsh-autosuggestions.zsh ] && \\n  source /p/zsh-autosuggestions.zsh\n' | managed_block "$F2" shell-history >/dev/null
bash "$T/m30.sh" "$ROOT" "$F2" >/dev/null 2>&1
check "module 30 block lands before module 40 block" '[ "$(grep -n "workenv:shell-agent v.* BEGIN" "$F2" | head -1 | cut -d: -f1)" -lt "$(grep -n "workplace_setup: shell-history >>>" "$F2" | cut -d: -f1)" ]'
[ "$fails" = 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
