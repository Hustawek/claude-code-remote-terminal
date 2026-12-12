---
name: end
description: Stop this session (works for phone sessions, where /stop isn't available). The conversation is kept.
disable-model-invocation: true
---

The user wants to end this session now. Do nothing else first: no summary, no cleanup.

1. Run exactly `"$HOME/.local/bin/cc" end-self` with the Bash tool.
2. Reply with one short line, e.g. "Stopping this session. The conversation is saved; resume it from the laptop with `claude resume`."

If `cc end-self` fails, show its error and stop.
