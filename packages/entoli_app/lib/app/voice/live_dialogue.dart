import "dart:async";

import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart" show ValueListenable;

import "voice_dialogue.dart";
import "voice_state.dart";

/// A conversation a [LiveSession] holds: its voice answers what it can, which
/// the chat keeps as the user's message and a reply, and hands the agent the
/// rest as the user's own words, an ordinary spoken turn whose result the
/// voice is told and says.
class LiveDialogue implements VoiceDialogue {
  LiveDialogue(this._stage, this._session);

  final VoiceStage _stage;
  final LiveSession _session;
  StreamSubscription<LiveEvent>? _events;

  @override
  Future<void> open() async {
    await _session.open(
      liveInstructions(_stage.view?.chat?.messages ?? const []),
    );
    _events = _session.events.listen(_onLive);
  }

  @override
  ValueListenable<double>? get level => _session.level;

  @override
  bool hearsDuring(VoiceStatus status) =>
      _session.canBeSpokenOver || status != VoiceStatus.speaking;

  @override
  void setMicrophone(bool on, {required bool finish}) =>
      _session.setMicrophone(on, finish: finish);

  @override
  Future<void> hush() async => _session.hush();

  @override
  Future<void> close() async {
    await _events?.cancel();
    await _session.close();
  }

  bool get _working => _stage.view?.isRunning ?? false;

  void _onLive(LiveEvent event) {
    if (!_stage.isOn) return;
    switch (event) {
      case UserSpeaking():
        break;
      case VoiceSpeaking(:final speaking):
        _stage.show(
          speaking
              ? VoiceStatus.speaking
              : _working
              ? VoiceStatus.thinking
              : VoiceStatus.listening,
        );
      case Answered(:final heard, :final said):
        // With nothing heard it was telling what the agent did, which the
        // chat already holds as the agent's reply.
        if (heard.isNotEmpty) unawaited(_keep(heard, said));
      case HandedOff(:final id, :final heard):
        unawaited(_handOff(id, heard));
      case LiveEnded(:final error):
        _stage.show(VoiceStatus.failed, error: error);
        // Nothing is left to hear or say, and the microphone is still held.
        unawaited(_session.close());
    }
  }

  Future<void> _keep(String heard, String said) async =>
      (await _stage.chat())?.exchange(heard, said);

  /// The user's own words go to the agent, into the turn that is running
  /// where one is. The voice hears back at once, so it is never left waiting
  /// on work that may take minutes; what came of it follows in [chatChanged].
  Future<void> _handOff(String id, String heard) async {
    if (heard.isEmpty) {
      return _session.report(
        "Nothing the user said was caught. Ask them to say it again.",
        handOff: id,
      );
    }
    final chat = await _stage.chat();
    if (chat == null) {
      return _session.report("The agent could not be reached.", handOff: id);
    }
    final steered = _working;
    if (_stage.isOn && _stage.status != VoiceStatus.speaking) {
      _stage.show(VoiceStatus.thinking);
    }
    _session.report(
      steered
          ? "The agent has been told, and is carrying on with it in mind."
          : "The agent has started on it. You will be told what came of it.",
      handOff: id,
    );
    await chat.send(heard, spoken: true);
  }

  @override
  void chatChanged(ChatViewState? was, ChatViewState now) {
    if (!_stage.isOn || was == null) return;
    if (was.isRunning && !now.isRunning) {
      _session.report(liveReport(now.chat?.messages.lastOrNull));
      if (_stage.status == VoiceStatus.thinking) {
        _stage.show(VoiceStatus.listening);
      }
    } else if (now.roomPhase == RoomPhase.waitingOnYou &&
        was.roomPhase != RoomPhase.waitingOnYou) {
      _session.report(
        "The agent has stopped to ask the user a question, which is on "
        "screen. Tell them it needs their answer there.",
      );
    }
  }
}
