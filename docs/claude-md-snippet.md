# CLAUDE.md snippet for claude-code-remote-terminal

Paste the parts you use into the server's `~/.claude/CLAUDE.md` (or a project's CLAUDE.md) so
Claude knows about these tools. Replace `<projects>`, `<tailnet-host>` and `<sync-dir>` with your
`PROJECTS_DIR`, `TAILNET_HOST` and `LAPTOP_SYNC_DIR`.

---

## Phone environments

The user starts sessions from the Claude phone app in "environments": one
`claude remote-control` server per folder (systemd user unit `claude-rc@<folder>`).
- `cc env ls` lists them; `cc env add <folder>` / `cc env rm <folder>` turns one on/off
  (the name of `<projects>` itself stands for the projects root). `add` also pre-accepts
  workspace trust.
- When the user asks for a new project/environment from the phone: create the folder in
  `<projects>` (`git init` if it's code), then `cc env add <folder>`, and tell them it appears in
  the app's environment list.
- Never `cc env rm` an environment you are running in unless the user asks.

## UI work (the user looks at it on the laptop or phone)

- Web UI / dev server on port N, bound to 127.0.0.1: run `cc serve N`, then
  `mac open https://<tailnet-host>:N/<path>`; it opens in the laptop's browser, and the same https
  address works on the phone. (`mac open http://localhost:N` would open the laptop's own port.)
  Never bind dev servers to 0.0.0.0.
- Something that must run on the laptop (a desktop app's dev build): `cc mac-sync` in the repo
  copies the worktree as it is (uncommitted edits too) to `<sync-dir>/<repo>` on the laptop; a dev
  server running there reloads. Every worktree of a repo syncs into the same laptop folder, so the
  last sync wins.

## The laptop (`mac`)

`mac '<command>'` runs a zsh command on the user's laptop as them (in the same folder relative to
the home folder if it exists there, else in ~); output, stdin and exit code pass through. Use it
for what only the laptop can do: native builds, simulators, the user's files there, opening
things for the user to see.
- `mac --bg '<cmd>'` for anything long-running (dev servers), then `mac logs <id>`, `mac stop <id>`,
  `mac jobs`. Stop your jobs when you're done.
- Write code on the server and get it to the laptop with `cc mac-sync`; don't edit the laptop's
  own checkouts.
- Exit 75 = the laptop is asleep or offline: tell the user, don't retry in a loop. Exit 77 = they
  switched it off (`~/.hf-mac-off` on the laptop).

## Ending and reviving sessions

- `/end` stops the current session (the conversation is kept); `/revive` brings a stopped
  conversation back so it can be continued from the phone.
