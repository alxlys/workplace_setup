#!/usr/bin/env bash
# Stop hook (Claude Code / Codex CLI): when the agent finishes a turn, put the work item's current title on the cmux
# card if it is not there yet. Covers a 'jt rename' that could not reach cmux from the agent's sandbox, and titles
# edited in manifest.md by hand. Prints nothing, never fails.
exec >/dev/null 2>&1 </dev/null
_src="${BASH_SOURCE[0]}"
while [ -L "$_src" ]; do
  _d="$(cd -P "$(dirname "$_src")" && pwd)"
  _src="$(readlink "$_src")"
  case "$_src" in /*) ;; *) _src="$_d/$_src" ;; esac
done
"$(cd -P "$(dirname "$_src")/.." && pwd)/bin/jt" sync
exit 0
