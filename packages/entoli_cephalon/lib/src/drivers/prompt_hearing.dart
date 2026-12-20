import "dart:async";

import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/agent/llm/borrowed_voice.dart";
import "package:entoli_core/agent/llm/composed_session.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/voice.dart" show VoiceHeard;

/// What the user says while a prompt waits, for a driver whose model is held
/// by it: the same model, in a conversation about the prompt alone. Nothing
/// is asked of it until they say something.
class PromptHearing {
  PromptHearing(
    LlmClient client,
    String model,
    this._prompt, {
    required this._answered,
    required this._said,
  }) {
    _session = ComposedSession(client, model, () async => _voice);
  }

  final String _prompt;
  final void Function(PromptAnswered answer) _answered;

  /// Words that were no answer, or asked for more than it.
  final void Function(String words) _said;

  final _voice = BorrowedVoice();
  late final ComposedSession _session;
  Future<void>? _opened;
  StreamSubscription<LiveEvent>? _events;

  var _words = "";

  /// An answer was given, and what else they asked for may follow.
  var _settling = false;
  var _released = false;
  var _over = false;

  Future<void> hear(String words) async {
    if (_over) return _said(words);
    _words = words;
    await (_opened ??= _open());
    _voice.pass(VoiceHeard(words));
  }

  void report(String result, {required ToolCalled to}) =>
      _session.report(result, to: to);

  /// The prompt waits no more.
  void release() {
    _released = true;
    if (!_settling) unawaited(close());
  }

  Future<void> close() async {
    if (_over) return;
    _over = true;
    await _events?.cancel();
    await _session.close();
  }

  Future<void> _open() {
    _events = _session.events.listen(_onLive);
    return _session.open("$livePromptInstructions\n\n$_prompt");
  }

  void _onLive(LiveEvent event) {
    switch (event) {
      case PromptAnswered():
        _settling = true;
        _answered(event);
      case HandedOff():
        _passOn();
        _session.report(liveAgentSteered, to: event);
        _settle();
      case Answered():
        if (!_settling) _passOn();
        _settle();
      case LiveEnded():
        if (!_settling) _passOn();
        unawaited(close());
      case VoiceSpeaking() || Working() || Deafened():
        break;
    }
  }

  void _settle() {
    _settling = false;
    if (_released) unawaited(close());
  }

  /// Once for each thing they said.
  void _passOn() {
    if (_words.isNotEmpty) _said(_words);
    _words = "";
  }
}
