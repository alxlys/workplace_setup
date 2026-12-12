#!/usr/bin/env bash
# Tests for pick_model in lib/common.sh (LM Studio model selection) with stub JSON. Usage: bash tests/test-model-pick.sh
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if ! command -v jq >/dev/null 2>&1; then echo "SKIP: jq not installed; model-pick tests not run"; exit 0; fi
. "$ROOT/lib/common.sh" >/dev/null
set +e
fails=0
eq() { # NAME EXPECTED ACTUAL
  if [ "$2" = "$3" ]; then echo "PASS: $1"; else echo "FAIL: $1 (want '$2', got '$3')"; fails=$((fails + 1)); fi
}
m() { # ID TYPE STATE [CAPS_JSON_ARRAY]
  printf '{"id":"%s","type":"%s","state":"%s","capabilities":%s}' "$1" "$2" "$3" "${4:-[]}"
}
data() { local IFS=,; printf '{"data":[%s]}' "$*"; }

j="$(data "$(m a/zzz llm loaded)" "$(m b/aaa llm not-loaded '["tool_use"]')")"
eq "loaded beats not-loaded (any)" "a/zzz" "$(printf '%s' "$j" | pick_model any)"
eq "downloaded mode ignores state, tool_use wins" "b/aaa" "$(printf '%s' "$j" | pick_model downloaded)"
eq "loaded mode only loaded" "a/zzz" "$(printf '%s' "$j" | pick_model loaded)"

j="$(data "$(m a/plain llm loaded)" "$(m b/tools llm loaded '["tool_use"]')")"
eq "tool_use preferred among loaded" "b/tools" "$(printf '%s' "$j" | pick_model loaded)"

j="$(data "$(m emb/nomic embeddings loaded)" "$(m x/chat llm not-loaded)")"
eq "embeddings excluded (any)" "x/chat" "$(printf '%s' "$j" | pick_model any)"
eq "only embeddings loaded: loaded mode empty" "" "$(printf '%s' "$j" | pick_model loaded)"

j="$(data "$(m a/chat llm not-loaded)" "$(m b/model-instruct llm not-loaded)" "$(m c/qwen-coder vlm not-loaded)")"
eq "coder/instruct preferred, then sorted" "b/model-instruct" "$(printf '%s' "$j" | pick_model downloaded)"
j="$(data "$(m z/chat llm not-loaded)" "$(m a/chat llm not-loaded)")"
eq "sorted order fallback" "a/chat" "$(printf '%s' "$j" | pick_model downloaded)"
j="$(data "$(m a/coder llm not-loaded)" "$(m z/other llm not-loaded '["tool_use"]')")"
eq "tool_use outranks coder" "z/other" "$(printf '%s' "$j" | pick_model downloaded)"

eq "empty data list" "" "$(printf '{"data":[]}' | pick_model any)"
eq "empty array" "" "$(printf '[]' | pick_model any)"
eq "empty input" "" "$(printf '' | pick_model any)"
eq "garbage input" "" "$(printf 'not json' | pick_model any)"
eq "bare array (lms --json shape)" "k/one" "$(printf '[{"modelKey":"k/one","type":"llm"},{"modelKey":"k/emb","type":"embedding"}]' | pick_model downloaded)"

[ "$fails" = 0 ] && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
