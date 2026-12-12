#!/usr/bin/env bash
# Install the server side of claude-code-remote-terminal for the current user by symlinking this checkout:
#   server/bin/*             -> ~/.local/bin/   (plus ~/.local/bin/xdg-open -> cc-browser)
#   server/systemd/*         -> ~/.config/systemd/user/   (then systemctl --user daemon-reload)
#   server/claude/skills/*   -> ~/.claude/skills/   (/end and /revive)
# An existing symlink is replaced. An existing file or folder is left alone and the install stops
# before changing anything, unless --force: then it is moved aside to <name>.before-claude-code-remote-terminal.
# Nothing is enabled or started; the steps for that are printed at the end.
#
#   server/install.sh [--dry-run] [--force]
set -euo pipefail

DRY=; FORCE=
for a in "$@"; do
  case $a in
    -n|--dry-run) DRY=1 ;;
    -f|--force) FORCE=1 ;;
    -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install.sh: unknown option $a (try --help)" >&2; exit 2 ;;
  esac
done

HERE=$(cd "$(dirname "$0")" && pwd -P)
REPO=$(dirname "$HERE")
CONFIG=${CLAUDE_CODE_REMOTE_TERMINAL_CONFIG:-$HOME/.config/claude-code-remote-terminal/config}

if [ -z "$DRY" ] && [ "$(uname -s)" != Linux ]; then
  echo "install.sh: the server side is for Linux with systemd (use --dry-run to look)" >&2; exit 1
fi

run() {  # run a command, or print it with --dry-run
  if [ -n "$DRY" ]; then printf '  would run: %s\n' "$*"; else "$@"; fi
}

# The plan: SRC[i] is linked at DST[i].
SRC=(); DST=()
plan() { SRC+=("$1"); DST+=("$2"); }
for f in "$HERE"/bin/*; do plan "$f" "$HOME/.local/bin/$(basename "$f")"; done
plan "$HERE/bin/cc-browser" "$HOME/.local/bin/xdg-open"
for f in "$HERE"/systemd/*; do plan "$f" "$HOME/.config/systemd/user/$(basename "$f")"; done
for f in "$HERE"/claude/skills/*; do plan "$f" "$HOME/.claude/skills/$(basename "$f")"; done

# First pass: find targets that are real files or folders.
conflicts=()
for dst in "${DST[@]}"; do
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then conflicts+=("$dst"); fi
done
if [ ${#conflicts[@]} -gt 0 ] && [ -z "$FORCE" ]; then
  echo "install.sh: these exist and are not symlinks; nothing was changed:" >&2
  printf '  %s\n' "${conflicts[@]}" >&2
  echo "Move them away yourself, or run again with --force to move them to <name>.before-claude-code-remote-terminal." >&2
  exit 1
fi

[ -z "$DRY" ] || echo "Dry run: nothing is changed."
made=()
for i in "${!DST[@]}"; do
  src=${SRC[$i]} dst=${DST[$i]}
  if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then
    echo "ok       $dst"
    continue
  fi
  dir=$(dirname "$dst")
  if [ ! -d "$dir" ] && [[ " ${made[*]-} " != *" $dir "* ]]; then run mkdir -p "$dir"; made+=("$dir"); fi
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then
    bak="$dst.before-claude-code-remote-terminal"
    n=1; while [ -e "$bak" ] || [ -L "$bak" ]; do bak="$dst.before-claude-code-remote-terminal.$n"; n=$((n + 1)); done
    echo "move     $dst -> $bak"
    run mv "$dst" "$bak"
  fi
  if [ -L "$dst" ]; then echo "relink   $dst -> $src (was -> $(readlink "$dst"))"; else echo "link     $dst -> $src"; fi
  run ln -sfn "$src" "$dst"
done

for d in "$HOME"/.config/systemd/user/cc-reap-idle.service.d "$HOME"/.config/systemd/user/cc-reap-idle.timer.d \
         "$HOME"/.config/systemd/user/claude-rc@.service.d; do
  [ -d "$d" ] && echo "note: $d exists; its drop-ins still override parts of the unit"
done

if command -v systemctl >/dev/null 2>&1; then
  run systemctl --user daemon-reload
fi

[ -r "$CONFIG" ] || echo "
Settings: copy $REPO/config.example to $CONFIG and fill it in."
cat <<EOF

Next steps (once):
  systemctl --user enable --now cc-reap-idle.timer     # session housekeeping every 5 minutes
  cc env add <folder>                                  # a phone environment (claude-rc@<folder>)
  Hooks, status line and lingering (units running while you're logged out): see $REPO/README.md
EOF
