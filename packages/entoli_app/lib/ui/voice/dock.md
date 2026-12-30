# The dock

**Voice mode has no screen of its own.** The conversation stays on the chat
page, drawn as it always is — messages, cards, approvals, the question panel —
and `VoiceDock` (`voice_dock.dart`) stands where the composer does: a
voiceprint, the word for what the session is doing, and three buttons. What is
said and what is answered are the chat's own messages, so there is nothing
else to show them in.

`VoiceSeat` (`app/voice/voice_seat.dart`) is which conversation it has taken the
composer's place in, and **the one owner of the session** (see "How a session
talks", and `session.md` beside this file): it lasts from `open` to `close`
whichever page draws the dock. The dock
is handed what to draw (`SeatedVoice`) and watches nothing, so on its way out it
goes on showing what it last did. The new-chat screen draws it while the
session's `chatId` is null and the chat page once the first words made one; the
session publishes the chat before it selects it (`create(select: false)`), so
the seat is never over a chat other than the selected one. Selecting another
conversation closes it: a microphone open over a chat nobody is looking at is
the bug. A question still takes the composer's place, with the dock, smaller,
under it.

`Voiceprint` is a disc of paper holding a row of ink bars, and
`VoiceprintMotion` the four things they do: rise with the microphone, roll
while a reply is spoken, sway while a turn runs, lie flat while the microphone
is shut. Only the last two tick; listening repaints on the level alone, so a
quiet room draws nothing and a widget test of it settles. A dock that is
starting or working **never falls still**, so a test pumping one uses
`pumpUntil`.

**The word is there because motion cannot say `starting` or `failed`**, and a
failure's own text takes its place. What a state looks like is said once:
`hushed` on `VoiceViewState`, and `word` and `voiceColour` in `voice_look.dart`,
which the voiceprint and the Stop button both read. The bars are the edition's
one accent whoever is talking; what tells the two apart is how they move.

**Three buttons, one promise each**: Mute shuts the microphone, Stop shuts the
reply up and is dead unless one is being spoken, and Done goes back to typing,
which is the seat closing. Pausing is a flag beside the status rather than one
of its values, because a turn can be running and its reply spoken while the
microphone is shut. **It is the microphone and nothing else**, so the dock goes
on saying Thinking or Speaking under a mute, and Paused only where it would be
listening (`hushed`).

The way in is a waveform button left of the composer's send button, drawn
wherever the platform can listen; with nothing picked it leads to Settings >
Voice. `openVoice` is that rule, and `startVoiceChat` beside it is that button
on the new-chat screen and the assistant gesture's voice view, which **makes
nothing**: the first words create the chat. Both read `voiceReadyProvider`
themselves, which they can because which models are installed is read before the
app is built (`AppSession.start` seeds `InstalledVoiceModels`); asked lazily,
the first press would have offered settings to someone with both models. The
button gives the field its width back the moment there is a message in it.
