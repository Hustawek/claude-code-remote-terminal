---
name: revive
description: Bring a stopped conversation back so it can be continued from the phone app. Lists recent stopped sessions to pick from.
disable-model-invocation: true
---

The user wants to continue a stopped conversation (usually from the phone, which can't wake stopped sessions itself).

1. Run `"$HOME/.local/bin/cc" revive` with the Bash tool. It prints the newest stopped conversations, one JSON object
   per line (`title`, `folder`, `ended_in`, `age`, `sessionId`, `open_elsewhere`).
   If the user already named which one (e.g. "/revive the settings page one"), pick the matching entry yourself;
   if more than one could match, ask.
2. Otherwise ask with AskUserQuestion: the 4 newest as options, label = title (shortened), description =
   folder + ended_in + age. The user can type another one via "Other".
3. If `open_elsewhere` is true, warn that it was written to in the last 2 minutes and may still be open on the laptop,
   and ask before continuing.
4. Run `"$HOME/.local/bin/cc" revive <sessionId>` for the chosen one.
5. Reply in one or two lines: it now runs on the server and appears in the app's session list in a few seconds as a
   new entry, with its full history; continue there. This session can be ended.

Don't read or summarize the revived conversation unless asked.
