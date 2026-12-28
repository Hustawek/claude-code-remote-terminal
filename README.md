# claude-code-remote-terminal

Run [Claude Code](https://docs.claude.com/en/docs/claude-code) on an always-on Linux server and use
it from a Mac laptop and from the Claude phone app, as if it were local.

- **`claude` on the laptop opens a session on the server.** A zsh function replaces the `claude`
  command in interactive shells and connects over mosh or Eternal Terminal. Sessions are Claude
  Code background sessions on the server, so they keep running when the laptop sleeps, the
  network drops or the window closes, and a cut connection comes back to the same session.
- **Pickers.** `claude` alone picks a project folder; `claude resume` lists every conversation
  (running, paused, stopped) with full-text search and a preview; `claude -r <id>` / `-c` open one
  in the current window.
- **Phone environments.** One `claude remote-control` server per project folder, as a systemd user
  unit, so the folder shows up as an environment in the Claude app. `/end` and `/revive` skills
  stop a session or bring a stopped conversation back to the phone.
- **Housekeeping.** A 5-minute timer stops background sessions nobody uses any more (with
  different rules for laptop windows and phone sessions), ends orphaned terminal clients and
  turns off `cc serve` addresses whose dev server has stopped.
- **`mac`: commands on the laptop.** Agents on the server can run a command on the laptop
  (`mac 'xcodebuild ...'`, `mac --bg 'npm run dev'`, `mac open <url>`), with stdin, output and
  exit code passed through. The laptop connects out to the server; nothing listens on the
  laptop's network.
- **Links and logins open on the laptop.** The server's `BROWSER` / `xdg-open` opens links in the
  laptop's browser. A `http://localhost:<port>` link is served over Tailscale first; a login whose
  callback is `localhost:<port>` gets a temporary SSH tunnel so the callback reaches the server.
- **Dev servers over Tailscale.** `cc serve 5173` publishes `127.0.0.1:5173` on the server as
  `https://<server>.<tailnet>.ts.net:5173/`, reachable from the laptop and the phone on your
  tailnet only.
- **Repo sync to the laptop.** `cc mac-sync` mirrors a server worktree into a folder on the laptop,
  for things that must run there (a desktop app's dev build, a simulator).
- **iTerm2 integration.** Tab status dots and notifications ("needs you", "finished") for server
  sessions, the same as for local ones; an optional tab profile while a window shows the server.

Everything here is a set of small scripts (bash, zsh, Python standard library) around Claude Code's
own commands; there is no daemon besides one launchd agent on the laptop.

## How the pieces talk

```
 laptop (macOS)                                         server (Linux)
 ──────────────                                         ──────────────
 zsh `claude` wrapper ──── mosh / et ───────────────▶  cc (session manager) ─▶ claude --bg / attach
            └───────────── ssh (one-shot commands) ─▶  cc run|tag-status|reap-tag, ls <projects>

 hf-bridge (launchd agent)
   ├─ ssh every ~2 s: `cc mac-inbox` ───────────────▶  ~/.cache/cc/mac-inbox/*.json
   │     ◀── requests: sync / status / notify ───────     (written by cc mac-sync, cc status-event)
   ├─ rsync ◀─────────────────────────────────────────  worktree (cc mac-sync)
   ├─ ssh every 15 s: `cc viewing tty=id ...` ──────▶  ~/.cache/cc/viewing.json (read by cc-lifecycle)
   ├─ ssh -R <server>/.cache/cc/mac.sock ◀──────────  `mac` (also used by cc-browser, cc-login-tunnel)
   └─ keeps hf-mac-server running (~/.hf/mac.sock): runs `mac` commands in the GUI session

 phone: Claude app ──── claude.ai ──────────────────▶  claude-rc@<folder>.service (claude remote-control)
 browser (laptop/phone) ── tailnet https ───────────▶  tailscale serve ─▶ 127.0.0.1:<port>
                                                       cc-reap-idle.timer ─▶ cc lifecycle (every 5 min)
```

All connections start on the laptop (ssh, mosh, et) or go through claude.ai and Tailscale. The
server never connects to the laptop: requests for the laptop wait in `~/.cache/cc/mac-inbox` until
hf-bridge collects them, and `mac` reaches the laptop through a Unix socket that hf-bridge's own SSH
connection forwards back. When the laptop sleeps, `mac` says so (exit code 75) instead of hanging.

Folders are matched between the machines by their path relative to the home folder: `~/a/b` on
the laptop is `~/a/b` on the server and the other way round. When the home folders have different
paths, set `LAPTOP_HOME` / `SERVER_HOME` in the config.

## Repository layout

```
config.example          settings, shared by both machines (copy to ~/.config/claude-code-remote-terminal/config)
server/bin/cc           session manager, pickers, phone environments, cc serve, cc mac-sync, hooks
server/bin/cc-sessions  data for the pickers (conversation list, search index, preview, claude.ai titles)
server/bin/cc-lifecycle stops unused background sessions (run by cc lifecycle)
server/bin/cc-browser   BROWSER / xdg-open: open links on the laptop
server/bin/cc-login-tunnel  tunnel a login callback from the laptop to the server
server/bin/cc-claude-wrap   process wrapper for phone environments (survives Claude Code updates)
server/bin/mac          run commands on the laptop
server/systemd/         claude-rc@.service (phone environment), cc-reap-idle.service/.timer
server/claude/skills/   /end and /revive skills for Claude Code
server/install.sh
mac/bin/hf-bridge       launchd agent: inbox polling, sync, iTerm status, `mac` tunnel
mac/rich-tabs           three-line iTerm tabs: on, off, status
mac/bin/hf-mac-server   runs `mac` commands on the laptop (started by hf-bridge)
mac/zsh/claude-remote.zsh   the `claude` wrapper
mac/launchd/hf-bridge.plist.in  launchd agent template (filled in by mac/install.sh)
mac/install.sh
docs/claude-md-snippet.md   instructions for Claude about these tools, for a CLAUDE.md
```

## Requirements

Server (Linux with systemd):

- Claude Code (native install in `~/.local/bin/claude`), logged in, with background sessions
  (`claude --bg`, `claude attach`, `claude agents`) and `claude remote-control`.
- bash 4+, Python 3.9+, `jq`, `fzf`, `tmux`, `less`, `git`, `ss` (iproute2).
- Tailscale, with your user allowed to configure Serve: `sudo tailscale set --operator=$USER`.
- `mosh-server` and/or Eternal Terminal's `etserver`.
- sshd with `StreamLocalBindUnlink yes` (so hf-bridge can re-create the `mac` socket after a
  reconnect) and key login for your user.
- Lingering, so the user units run while you're not logged in: `sudo loginctl enable-linger $USER`.

Laptop (macOS):

- zsh, `ssh` with key login to the server that works without prompts (`ssh -o BatchMode=yes <host> true`),
  ideally a `Host` entry in `~/.ssh/config`.
- `mosh` and/or `et` clients, rsync 3 (`brew install rsync mosh MisterTea/et/et`).
- iTerm2 (for tab status and window tracking; the wrapper itself works in any terminal).
- Python 3.9+ for hf-bridge. The first time hf-bridge reads iTerm, macOS asks for Automation
  permission for that Python binary.

## Install

1. Clone this repository on both machines (any folder; the install scripts link to it, so keep it).
2. On both machines: `mkdir -p ~/.config/claude-code-remote-terminal && cp config.example ~/.config/claude-code-remote-terminal/config`,
   then edit the values (see [Settings](#settings)). The same file works on both machines.
3. Server: `server/install.sh --dry-run` to see what it would do, then `server/install.sh`.
   Then, once: `systemctl --user enable --now cc-reap-idle.timer`.
4. Server, Claude Code settings (`~/.claude/settings.json`):
   - Hooks, so laptop tabs and notifications follow server sessions. Add `cc status-event` (absolute
     path) to these events: `SessionStart`, `SessionEnd`, `UserPromptSubmit`, `PreToolUse`,
     `PostToolUse`, `Notification`, `PermissionRequest`, `Stop`, `StopFailure`, `SubagentStop`:
     ```json
     "hooks": {
       "Stop": [{"hooks": [{"type": "command", "command": "/home/me/.local/bin/cc status-event", "timeout": 10}]}],
       "...": "the same for each event above"
     }
     ```
   - A status line that ends with ` · ` and the first 8 characters of the session id. hf-bridge reads
     it off the iTerm screen to know which session each window shows (`cc viewing`), which
     cc-lifecycle uses to never stop a session that a window still shows. In a status line script:
     ```bash
     sid=$(jq -r '.session_id // empty' <<<"$input" | cut -c1-8)
     [ -n "$sid" ] && out="$out · $sid"
     ```
5. Laptop: `mac/install.sh --dry-run`, then `mac/install.sh`. Add the line it prints to `~/.zshrc`,
   then start the agent with the `launchctl bootstrap ...` command it prints.
6. Test: `claude` in a new laptop terminal opens the folder picker on the server; on the server,
   `mac ping` says `laptop reachable`.

Both install scripts only create symlinks (and the launchd plist). They replace existing symlinks,
and stop without changing anything when a target is a real file or folder, unless you pass
`--force`, which moves such a file to `<name>.before-claude-code-remote-terminal`. Nothing is started or
enabled by them. To update, `git pull`; restart hf-bridge with `launchctl kickstart -k gui/$(id -u)/<label>`.

Phone environments: `cc env add <folder>` on the server (`cc env add <root name>` for the projects
root itself), `cc env ls`, `cc env rm <folder>`. The folder then appears in the Claude app's
environment list.

## Settings

One file, `~/.config/claude-code-remote-terminal/config` (or the path in `$CLAUDE_CODE_REMOTE_TERMINAL_CONFIG`), on
both machines. Lines are `KEY=value`; `#` lines and blank lines are ignored; a value may be quoted;
a value starting with `~` means the home folder of the machine that uses it. The scripts read the
file (they don't `source` it). `cc config` on the server prints the values in effect there.

| Key | Used on | Meaning | Default |
| --- | --- | --- | --- |
| `SERVER_NAME` | both | Name of the server in messages, window titles, notifications, folder cache | `server` |
| `SERVER_SSH_HOST` | both | Host name the laptop uses for ssh / et / mosh (an `~/.ssh/config` alias works) | `SERVER_NAME` |
| `TAILNET_HOST` | server | The server's Tailscale MagicDNS name, for `cc serve` and opened localhost links | none (needed for `cc serve`) |
| `PROJECTS_DIR` | both | Folder on the server whose subfolders are the projects; its own name stands for the root (`cc env add <name>`) | `~/projects` |
| `LAPTOP_SYNC_DIR` | both | Folder on the laptop that `cc mac-sync` copies repos into | `~/remote-sync` |
| `LAPTOP_HOME` | server | The laptop's home folder, if its path differs from the server's | the server's home |
| `SERVER_HOME` | laptop | The server's home folder, if its path differs from the laptop's | the laptop's home |
| `TRANSPORT` | laptop | `mosh` or `et` for `claude` (`claude --et ...` forces et once) | `mosh` |
| `ET_PORT` | laptop | Eternal Terminal port on the server | `2022` |
| `MOSH_SERVER_IP` | laptop | Address mosh-server binds to (`mosh-server new -i ...`), e.g. the server's Tailscale IP | empty: mosh's default |
| `ITERM_APP` | laptop | iTerm2 app bundle (for its `it2` and `cc-status` helpers) | `/Applications/iTerm.app` |
| `ITERM_TAB_PROFILE` | laptop | iTerm2 profile for a tab while it shows a server session | empty: unchanged |
| `ITERM_USER_VAR` | laptop | iTerm2 user variable with the connection state (for a status bar component); hf-bridge also finds server windows by it | `ccremote` |
| `RICH_TABS` | laptop | Send each tab its session's folder, status and activity for rich tabs (`mac/rich-tabs on`); `no` turns it off | `yes` |
| `LAPTOP_PYTHON` | laptop | Python that runs hf-bridge and hf-mac-server | `/usr/bin/python3` |
| `RSYNC` | laptop | rsync 3 binary for `cc mac-sync` | `/opt/homebrew/bin/rsync` |
| `LAUNCHD_LABEL` | laptop | Label (and plist name) of the hf-bridge agent | `com.example.hf-bridge` |

The wrapper reads the file when `~/.zshrc` sources it, so open a new terminal after a change;
restart hf-bridge for its settings.

Optional three-line tabs (session name / folder and status / what it is doing or asking), iTerm2 3.7.10+
with its Python API enabled:

```
mac/rich-tabs on              # tab list on the left, 220 points wide
mac/rich-tabs on --bar top    # keep the tab bar on top
mac/rich-tabs off             # your previous tab settings again
```

Open windows change right away. Run it again if a tab uses a profile it didn't have open before; the tab bar
position applies to all windows.
`RICH_TABS=no` in the config stops the updates.

An optional tab icon for server sessions: save this as
`~/Library/Application Support/iTerm2/DynamicProfiles/claude-remote.json` and set
`ITERM_TAB_PROFILE=claude-remote`:

```json
{"Profiles": [{"Name": "claude-remote", "Guid": "claude-remote-profile",
  "Dynamic Profile Parent Name": "Default", "Icon": 2, "Custom Icon Path": "/path/to/icon.png"}]}
```

## Commands

On the laptop (`claude` in an interactive zsh):

```
claude                  folder picker on the server, then a new session there
claude <folder>         new session in <PROJECTS_DIR>/<folder>
claude resume [folder]  picker over all conversations (● running, ◐ paused, ○ stopped);
                        type to search, ctrl-o full screen, ctrl-x stop a running session
claude agents           Claude Code's agent view on the server
claude -r <id> / -c     open that conversation / the newest one for this folder
claude -p ... / mcp ... run on the server and print (pipes work)
claude [flags] "prompt" new background session with those flags
claude local [args]     the laptop's own Claude Code
claude --et ...         any of the above over Eternal Terminal
```

On the server (`cc`, `mac`, also for Claude itself, see `docs/claude-md-snippet.md`):

```
cc env ls | add <folder> | rm <folder>    phone environments
cc serve <port> | off <port> | ls         publish 127.0.0.1:<port> on the tailnet
cc mac-sync [dir]                         mirror this git worktree to the laptop
cc revive [id] / cc end-self              behind the /revive and /end skills
cc config [KEY]                           settings in effect
mac '<command>' | mac --bg '<command>' | mac jobs | mac logs <id> | mac stop <id> | mac ping
```

## Files and state

- Server: `~/.cache/cc/` (window tags, laptop inbox, picker search index, lifecycle state and log,
  `mac.sock`). Housekeeping log: `~/.cache/cc/lifecycle.log`.
- Laptop: `~/.hf/` (`mac.sock`, background jobs of `mac --bg`), logs in `~/Library/Logs/`
  (`hf-bridge.log`, `hf-mac-server.log`, and `hf-mac.log` with one line per `mac` command),
  `~/.cache/<SERVER_NAME>-claude-folders` (folder completion for `claude <TAB>`).

## Security notes

- `mac` gives the server's agents a full shell on the laptop as your user, with no command
  filtering. Create `~/.hf-mac-off` on the laptop to refuse every request (exit code 77);
  delete it to allow them again.
- The `mac` sockets are mode 0600 on both machines; the laptop opens no network port.
- `cc serve` publishes on your tailnet only (Tailscale Serve, not Funnel). Keep dev servers bound
  to 127.0.0.1.
- `cc-sessions refresh` reads phone session titles from claude.ai with the local Claude Code login
  (`~/.claude/.credentials.json`, read-only; it never refreshes the token). This uses an internal
  endpoint that Claude Code itself uses, so it may stop working after an update; the picker then
  just shows those sessions without their claude.ai title.
- `cc mac-sync` mirrors with `rsync --delete` into `<LAPTOP_SYNC_DIR>/<repo>`; hf-bridge only
  accepts source paths under the server's `PROJECTS_DIR`.

## Uninstall

Server: `systemctl --user disable --now cc-reap-idle.timer`, `cc env rm` each environment, then
remove the symlinks the install created (`~/.local/bin/{cc,cc-*,mac,xdg-open}`,
`~/.config/systemd/user/{claude-rc@.service,cc-reap-idle.*}`, `~/.claude/skills/{end,revive}`) and
the hooks. Laptop: `launchctl bootout gui/$(id -u)/<label>`, remove the plist, the symlinks in
`~/.local/bin` and `~/.config/zsh`, and the `source` line in `~/.zshrc`.

## License

MIT, see [LICENSE](LICENSE).
