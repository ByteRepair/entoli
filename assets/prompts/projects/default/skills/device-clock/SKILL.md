---
name: device-clock
description: Set alarms and timers that ring on the user's device. Load it when the user wants to be woken, or asks for an alarm or a timer, or about the ones they have. For a reminder or work that should come back to this chat, use a trigger instead where you can.
metadata:
  user-invocable: "false"
---
Loading this skill gives you the tools for the clock on the user's device.

- `clock_set_alarm` rings at a time of day, in the device's local time, once or
  on the days it repeats.
- `clock_set_timer` rings once a number of seconds have passed.

They ring on the device and send nothing to this chat, so you are not told when
one goes off. Once one is set, say when it will ring. The device decides what
else you can do: where you have no tool to list or cancel alarms, tell the user
to do it in their clock app.
