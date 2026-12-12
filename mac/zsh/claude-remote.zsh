# claude-code-remote-terminal: the `claude` command on the laptop runs Claude Code on the server, over mosh
# (UDP; sends only the newest screen, so a lossy link skips stale frames instead of queueing them) or
# Eternal Terminal (TRANSPORT in the config; `claude --et …` uses et for one call).
# `claude local ...` runs the laptop's own CLI.
# Source this from ~/.zshrc. Interactive shells only: scripts keep calling the real local binary.
# Settings: ~/.config/claude-code-remote-terminal/config (see config.example), read when this file is sourced.
#   claude                 folder picker on the server
#   claude <folder>        new session in <PROJECTS_DIR>/<folder> on the server
#   claude resume [folder] picker over all conversations (● running, ◐ paused, ○ stopped)
#   claude <folder> resume same as claude resume <folder>
#   claude agents          built-in agent view on the server
#   claude local [args]    local CLI; `claude local resume` = local --resume picker
#   claude --et …          any of the above over Eternal Terminal instead of mosh
# Everything else goes to the server too, carrying the current folder ($PWD; the server falls back to
# PROJECTS_DIR when that folder doesn't exist there):
#   claude -r|--resume [id], -c|--continue   open that conversation in this window (cc open / continue)
#   claude -p …, --version, --help, mcp, plugin, doctor, update, …   run there and print (over ssh, pipes work)
#   claude [flags] ["a prompt"]   a new background session with those flags/prompt (cc start)

# KEY=value lines; read, not sourced, so nothing but the _CLAUDE_* variables lands in this shell.
typeset -gA _CLAUDE_CFG
_claude_read_config() {
  emulate -L zsh
  local f=${CLAUDE_CODE_REMOTE_TERMINAL_CONFIG:-$HOME/.config/claude-code-remote-terminal/config} line val
  local -a match mbegin mend
  _CLAUDE_CFG=()
  [[ -r $f ]] || return 0
  while IFS= read -r line || [[ -n $line ]]; do
    [[ $line =~ '^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=(.*)$' ]] || continue
    val=$match[3]
    while [[ $val == *[[:space:]] ]]; do val=${val%?}; done
    [[ ${#val} -ge 2 && ( $val == \"*\" || $val == \'*\' ) ]] && val=${val[2,-2]}
    _CLAUDE_CFG[$match[2]]=$val
  done < $f
}
_claude_read_config
# a leading ~ in a setting is this laptop's home
_claude_home_path() { [[ $1 == '~' || $1 == '~/'* ]] && print -r -- "$HOME${1#\~}" || print -r -- "$1"; }

_CLAUDE_NAME=${_CLAUDE_CFG[SERVER_NAME]:-server}               # display name
_CLAUDE_HOST=${_CLAUDE_CFG[SERVER_SSH_HOST]:-$_CLAUDE_NAME}    # ssh / et / mosh host
_CLAUDE_ET_PORT=${_CLAUDE_CFG[ET_PORT]:-2022}
_CLAUDE_TS_IP=${_CLAUDE_CFG[MOSH_SERVER_IP]-}                 # empty: mosh-server binds as it likes
_CLAUDE_VIA=${_CLAUDE_CFG[TRANSPORT]:-mosh}                    # `claude --et …` sets et for that one call
_CLAUDE_PROJECTS=${_CLAUDE_CFG[PROJECTS_DIR]:-'~/projects'}    # as written: expanded by the server's shell
_CLAUDE_IT2=$(_claude_home_path "${_CLAUDE_CFG[ITERM_APP]:-/Applications/iTerm.app}")/Contents/Resources/utilities/it2
_CLAUDE_PROFILE=${_CLAUDE_CFG[ITERM_TAB_PROFILE]-}            # empty: never change the tab's profile
_CLAUDE_USER_VAR=${_CLAUDE_CFG[ITERM_USER_VAR]-ccremote}      # empty: no iTerm user variable
_CLAUDE_FOLDER_CACHE=$HOME/.cache/${_CLAUDE_NAME}-claude-folders

# CC_ITERM tells the server which iTerm tab shows the session (tab status via hf-bridge + cc-status).
# Window title, plus the iTerm2 user variable ITERM_USER_VAR (shown by a status bar component: \(user.<name>)).
# Tab icon: the ITERM_TAB_PROFILE profile (e.g. a dynamic profile with its own icon) while a session runs there.
# Via iTerm's API (it2): iTerm ignores the SetProfile escape code.
_claude_profile() {
  [[ -n $_CLAUDE_PROFILE && $TERM_PROGRAM == iTerm.app && -n ${TERM_SESSION_ID:-} ]] || return 0
  "$_CLAUDE_IT2" profile apply "$2" -s "${TERM_SESSION_ID#*:}" >/dev/null 2>&1 &!
}

# Under mosh the tab title is Claude's own (session name, e.g. "✳ title-probe", sent on attach and passed
# through by mosh), so only clear it here; the status bar variable still gets the wrapper's text.
_claude_title() {
  [[ $_CLAUDE_VIA == mosh && -n $2 ]] || printf '\e]0;%s\a' "$2" > "$1" 2>/dev/null
  [[ -n $_CLAUDE_USER_VAR && $TERM_PROGRAM == iTerm.app ]] && printf '\e]1337;SetUserVar=%s=%s\a' "$_CLAUDE_USER_VAR" "$(printf '%s' "$2" | base64)" > "$1" 2>/dev/null
}

# Connection watcher: window title + iTerm2 status bar on every state change.
# Also ends the server-side client once the window's shell is gone (window closed); sleep/network loss keeps it.
# Under mosh it only does that: mosh shows its own "Last contact" banner, and probing ET's port every 3 s
# would just add traffic to a bad link.
_claude_watch() {
  local tty=$1 label=$2 shell_pid=$3 tag=$4 state=up
  trap '' HUP
  _claude_title "$tty" "● $_CLAUDE_NAME · $label"
  while sleep 3; do
    if ! kill -0 $shell_pid 2>/dev/null; then
      ssh -o BatchMode=yes -o ConnectTimeout=10 $_CLAUDE_HOST "cc reap-tag $tag" >/dev/null 2>&1
      return
    fi
    [[ $_CLAUDE_VIA == et ]] || continue
    if nc -z -G 2 "$_CLAUDE_HOST" "$_CLAUDE_ET_PORT" >/dev/null 2>&1; then
      if [[ $state == down ]]; then
        state=up
        _claude_title "$tty" "● $_CLAUDE_NAME · $label"
      fi
    elif [[ $state == up ]]; then
      state=down
      _claude_title "$tty" "○ DISCONNECTED — reconnecting… · $label"
    fi
  done
}

# Run one shell command line on the server in this terminal, over mosh or Eternal Terminal.
_claude_connect() {
  if [[ $_CLAUDE_VIA == et ]]; then
    ET_NO_TELEMETRY=1 et -c "$1" "$_CLAUDE_HOST:$_CLAUDE_ET_PORT"
  elif [[ -n $_CLAUDE_TS_IP ]]; then
    MOSH_TITLE_NOPREFIX=1 mosh --predict=adaptive --server="mosh-server new -i $_CLAUDE_TS_IP" "$_CLAUDE_HOST" -- bash -c "$1"
  else
    MOSH_TITLE_NOPREFIX=1 mosh --predict=adaptive "$_CLAUDE_HOST" -- bash -c "$1"
  fi
}

_claude_remote() {
  setopt localoptions localtraps
  local cmd=$1 label=$2 tag="mac-$$-$RANDOM" tty watcher st waiting=
  tty=$(tty)
  _claude_watch "$tty" "$label" $$ "$tag" &!
  watcher=$!
  _claude_profile "$tty" "$_CLAUDE_PROFILE"
  trap 'kill $watcher 2>/dev/null; _claude_title "$tty" ""; _claude_profile "$tty" "${ITERM_PROFILE:-Default}"; return 130' INT
  _claude_connect "CC_TAG=$tag CC_ITERM=${TERM_SESSION_ID:-} exec cc $cmd"
  # Connection cut (ET restarted by an update, reboot; mosh quit with Ctrl-^ .)? Come back to the same session instead of ending.
  # cc tag-status says "done" after a normal exit; Ctrl-C stops waiting.
  while :; do
    st=$(ssh -o BatchMode=yes -o ConnectTimeout=5 $_CLAUDE_HOST "cc tag-status $tag" 2>/dev/null) || st=unreachable
    [[ $st == done ]] && break
    if [[ $st == unreachable ]]; then
      [[ -n $waiting ]] || printf '\n\e[2m%s unreachable, waiting to reconnect… (Ctrl-C to stop)\e[0m\n' "$_CLAUDE_NAME"
      waiting=1; sleep 5; continue
    fi
    printf '\n\e[2mConnection to %s was cut, reconnecting to the same session…\e[0m\n' "$_CLAUDE_NAME"
    waiting=
    _claude_connect "CC_TAG=$tag CC_ITERM=${TERM_SESSION_ID:-} exec cc reattach $tag"
  done
  kill $watcher 2>/dev/null
  _claude_title "$tty" ""
  _claude_profile "$tty" "${ITERM_PROFILE:-Default}"
  ( ssh -o ConnectTimeout=5 -o BatchMode=yes $_CLAUDE_HOST "ls -1 $_CLAUDE_PROJECTS" > "$_CLAUDE_FOLDER_CACHE.tmp" 2>/dev/null \
      && mv "$_CLAUDE_FOLDER_CACHE.tmp" "$_CLAUDE_FOLDER_CACHE" & ) 2>/dev/null
}

# Claude CLI subcommands that print and exit (or run their own small UI): run on the server over ssh.
_CLAUDE_RUN_SUBCOMMANDS=(mcp plugin plugins doctor update install config auth login logout setup-token
  migrate-installer logs stop rm respawn daemon)

# Print-and-exit commands: ssh keeps stdin/stdout usable for pipes (`git diff | claude -p "review"`);
# a tty only when this shell has one on both ends.
_claude_run() {
  local -a tflag=(-T)
  [[ -t 0 && -t 1 ]] && tflag=(-t)
  ssh $tflag -o ConnectTimeout=10 $_CLAUDE_HOST "cc run ${(q)PWD} ${(j: :)${(q)@}}"
}

# `claude -<flags> …`: resume/continue open a conversation in this window, print-and-exit flags run
# there, anything else starts a background session with those flags.
_claude_flags() {
  local a i id
  for (( i = 1; i <= $#; i++ )); do
    a=${@[i]}
    case $a in
      -p|--print|-v|--version|-h|--help) _claude_run "$@"; return ;;
      -r|--resume)
        id=${@[i+1]:-}
        if [[ -z $id || $id == -* ]]; then _claude_remote "resume" "resume"; return; fi
        _claude_remote "open ${(q)PWD} ${(q)id} ${(j: :)${(q)@[1,i-1]}} ${(j: :)${(q)@[i+2,-1]}}" "resume ${id:0:8}"
        return ;;
      --resume=*)
        id=${a#--resume=}
        _claude_remote "open ${(q)PWD} ${(q)id} ${(j: :)${(q)@[1,i-1]}} ${(j: :)${(q)@[i+1,-1]}}" "resume ${id:0:8}"
        return ;;
      -c|--continue)
        _claude_remote "continue ${(q)PWD} ${(j: :)${(q)@[1,i-1]}} ${(j: :)${(q)@[i+1,-1]}}" "continue ${PWD:t}"
        return ;;
    esac
  done
  _claude_remote "start ${(q)PWD} ${(j: :)${(q)@}}" "claude $*"
}

claude() {
  local _CLAUDE_VIA=$_CLAUDE_VIA   # dynamic scope: the helpers (and the watcher) see this call's value
  if [[ ${1:-} == --et ]]; then _CLAUDE_VIA=et; shift; fi
  case "${1:-}" in
    local)
      shift
      if [[ "${1:-}" == resume ]]; then shift; command claude --resume "$@"; else command claude "$@"; fi ;;
    resume) _claude_remote "resume ${(q)${2:-}}" "resume${2:+ $2}" ;;
    agents) _claude_remote "agents" "agents" ;;
    "")     _claude_remote "pick" "claude" ;;
    -*)     _claude_flags "$@" ;;
    *)      if (( ${_CLAUDE_RUN_SUBCOMMANDS[(Ie)$1]} )); then _claude_run "$@"
            elif [[ $1 == *[[:space:]]* ]]; then _claude_flags "$@"   # a prompt: claude "fix the bug"
            elif [[ "${2:-}" == resume ]]; then _claude_remote "resume ${(q)1}" "resume $1"
            else _claude_remote "new ${(q)1}" "$1"; fi ;;
  esac
}

_claude_complete() {
  local -a folders
  [[ -r $_CLAUDE_FOLDER_CACHE ]] && folders=(${(f)"$(<$_CLAUDE_FOLDER_CACHE)"})
  if (( CURRENT == 2 )); then
    compadd -- local resume agents $folders
  elif (( CURRENT == 3 )) && [[ ${words[2]} == resume ]]; then
    compadd -- $folders
  fi
}
compdef _claude_complete claude
