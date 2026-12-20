import "dart:async";

import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/agent/llm/borrowed_voice.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/voice.dart";

import "voice_dialogue.dart";
import "voice_prompts.dart";
import "voice_state.dart";

/// Holds a live conversation through the voice session it is given.
typedef Converse =
    LiveSession Function(Future<VoiceSession> Function() openVoice);

/// The prompts of a conversation that takes turns. The turn is stopped while
/// one waits, so a live conversation about it has the microphone and the
/// speaker until it is answered.
class TurnsPrompts {
  TurnsPrompts(this._stage, this._converse);

  final VoiceStage _stage;

  /// Null where no model can: prompts are then answered on screen alone.
  final Converse? _converse;

  late final _prompts = VoicePrompts(_stage, onUpdate: _tell);

  LiveSession? _session;
  BorrowedVoice? _voice;
  Future<void>? _opened;
  StreamSubscription<LiveEvent>? _events;

  /// An answer was given, and the voice has its say on it to come: the user
  /// may have asked for something else in the same breath.
  var _settling = false;

  /// Asking aloud failed, so what waits now is left to the screen.
  var _failed = false;

  /// Whether what is heard is for a prompt rather than a turn.
  bool get hasTheFloor => _session != null;

  /// Takes up what the chat waits on, asking through [voice].
  void follow(VoiceSession voice) {
    if (_converse == null) return;
    _prompts.follow();
    if (!_prompts.isAsking) {
      _failed = false;
    } else if (!_failed) {
      _open(voice);
    }
    _tell();
  }

  void heard(VoiceHeard words) {
    _stage.show(VoiceStatus.thinking);
    _voice?.pass(words);
  }

  void fellSilent() {
    _voice?.pass(const VoiceFellSilent());
    _tell();
  }

  void hush() => _session?.hush();

  Future<void> close() async {
    final session = _session;
    final events = _events;
    _session = null;
    _voice = null;
    _events = null;
    _settling = false;
    await events?.cancel();
    await session?.close();
  }

  void _open(VoiceSession owner) {
    if (_session != null) return;
    final voice = _voice = BorrowedVoice(owner);
    final session = _session = _converse!(() async => voice);
    _events = session.events.listen(_onLive);
    _opened = session.open(livePromptInstructions);
  }

  void _tell() {
    if (_session == null) return;
    if (!_prompts.isAsking && !_settling) return _leave();
    _report(_prompts.updates());
  }

  void _report(List<String> updates, {ToolCalled? to}) {
    final session = _session;
    if (session == null || updates.isEmpty) return;
    unawaited(
      _opened!.then((_) => session.report(updates.join("\n\n"), to: to)),
    );
  }

  /// Gives the floor back to the turn.
  void _leave() {
    unawaited(close());
    if (_stage.status != VoiceStatus.speaking) _stage.show(_stage.unspoken);
  }

  void _onLive(LiveEvent event) {
    if (!_stage.isOn) return;
    switch (event) {
      case VoiceSpeaking(speaking: true):
        _stage.show(VoiceStatus.speaking);
      case VoiceSpeaking():
        _prompts.voiceFellSilent();
        _stage.show(VoiceStatus.listening);
        _tell();
      case PromptAnswered():
        _settling = true;
        _report([_prompts.answer(event), ..._prompts.updates()], to: event);
      case HandedOff():
        unawaited(_handOff(event));
      case Answered():
        _settling = false;
        _prompts.wordsAnswered();
        if (!_prompts.isAsking) return _leave();
        if (_stage.status != VoiceStatus.speaking) {
          _stage.show(VoiceStatus.listening);
        }
      case LiveEnded():
        _failed = true;
        _leave();
      case Working() || Deafened():
        break;
    }
  }

  /// What the user wants beside their answer goes into the turn that runs.
  Future<void> _handOff(HandedOff call) async {
    final words = _prompts.wordsOf(call);
    if (_prompts.refusal case final refusal?) {
      return _report([refusal], to: call);
    }
    _leave();
    if (words.isEmpty) return;
    _prompts.wordsAnswered();
    await (await _stage.chat())?.send(words, spoken: true);
  }
}
