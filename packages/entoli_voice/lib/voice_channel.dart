import "package:flutter/services.dart";

/// The platform channel bridging the systems' engines — Android's
/// `TextToSpeech` and `SpeechRecognizer`, iOS's on-device pair — to the
/// `Listener`/`Speaker` strategies. One channel for
/// both, registered on the cached engine against the application context like
/// the other channels — see `VoiceChannel.kt` and `VoiceChannel.swift`.
/// Compiles everywhere; a platform
/// with nothing answering throws, which the strategies surface as
/// `VoiceFailed` the way any other engine fault is surfaced.
const voiceChannel = MethodChannel("agent_chat/voice");
