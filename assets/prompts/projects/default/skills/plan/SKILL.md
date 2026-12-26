---
name: plan
description: Pause, resume or clear the chat's plan, which the agent works through task by task; nothing in this note is sent to a model
metadata:
  invocation: callback
  argument-hint: "pause | resume | clear"
---
A plan is `PLAN.md` in this chat's workspace: the agent records the tasks,
you approve them with Go on `present_plan`, and it works through them one at a
time, told what is left whenever it stops with tasks open. The tasks are the
file's; the state — active, paused, done or cleared — is in the log. A chat
has one goal or plan at a time: Go replaces a goal, and a `/goal` replaces the
plan.

- `/plan` alone says where the plan stands.
- `/plan pause` stops that reminder; the plan and its file are kept. It works
  while a turn is running, and takes effect at the agent's next stop.
- `/plan resume` resumes a paused plan: the reminder is back, and the agent
  carries on with the work.
- `/plan clear` ends the plan's state; `cancel`, `stop`, `off`, `reset`, `none`
  too. `PLAN.md` is left as it was.
