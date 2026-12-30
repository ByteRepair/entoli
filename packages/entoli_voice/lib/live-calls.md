# Live calls

`PlatformLiveDevices` (`live_call.dart`) is the core's `LiveDevices`, in the two
shapes a service takes audio. A `LiveCall` (`WebRtcCall`) is one per realtime
conversation over WebRTC: a peer connection carrying the microphone's track out,
the service's voice in, and a data channel for the session's JSON. It is the
whole of the audio for such a conversation: nothing of sherpa or the system
engines runs, **WebRTC cancels its own echo on every platform**, which is why
that session can be spoken over, and the platform plays the incoming track by
itself. A muted microphone is a disabled track, which goes on being sent as
silence and keeps the device. **Only an inactive encoding lets the device go**
(`releaseMicrophone`), short of closing the call: WebRTC records for as long as
a sender is active, its track muted, stopped or removed. The level is read out of the connection's statistics (`media-source`),
ten times a second and only while the microphone is open. `flutter_webrtc` is
held below 1.6.2 as in `entoli_sync_transport`, which says why; Android needs
`MODIFY_AUDIO_SETTINGS` to pick the speaker over the earpiece.

A `LiveAudio` (`DeviceLiveAudio`, `live_audio.dart`) is the microphone and the
speaker as samples, for a service that takes those over a socket. The
microphone is `record`'s PCM stream, passed on in whole samples; the speaker
is `flutter_soloud`, the one player here that takes samples as they arrive: a
buffer stream of the `released` kind, played once and fed for the length of
the conversation, reset to hush it. **SoLoud does not say when it has played
what it was given**, so `speaking` is reckoned by the clock from the samples
handed over (`_PlayedOut`). Echo is cancelled on the phones alone, by the
recorder; on macOS it is not — see "Voice mode" in `macos/AGENTS.md` for why
the desktop microphone is shut while the voice speaks.

**A mute keeps the device, and a dictation that stops lets it go**:
`setMicrophone` against `releaseMicrophone`, on both. Stopping the recorder
under a conversation takes down the phones' voice processing and audio focus,
which the voice being played shares.
