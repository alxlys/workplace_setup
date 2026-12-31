#!/usr/bin/env bash
# Register the workenv agent hooks. Source this file (lib/common.sh must already be sourced).
#   register_claude_hooks HOOKS_DIR   -> ~/.claude/settings.json
#   register_codex_hooks  HOOKS_DIR   -> ~/.codex/hooks.json ($CODEX_HOME honoured)
# Both use the same JSON shape: hooks.<Event>[] = {hooks:[{type:"command",command:...}]}.
# Codex format confirmed: https://developers.openai.com/codex/hooks (-> learn.chatgpt.com/docs/hooks)

# jq program: ensure exactly one of our commands per event, drop stale variants of ours and the
# legacy one-line `grep ... | jt` UserPromptSubmit hook. Commands single-quote the hook path.
_REGISTER_JQ='
def stale($ev; $cmd):
  (type == "object") and (.command | type == "string") and (.command != $cmd)
  and ((.command | test("(prompt-submit|session-start|card-sync)\\.sh --agent " + $agent + "$"))
       or ($ev == "UserPromptSubmit" and (.command | test("grep")) and (.command | test("\\bjt\\b"))));
def ours($ev; $cmd):
  (.hooks[$ev] // [])
  | map(if (type == "object") and (.hooks | type == "array")
        then .hooks |= map(select(stale($ev; $cmd) | not)) else . end)
  | map(select(((type == "object") and (.hooks | type == "array") and (.hooks | length == 0)) | not))
  | if any(.[]; (type == "object") and (.hooks | type == "array") and any(.hooks[]; .command? == $cmd)) then .
    else . + [{hooks: [{type: "command", command: $cmd, timeout: 10}]}] end;
([39] | implode) as $q
| ($q + $dir + "/prompt-submit.sh" + $q + " --agent " + $agent) as $ps
| ($q + $dir + "/session-start.sh" + $q + " --agent " + $agent) as $ss
| ($q + $dir + "/card-sync.sh" + $q + " --agent " + $agent) as $cs
| .hooks = ((.hooks // {}) | if type == "object" then . else {} end)
| .hooks.UserPromptSubmit = ours("UserPromptSubmit"; $ps)
| .hooks.SessionStart = ours("SessionStart"; $ss)
| .hooks.Stop = ours("Stop"; $cs)
'

# _register_hooks_json FILE HOOKS_DIR AGENT LABEL
_register_hooks_json() {
  local file="$1" dir="$2" agent="$3" label="$4" cur new
  have jq || { warn "jq not found; cannot register $label hooks"; return 0; }
  if [ -f "$file" ]; then
    cur="$(cat "$file")"
    printf '%s' "$cur" | jq -e 'type == "object"' >/dev/null 2>&1 ||
      { warn "$file is not a JSON object; skipping $label hooks"; return 0; }
  else
    cur='{}'
  fi
  new="$(printf '%s' "$cur" | jq --arg dir "$dir" --arg agent "$agent" "$_REGISTER_JQ" 2>/dev/null)" ||
    { warn "failed to merge $label hooks into $file"; return 0; }
  if [ -f "$file" ] && [ "$(printf '%s' "$cur" | jq -cS .)" = "$(printf '%s' "$new" | jq -cS .)" ]; then
    skip "$label hooks already registered in $file"
    return 0
  fi
  info "registering $label hooks in $file"
  printf '%s\n' "$new" | write_file_if_changed "$file"
}

register_claude_hooks() {
  _register_hooks_json "$HOME/.claude/settings.json" "$1" claude "Claude Code"
}

register_codex_hooks() {
  _register_hooks_json "${CODEX_HOME:-$HOME/.codex}/hooks.json" "$1" codex "Codex"
  warn "Codex only runs hooks you have trusted: start codex and review them once via /hooks"
}
