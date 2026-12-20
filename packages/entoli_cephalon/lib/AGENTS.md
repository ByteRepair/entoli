# Cephalon

Cephalon is a model working the user's desktop as they would, while they
talk to it: it sees the screen and drives the real pointer and keyboard.
It is voice mode with work lent to it, not a second agent. Driving the
desktop (Chat menu, or the shortcut, `ctrl+alt+space` by default) opens a
voice session on the selected chat whose style is `TalkStyle.desk`, and
makes the window a bar; Done in the dock ends both.

## Two drivers, one contract

What a voice session is lent is a `LiveWork` (`model/live_voice.dart`):
instructions, tools (`LiveTool`) and sight (`LiveSight`). `LiveDialogue`
begins and ends it with the session; the session declares the tools beside
its own and shows what the sight sees. Both drivers are sessions voice mode
already had, taught this:

- **Screenshots** (`ComposedSession`, voice mode's conversation style): a
  chat model is asked with the latest picture alone, the ones before
  dropped, and a lent tool's answer is an ask of its own, so it works a
  picture at a time until it answers without a call. It speaks and hears
  through voice mode's engines. At 400k characters the conversation starts
  over, the user's words replayed.
- **Live video** (`GeminiLiveSession`, `RealtimeSession`): Gemini is sent a
  frame every second (one unchanged is skipped) under a sliding context
  window; OpenAI's Realtime takes pictures, not video, so it is shown one at
  open and with each tool result. `LiveSession.watches` says which kind it
  is, and the desk words its prompt and replies by it: video carries no
  words, so watching, what a picture's caption says (the focused element,
  the display layout, the status block, the notices) goes with each tool
  answer instead.

## The desk

`Desk` (`entoli_core/lib/agent/desktop/`) is the work: the one tool,
`desktop`, takes a reply of commands, one a line, as SkyDive's spec has
them (`CommandParser`, each command a `DeskCommand` that runs itself
against `DeskHands`). What holds every reply:

- **A picture first.** A reply with no picture seen, or sent after the
  user's own input, is skipped as `stale_context`.
- **The user comes first.** Their pointer or keyboard skips the rest of a
  running reply as `user_input`, lets go of everything held, and the next
  picture says so.
- **The safety check, not approvals.** A reply's actions, each with the
  element it lands on, go to master's permission classifier under the
  tool name `desktop` (`ClassifierSafety`); a refusal blocks the reply with
  the reason, and no classifier lets it pass. Nothing asks per click.
- **`confirm`** points at a control and waits: Tab or the time running out
  clicks it, Escape cancels; the watcher keeps both keys from the apps.
  Replies run one after another, but one holding `confirm.cancel` reaches
  the confirm the reply before is waiting in.
- **Drawing** (`drawing.dart`): shapes, labels and a dimmed background,
  for showing the user something. `Drawing` holds them, a mark with an id
  replacing its namesake, and the host draws the whole set on a panel over
  each display, out of capture.

The picture is the active display large with a thumbnail of each other one
beside it, the mouse's outlined in red; a click on a thumbnail looks at that
display. The model's cursor is a blue arrow, drawn over the real pointer
and into every picture, the system cursor left out of capture.

## The macOS half

`darwin/` is the plugin, over Pigeon (`pigeons/cephalon.dart`): capture
through ScreenCaptureKit with Entoli's windows excluded, input as Core
Graphics events marked so the event tap (`Watcher`) can tell them from the
user's, accessibility for the focused element and what is under a point,
the Carbon hotkey, and the main window as a chromeless floating bar.
Nothing else implements `DesktopHost`: on Linux and Windows
`desktopHostProvider` stays unavailable and the action says so.
