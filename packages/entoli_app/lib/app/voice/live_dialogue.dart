import "dart:async";

import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/model_capability.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart" show ValueListenable;

import "live_conversation.dart";
import "voice_dialogue.dart";
import "voice_state.dart";

/// Talking with one model that hears and answers by itself, both at once,
/// while the agent works in the chat: a call, and the [LiveConversation] on it.
class LiveDialogue implements VoiceDialogue {
  LiveDialogue(
    this._stage,
    this._model, {
    required this._voice,
    required this._calls,
    required this._briefing,
    required this._ended,
  });

  final VoiceStage _stage;
  final ConversationModel _model;
  final String? _voice;
  final LiveVoice _calls;

  /// Writes what the model is told as it starts.
  final Future<String> Function() _briefing;

  /// What the user is told where the call ends without them.
  final String _ended;

  LiveCall? _call;
  LiveConversation? _conversation;
  var _closed = false;

  @override
  ValueListenable<double>? levelIn(VoiceStatus status) =>
      status == VoiceStatus.speaking
      ? _call?.speakerLevel
      : _call?.microphoneLevel;

  @override
  ValueListenable<List<Caption>>? get captions =>
      _conversation?.captions.saying;

  @override
  Future<void> open() async {
    final instructions = await _briefing();
    if (_closed) return;
    final call = _call = _calls.call();
    final session = await _model.converse(
      call,
      LiveBrief(instructions: instructions, voice: _voice),
    );
    // Closing while it opened closed the call under it.
    if (_closed) return;
    _conversation = LiveConversation(
      session,
      call,
      _stage,
      onEnded: (error) => unawaited(_stage.fail(error ?? _ended)),
    );
  }

  /// The whole time: the call cancels the echo of the reply, so what it hears
  /// over one is the user.
  @override
  bool hears(VoiceViewState state) => state.isOn && !state.paused;

  /// The service hears the silence, and takes the utterance for finished.
  @override
  void setMicrophone(bool on, {required bool finish}) =>
      _call?.setMicrophone(on);

  @override
  void follow(ChatViewState? was, ChatViewState now) =>
      _conversation?.follow(was, now);

  @override
  Future<void> hush() async => _conversation?.hush();

  @override
  Future<void> close() async {
    _closed = true;
    _conversation?.close();
    await _call?.close();
  }
}
