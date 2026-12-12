# workenv:shell-agent v1 BEGIN (managed by workplace_setup; edits between the markers are replaced on re-run)
# Shell agent: /agent, /fix and ask() call pi against the local LM Studio model. Nothing leaves this machine.
# Keep this block ABOVE the zsh-autosuggestions source line.
#   AGENT_MODEL     LM Studio model id (default saved at install time; see `lms ls`)
#   AGENT_PROVIDER  provider name in ~/.pi/agent/models.json (default lmstudio)
#   AGENT_LINES     scrollback lines sent as context (default 80)
#   AGENT_TOOLS     tools for one-shot mode (default read,grep,find,ls = read-only).
#                   e.g. AGENT_TOOLS=read,bash,edit,write -- NOTE: pi does not ask before running bash.
#   AGENT_UI_CONTEXT=1  bare /agent opens the pi UI with terminal context as the first message
[[ -n ${AGENT_MODEL:-} ]] || AGENT_MODEL='{{PI_MODEL}}'
[[ -n ${AGENT_PROVIDER:-} ]] || AGENT_PROVIDER='lmstudio'

# --- last command + exit code (preexec/precmd). Our own _pi_* commands never count as "the last command".
typeset -g _PI_LAST_CMD='' _PI_LAST_RC='' _PI_PENDING=0
_pi_preexec() {
  case $1 in _pi_*|ask|ask[[:space:]]*) _PI_PENDING=0; return ;; esac
  _PI_LAST_CMD=$1
  _PI_PENDING=1
}
_pi_precmd() {
  local rc=$?   # must stay first. LIMITATION: a user-defined precmd() runs before precmd_functions and may clobber $?
  if (( _PI_PENDING )); then _PI_LAST_RC=$rc; _PI_PENDING=0; fi
}
autoload -Uz add-zsh-hook
add-zsh-hook preexec _pi_preexec
add-zsh-hook precmd _pi_precmd
precmd_functions=(_pi_precmd ${precmd_functions:#_pi_precmd})   # run first so $? is not clobbered

# --- terminal context: last command, exit code, last N pane lines (cmux only; silently skipped elsewhere)
_pi_context() {
  local n=${AGENT_LINES:-80} pane=''
  print -r -- "Terminal context from the user's shell (working directory: $PWD)"
  if [[ -n $_PI_LAST_CMD ]]; then
    print -r -- "Last command: $_PI_LAST_CMD"
    print -r -- "Exit code: ${_PI_LAST_RC:-unknown}"
  fi
  if (( $+commands[cmux] )); then
    pane=$(cmux capture-pane --scrollback --lines "$n" 2>/dev/null) || pane=''
    if [[ -n $pane ]]; then
      print -r -- "Last $n lines of the terminal pane:"
      print -r -- "$pane"
    fi
  fi
}

# --- model flags: AGENT_MODEL (baked at install, may be empty), else the first model of the provider in
# ~/.pi/agent/models.json (needs jq), else no --model flag (pi uses its own default). One argument per line.
_pi_model_args() {
  local m=${AGENT_MODEL:-} f=$HOME/.pi/agent/models.json
  if [[ -z $m && -r $f ]] && (( $+commands[jq] )); then
    m=$(jq -r --arg p "$AGENT_PROVIDER" '.providers[$p].models[0].id // empty' "$f" 2>/dev/null)
  fi
  [[ -n $m ]] && print -r -- --model$'\n'"$m"
  return 0
}

# --- run pi once (print mode; creates a normal session, so `pi -c` reopens it in the full UI)
_pi_run() {
  local -a m; m=(${(f)"$(_pi_model_args)"})
  pi -p --provider "$AGENT_PROVIDER" $m --tools "${AGENT_TOOLS:-read,grep,find,ls}" "$1"
}
_pi_show() {
  if (( $+commands[glow] )) && [[ -t 1 ]]; then glow -; else cat; fi
}

# /agent <prompt>: one-shot answer in the terminal.  /agent: normal pi UI.
_pi_agent() {
  local msg
  local -a m; m=(${(f)"$(_pi_model_args)"})
  if (( $# == 0 )); then
    if [[ ${AGENT_UI_CONTEXT:-0} == 1 ]]; then
      msg="$(_pi_context)"$'\n\n'"This is context only. Do not act yet; wait for my question."
      pi --provider "$AGENT_PROVIDER" $m "$msg"
    else
      pi --provider "$AGENT_PROVIDER" $m
    fi
    return
  fi
  msg="$(_pi_context)"$'\n\n'"Question: $*"
  _pi_run "$msg" | _pi_show
}

# /fix [prompt]: put a suggested command on the prompt without running it.
_pi_fix() {
  local msg out cmd line
  if [[ -n $_PI_LAST_RC && $_PI_LAST_RC == 0 && $# == 0 ]]; then
    print -u2 "fix: the last command exited 0; asking anyway"
  fi
  msg="$(_pi_context)"$'\n\n'
  if (( $# )); then msg+="Task: $*"; else msg+="Task: the last command failed. Give the corrected command."; fi
  msg+=$'\n'"Reply with exactly one shell command for zsh on macOS and nothing else: no markdown, no explanation."
  out=$(_pi_run "$msg") || { print -u2 "fix: pi failed"; return 1; }
  cmd=''
  for line in "${(@f)out}"; do
    [[ -z ${line//[[:space:]]/} || $line == '```'* ]] && continue
    cmd=$line; break
  done
  cmd=${cmd#'$ '}; cmd=${cmd#\`}; cmd=${cmd%\`}
  [[ -n $cmd ]] || { print -u2 "fix: no command in the answer"; return 1; }
  print -z -- "$cmd"
}

# ask <question>: plain question, no terminal context. Rendered with glow if installed.
ask() {
  (( $# )) || { print -u2 "usage: ask <question>"; return 2; }
  _pi_run "$*" | _pi_show
}

# zsh does not reliably look up functions whose names start with "/", so /agent and /fix are
# rewritten into _pi_agent / _pi_fix when you press Enter. The rest of the line is single-quoted
# into one argument, so quotes, ? and * in the prompt are safe.
_pi_accept_line() {
  local b=$BUFFER fn='' rest=''
  case $b in
    /agent|/agent[[:space:]]*) fn=_pi_agent; rest=${b#/agent} ;;
    /fix|/fix[[:space:]]*)     fn=_pi_fix;   rest=${b#/fix} ;;
  esac
  if [[ -n $fn ]]; then
    rest=${rest#"${rest%%[![:space:]]*}"}
    rest=${rest%"${rest##*[![:space:]]}"}
    if [[ -n $rest ]]; then BUFFER="$fn ${(qq)rest}"; else BUFFER=$fn; fi
  fi
  zle _pi_orig_accept_line
}
[[ ${widgets[accept-line]} == user:_pi_accept_line ]] || zle -A accept-line _pi_orig_accept_line   # keep an earlier wrapper
zle -N accept-line _pi_accept_line
# workenv:shell-agent v1 END
