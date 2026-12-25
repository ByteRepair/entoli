---
name: plan
description: Pause, resume or clear the chat's plan (PLAN.md), which the agent works through task by task; nothing in this note is sent to a model
metadata:
  invocation: callback
  argument-hint: "pause | resume | clear"
---
A plan is `PLAN.md` in this chat's workspace: the agent records the tasks,
you approve them with Go on `present_plan`, and it works through them one at a
time. While a task is in progress the agent is told what is left whenever it
tries to stop, so the work reaches the end of the plan. The tasks are the
file's; the plan's state — active, paused, done — is kept in the log.

- `/plan` alone says where the plan stands.
- `/plan pause` stops that reminder; the plan and its file are kept. It works
  while a turn is running, and takes effect at the agent's next stop.
- `/plan resume` turns the reminder back on and carries on with the work.
- `/plan clear` ends the plan's state. `cancel`, `stop`, `off`, `reset` and
  `none` do the same. `PLAN.md` is left as it was, so you can read it or start
  a new plan from it.
