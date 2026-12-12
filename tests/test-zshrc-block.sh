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

[ "$fails" = 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
