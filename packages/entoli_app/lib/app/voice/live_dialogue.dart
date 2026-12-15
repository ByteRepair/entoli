import "dart:async";

import "package:entoli_core/model/caption.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart" show ValueListenable;

import "live_conversation.dart";
import "voice_dialogue.dart";
import "voice_state.dart";

/// Talking with a model that answers by itself while the agent works in the
/// chat: a [LiveSession], and the [LiveConversation] over it.
class LiveDialogue implements VoiceDialogue {
  LiveDialogue(
    this._stage,
    this._session, {
    required this._briefing,
    required this._ended,
  });

  final VoiceStage _stage;
  final LiveSession _session;

  /// Writes what the model is told as it starts.
  final Future<String> Function() _briefing;

  /// What the user is told where the session ends without them.
  final String _ended;

  LiveConversation? _conversation;
  var _closed = false;

  @override
  ValueListenable<double>? levelIn(VoiceStatus status) =>
      status == VoiceStatus.speaking
      ? _session.speakerLevel
      : _session.microphoneLevel;

  @override
  ValueListenable<List<Caption>>? get captions =>
      _conversation?.captions.saying;

  @override
  Future<void> open() async {
    final instructions = await _briefing();
    if (_closed) return;
    await _session.open(instructions);
    if (_closed) return;
    _conversation = LiveConversation(
      _session,
      _stage,
      onEnded: (error) => unawaited(_stage.fail(error ?? _ended)),
    );
  }

  /// The whole time, the agent's turn included, but for a reply it would hear
  /// itself say. A held Talk button is the user speaking, whatever is playing.
  @override
  bool hears(VoiceViewState state) =>
      state.isOn &&
      !state.paused &&
      (state.pushToTalk ||
          _session.canBeSpokenOver ||
          state.status != VoiceStatus.speaking);

  @override
  void setMicrophone(bool on, {required bool finish}) =>
      _session.setMicrophone(on, finish: finish);

  @override
  void follow(ChatViewState? was, ChatViewState now) =>
      _conversation?.follow(was, now);

  @override
  Future<void> hush() async => _conversation?.hush();

  @override
  Future<void> close() async {
    _closed = true;
    _conversation?.close();
    await _session.close();
  }
}
