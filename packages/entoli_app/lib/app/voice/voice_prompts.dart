import "dart:async";

import "package:collection/collection.dart";
import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";

import "voice_dialogue.dart";
import "voice_prompt.dart";
import "voice_state.dart";

/// The prompts of a session: puts what the work waits on to the user, one at
/// a time, and gives the work their spoken answers.
///
/// **Only the user answers.** The voice reads what a prompt asks, which may
/// hold anything, so its word that they agreed is not enough: they must have
/// spoken since it finished telling them.
class VoicePrompts {
  VoicePrompts(
    this._stage, {
    required this._onUpdate,
    List<VoicePrompt> Function()? waiting,
  }) : _waiting = waiting ?? (() => VoicePrompt.waitingIn(_stage));

  final VoiceStage _stage;

  /// All that waits on the user, the chat's own prompts where not said.
  final List<VoicePrompt> Function() _waiting;

  /// Called where [updates] came to hold something by itself.
  final void Function() _onUpdate;

  _Asked? _asked;
  var _count = 0;

  /// What was answered here, until it no longer waits.
  final _given = <String>{};

  /// What became of prompts that the voice has not been told.
  final _news = <String>[];

  /// The user's last words until the voice answers them, and the prompt that
  /// had been put to them by then. A voice that calls one tool after another
  /// reports them with the first alone.
  ({String heard, int? prompt})? _words;

  bool get isAsking => _asked != null;

  /// Takes up what waits on the user, staying with the prompt being asked for
  /// as long as that is.
  void follow() {
    final waiting = [..._waiting()];
    _given.retainAll([for (final prompt in waiting) prompt.id]);
    waiting.removeWhere((prompt) => _given.contains(prompt.id));

    final asked = _asked;
    if (asked != null) {
      if (waiting.any((prompt) => prompt.id == asked.prompt.id)) return;
      if (asked.isTold) _news.add(livePromptOver(asked.number));
    }
    _ask(waiting.firstOrNull);
  }

  /// What the voice has yet to be told, which it then has been. A prompt
  /// waits for it to fall silent, so that what it says next is the prompt.
  List<String> updates() {
    final updates = [..._news];
    _news.clear();
    if (_asked case final asked?
        when !asked.isTold && _stage.status != VoiceStatus.speaking) {
      updates.add(asked.tell());
    }
    return updates;
  }

  /// The prompt being asked, for a session that shows it rather than saying
  /// it: the user has it before them already. Null where there is none.
  String? shown() {
    final asked = _asked;
    if (asked == null) return null;
    final text = asked.tell();
    asked.putToUser();
    return text;
  }

  /// The voice finished speaking, or was spoken over.
  void voiceFellSilent() => _asked?.putToUser();

  /// The voice answered the user's last words by itself.
  void wordsAnswered() => _words = null;

  /// The user's words that led to [call].
  String wordsOf(ToolCalled call) {
    if (call.heard.isNotEmpty) {
      final asked = _asked;
      _words = (
        heard: call.heard,
        prompt: asked != null && asked.isPut ? asked.number : null,
      );
    }
    return _words?.heard ?? "";
  }

  /// What the voice is told on handing off while the work waits on the user.
  /// Null where it does not.
  String? get refusal => switch (_asked) {
    final asked? => livePromptFirst(asked.number),
    null => null,
  };

  /// Answers the prompt with what the voice made of the user's words, and
  /// says what to tell the voice, its [updates] aside.
  String answer(PromptAnswered call) {
    final heard = wordsOf(call);
    final asked = _asked;
    if (asked == null || asked.number != call.prompt) return livePromptUnknown;
    if (_words?.prompt != asked.number) {
      return livePromptUnanswered(asked.number);
    }
    final step = asked.prompt.choose(call.answer, heard: heard);
    if (step == null) return livePromptTakes(asked.prompt.answers);
    switch (step) {
      case AsksMore(:final next):
        _ask(next);
      case Settled():
        unawaited(_give(asked.prompt, step));
    }
    return step.told;
  }

  /// Gives the work its answer. The next prompt is taken up at once, the
  /// word that this one is over coming later.
  Future<void> _give(VoicePrompt prompt, Settled settled) async {
    _given.add(prompt.id);
    _asked = null;
    follow();
    try {
      await settled.give();
    } catch (e) {
      logFailure("voice", "a prompt's answer did not get through", e);
      _news.add(livePromptLost);
      _onUpdate();
    }
  }

  void _ask(VoicePrompt? prompt) =>
      _asked = prompt == null ? null : _Asked(++_count, prompt);
}

/// A prompt on its way to the user: told to the voice, then put to the user.
class _Asked {
  _Asked(this.number, this.prompt);

  final int number;
  final VoicePrompt prompt;

  var isTold = false;

  /// Whether the user has heard of it, so that what they say may answer it.
  var isPut = false;

  String tell() {
    isTold = true;
    return livePrompt(number, prompt.asks, prompt.answers);
  }

  void putToUser() => isPut = isTold;
}
