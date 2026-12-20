# Cephalon

Desktop control: a model sees the screen and acts on it through a ghost cursor
the user can watch. The user starts it from the button beside voice; the main
window becomes a bar at the bottom of the screen showing voice mode's dock
(`VoiceDock`, the app's `CephalonBar`), whose Done ends it, and everything the model does or says lands in the chat as ordinary exchanges.

The ports are the core's `model/cephalon/`: `DesktopHost` (displays, pictures,
frames, actions), `CephalonWindow` (the bar), `CephalonHotkey` and
`CephalonDriver`. This package is their implementations, behind
`entoli_cephalon.dart`: `platformCephalon`, which the app's root calls once and
which is null where there is no desktop to drive, and `CephalonDrivers`, which
makes either driver.

## A session is voice mode's

Cephalon has no session of its own: it plugs into voice mode's (see "How a
session talks" in `packages/entoli_app/lib/ui/voice/AGENTS.md`). What is its
own is three things:

- `DriveStyle`, a `SessionStyle` beside voice mode's `TalkStyle`s: the model it
  drives with and the driver over it.
- `CephalonDialogue`, a `SessionDialogue` beside `LiveDialogue`: the action waiting on an approval, and `CephalonDesktop`, the bar and
  the shortcut held while it is on.
- `CephalonDriver`, a `LiveSession` that drives the desktop. `DriverReports`
  gathers what a driver says and does into one answer to what was asked, which
  lands as the driver rests. After a hand-off it waits for what came of it, and
  has no words of its own: the hand-off's turn said them.

## Two drivers, one executor

Settings > Cephalon picks a style, the way Settings > Voice picks engines:

- **Screenshot** (`ScreenshotDriver`, the default): any chat model that reads
  images. Each step captures a picture, sends it with the status block of the
  last results, and streams the reply through `CommandParser` into the
  executor, one line per command. A provider failure that may pass gets the
  retry rounds a chat's turn does (`RetryPolicy`), each with a new picture. It
  ends on `finish`, Stop or the step limit. It hears through `Ears`, over
  whatever dictation listens with; a microphone that cannot be had mutes the
  session rather than ending it.
- **Live video** (`LiveVideoDriver`): a `DesktopVideoModel` over voice mode's
  `GeminiLiveSession`, given the desktop as video and tools of its own.
  JPEG frames go up as video at most once a second, with the microphone; the
  model acts through the `desktop` function call. Live models answer in audio
  only, so the driver asks for audio with its transcript and reads the
  transcript; the audio is not played, since the desktops cancel no echo and
  the model would hear itself. The frame feed ending, as when the user stops
  sharing the screen, ends the session.

Both share `CephalonExecutor`, which runs commands on the host, keeps what is
held so Stop can let go, and asks for approval. The command language and the
prompt are in `command/` and `prompt.dart`.

## Answering a prompt

What waits on the user, an action of Cephalon's own (`ActionPrompt`) or a
hand-off's permission or question, is answered by speaking: the bar is the
dock alone. **The bar never takes the focus to ask** (`CephalonWindow.reveal`):
that closes the menu or search field being acted on. It opens listening, as
voice mode does, unless touch to speak is on.

`CephalonDriver.ask` gives the driver the prompt, and the answer comes back as
voice mode's `PromptAnswered`, checked by the same `VoicePrompts`:

- **Live video**: the model that watches hears it. It may hear nothing while a
  call of it is open, so a `desktop` call that comes to wait answers at once
  with the prompt, and what came of its commands follows in a report. Calls
  until then are refused. What was said before the prompt is no answer to it.
- **Screenshot**: the driving model is held by the action, so `PromptHearing`
  asks it apart, in a conversation about the prompt alone, and only once the
  user says something. Words that are no answer go to the driving model.

## What the model cannot touch

**The model never sees or clicks Entoli.** This is the security constraint the
rest is written around: a model that could reach the composer could approve or
type its own instructions. So every host excludes Entoli's windows from
capture (`sharingType = .none`, `WDA_EXCLUDEFROMCAPTURE`, or hiding the bar
for the shot on Linux), and picks the target of a pointer action from the
window list with Entoli's own process skipped. A point over only Entoli's
window fails with `ownWindow`.

**The real pointer is a last resort.** Input goes, in order:

1. accessibility (AX, UI Automation, AT-SPI): press a control, insert text.
   Not on Wayland, where an application cannot say where on the screen its
   controls are. One that does not answer in time counts as done: it has the
   request, and the next path would do it twice.
   A click while a key is held skips this, since a press would lose the key;
2. targeted events to the app under the point (`postToPid`, `PostMessage`),
   which leave the user's pointer alone; Linux has no such route;
3. the real pointer and keyboard, only after the user allows it. The
   pointer is put back afterwards.

A host says beforehand where only the third will do (`onlyRealPointer`), so
the user is asked once; where it finds out only by trying it raises
`needsRealPointer`, and the user is asked again. An app may ignore a targeted
event and nothing reports it, so such a command reads `sent` rather than
`done`, and the model, seeing nothing change, may put `real` in front of it.

No private APIs on any platform. The ghost cursor (white, blue-black border)
is the only cursor that moves in the first two tiers, and the user's own input
does not stop it.

**A command that was not done stops the ones after it**: they were written as
if it had been, and text meant for a field would go wherever the focus is. What
touches nothing (`say`, `sleep`, `release`) still runs, and a line that is no
command stops nothing.

Every action passes the approve mode set in Settings > Cephalon, the
classifier by default, through the same banner as the agent's tools. On auto
the judge is `DesktopClassifier`, the agent's own `LlmClassifier` with the
desktop's rules after its own: allow, unless the action is on the ask list. It
reads the control under the cursor (`DesktopHost.describe`), what the user
asked and answered, and the actions before this one. A control the system
cannot name is judged without one. Only its allow runs an action; anything
else asks, and so does every action where no classifier model is found.

## The platforms

- **macOS** (`darwin/`): ScreenCaptureKit, AX, `CGEvent`, an `NSPanel` ghost,
  `RegisterEventHotKey`. The bar keeps a hidden title bar rather than going
  borderless, since a borderless window cannot become key and so could not be
  typed in. See "Cephalon" in `macos/AGENTS.md`.
- **Windows** (`windows/`): GDI capture, UI Automation, `PostMessage`,
  `SendInput`, a layered ghost window, `RegisterHotKey`. Not built by CI.
- **Linux** (`src/linux/`, `linux/`): Wayland through the portals over D-Bus
  (Screenshot, RemoteDesktop, GlobalShortcuts) and AT-SPI, with a small GTK
  plugin on its own channel for the window and image work, not Pigeon.
  Pictures are repeated screenshots, each file deleted after reading. The bar
  is not pinned on Wayland: gtk-layer-shell cannot be undone when the bar is
  left, and GNOME lacks it.

A host raises `DesktopFailure`, never the channel's own exception, which the
app's layers do not know. Its codes: `needsRealPointer`, `denied`, `ownWindow`,
`invalid`, `noWindow`, `taken` (the shortcut is in use), `hotkey`, `capture`.
Positive `dy` scrolls down and positive `dx` right, as on the web.
