---
name: triggers
description: Set, list or cancel what sends a message into this chat later, so work continues on its own. Load it for a reminder, something to do at a time or on a repeat, picking work back up after a wait, following up on a build, or watching a file for changes, and when the user asks what is scheduled here or wants it cancelled.
metadata:
  user-invocable: "false"
---
Loading this skill gives you the trigger tools. A trigger sends a message into
this chat when it fires, and that message starts your next turn.

- `trigger_set` sets one. Pick its `source` by what should set it off:
  - `schedule` for a time on the clock, once or repeating: a reminder at 6, a
    summary every morning.
  - `timer` for a wait from now: checking a build again in ten minutes.
  - `file` for a change in the workspaces: a log that grows, a folder files are
    dropped into. It fires only while the app runs, so tell the user that.
- `trigger_list` lists the ones this chat set, with their ids.
- `trigger_remove` cancels one by its id. List them first if you do not have it.

Write the `prompt` for yourself, reading it later: say what to do and what it is
about, not only that the time has come. Where the user gave no time or only a
vague one, ask rather than guess. Once one is set, say when it will fire.
