#!/bin/bash
# Install the laptop (macOS) side of claude-code-remote-terminal for the current user:
#   mac/bin/hf-bridge, mac/bin/hf-mac-server -> ~/.local/bin/          (symlinks)
#   mac/zsh/claude-remote.zsh               -> ~/.config/zsh/          (symlink; source it from ~/.zshrc)
#   mac/launchd/hf-bridge.plist.in          -> ~/Library/LaunchAgents/<LAUNCHD_LABEL>.plist (filled in)
# An existing symlink is replaced; an existing plist with the same content is left as it is. Any other
# existing file stops the install before anything changes, unless --force: then it is moved aside to
# <name>.before-claude-code-remote-terminal. Nothing is loaded or started; the commands for that are printed.
# Settings (LAUNCHD_LABEL, LAPTOP_PYTHON) come from ~/.config/claude-code-remote-terminal/config.
#
#   mac/install.sh [--dry-run] [--force]
set -euo pipefail

DRY=; FORCE=
for a in "$@"; do
  case $a in
    -n|--dry-run) DRY=1 ;;
    -f|--force) FORCE=1 ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install.sh: unknown option $a (try --help)" >&2; exit 2 ;;
  esac
done

HERE=$(cd "$(dirname "$0")" && pwd -P)
REPO=$(dirname "$HERE")
CONFIG=${CLAUDE_CODE_REMOTE_TERMINAL_CONFIG:-$HOME/.config/claude-code-remote-terminal/config}

if [ -z "$DRY" ] && [ "$(uname -s)" != Darwin ]; then
  echo "install.sh: the laptop side is for macOS (use --dry-run to look)" >&2; exit 1
fi

# cfg KEY DEFAULT: a setting (the last KEY=value line wins), quotes removed, ~ = this home.
cfg() {
  local line val
  if [ -r "$CONFIG" ] && line=$(grep -E "^[[:space:]]*(export[[:space:]]+)?$1=" "$CONFIG" | tail -n 1) && [ -n "$line" ]; then
    val=${line#*=}
    while [ -n "$val" ] && case $val in *[[:space:]]) true ;; *) false ;; esac; do val=${val%?}; done
    case $val in \"*\"|\'*\') [ ${#val} -ge 2 ] && val=${val:1:$((${#val} - 2))} ;; esac
  fi
  [ -n "${val:-}" ] || val=$2   # missing or empty: the default
  case $val in "~") val=$HOME ;; "~/"*) val=$HOME/${val#"~/"} ;; esac
  printf '%s' "$val"
}
[ -r "$CONFIG" ] || echo "note: no $CONFIG yet (copy $REPO/config.example there); using defaults"
LABEL=$(cfg LAUNCHD_LABEL com.example.hf-bridge)
PYTHON=$(cfg LAPTOP_PYTHON /usr/bin/python3)
case $LABEL in ''|*[!A-Za-z0-9._-]*) echo "install.sh: LAUNCHD_LABEL must be letters, digits, . _ -" >&2; exit 1 ;; esac
[ -x "$PYTHON" ] || echo "warning: LAPTOP_PYTHON $PYTHON isn't an executable here"

run() {  # run a command, or print it with --dry-run
  if [ -n "$DRY" ]; then printf '  would run: %s\n' "$*"; else "$@"; fi
}
# a value for the plist: XML-escaped, then escaped for the sed replacement below
xml() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/[|&\\]/\\&/g'; }

PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
NEW_PLIST=$(sed -e "s|@LABEL@|$(xml "$LABEL")|g" -e "s|@PYTHON@|$(xml "$PYTHON")|g" -e "s|@HOME@|$(xml "$HOME")|g" \
  "$HERE/launchd/hf-bridge.plist.in")

SRC=("$HERE/bin/hf-bridge" "$HERE/bin/hf-mac-server" "$HERE/zsh/claude-remote.zsh")
DST=("$HOME/.local/bin/hf-bridge" "$HOME/.local/bin/hf-mac-server" "$HOME/.config/zsh/claude-remote.zsh")

conflicts=()
for dst in "${DST[@]}"; do
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then conflicts+=("$dst"); fi
done
PLIST_STATE=new
if [ -L "$PLIST" ]; then PLIST_STATE=link
elif [ -e "$PLIST" ]; then
  if [ "$(cat "$PLIST")" = "$NEW_PLIST" ]; then PLIST_STATE=same; else PLIST_STATE=differs; conflicts+=("$PLIST"); fi
fi
if [ ${#conflicts[@]} -gt 0 ] && [ -z "$FORCE" ]; then
  echo "install.sh: these exist (not symlinks, or a different plist); nothing was changed:" >&2
  printf '  %s\n' "${conflicts[@]}" >&2
  echo "Move them away yourself, or run again with --force to move them to <name>.before-claude-code-remote-terminal." >&2
  exit 1
fi

move_aside() {
  local bak="$1.before-claude-code-remote-terminal" n=1
  while [ -e "$bak" ] || [ -L "$bak" ]; do bak="$1.before-claude-code-remote-terminal.$n"; n=$((n + 1)); done
  echo "move     $1 -> $bak"
  run mv "$1" "$bak"
}
made=" "
need_dir() {
  local dir
  dir=$(dirname "$1")
  if [ ! -d "$dir" ] && [[ $made != *" $dir "* ]]; then run mkdir -p "$dir"; made="$made$dir "; fi
}

[ -z "$DRY" ] || echo "Dry run: nothing is changed."
for i in 0 1 2; do
  src=${SRC[$i]} dst=${DST[$i]}
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then echo "ok       $dst"; continue; fi
  need_dir "$dst"
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then move_aside "$dst"; fi
  if [ -L "$dst" ]; then echo "relink   $dst -> $src (was -> $(readlink "$dst"))"; else echo "link     $dst -> $src"; fi
  run ln -sfn "$src" "$dst"
done

case $PLIST_STATE in
  same) echo "ok       $PLIST (unchanged)" ;;
  *)
    need_dir "$PLIST"
    [ "$PLIST_STATE" = differs ] && move_aside "$PLIST"
    [ "$PLIST_STATE" = link ] && run rm -f "$PLIST"   # only the symlink itself
    echo "write    $PLIST (label $LABEL, python $PYTHON)"
    if [ -n "$DRY" ]; then printf '%s\n' "$NEW_PLIST" | sed 's/^/  | /'; else printf '%s\n' "$NEW_PLIST" > "$PLIST"; fi ;;
esac

grep -qs 'claude-remote.zsh' "$HOME/.zshrc" || echo "
Add to ~/.zshrc:
  [[ -r ~/.config/zsh/claude-remote.zsh ]] && source ~/.config/zsh/claude-remote.zsh"
cat <<EOF

Start hf-bridge (first time):     launchctl bootstrap gui/\$(id -u) "$PLIST"
Restart it after an update:       launchctl kickstart -k gui/\$(id -u)/$LABEL
Logs: ~/Library/Logs/hf-bridge.log, ~/Library/Logs/hf-mac-server.log, ~/Library/Logs/hf-mac.log
EOF
