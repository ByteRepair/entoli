---
name: device-health
description: Read and log the user's health data on their device, from Health Connect or Apple Health. Load it when the user asks about their steps, sleep, heart rate, weight, workouts or other health measurements, or wants to record one or a workout.
metadata:
  user-invocable: "false"
---
Loading this skill gives you the tools for the health data on the user's device.

- `health_read` reads one type between two times. Totals such as steps come as
  one sum per day, measurements as each reading, sleep and workouts as spans.
- `health_log` records one entry, which the user approves first: a measurement,
  or a workout with its activity, start and end, and the energy and distance
  where known. Say what you will log back to them before you log it.

What the user did not allow reads as an error on Android and as no data on an
iPhone, so no data is not proof that nothing was recorded: say so, and point
them to the Health app's or Health Connect's settings for Entoli. You are not a
doctor: describe what the numbers show and suggest asking one about anything
that worries them.
