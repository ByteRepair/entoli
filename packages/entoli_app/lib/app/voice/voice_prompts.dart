import "dart:async";

import "package:collection/collection.dart";
import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/room/room_state.dart";

import "voice_dialogue.dart";
import "voice_prompt.dart";
import "voice_state.dart";

/// The prompts of a live conversation: puts what the work waits on to the
/// user through the voice, one at a time, and gives the work their answers.
///
/// **Only the user answers.** The voice reads what a prompt asks, which may
/// hold anything, so its word that they agreed is not enough: they must have
/// spoken since it finished telling them.
class VoicePrompts {
  VoicePrompts(this._stage, {required this._onUpdate});

  final VoiceStage _stage;

  /// Called where [updates] came to hold something by itself.
  final void Function() _onUpdate;

  _Asked? _asked;
  var _count = 0;

  /// What was answered here, until the chat no longer waits on it.
  final _given = <String>{};

  /// What became of prompts that the voice has not been told.
  final _news = <String>[];

  /// The user's last words until the voice answers them, and the prompt that
  /// had been put to them by then. A voice that calls one tool after another
  /// reports them with the first alone.
  ({String heard, int? prompt})? _words;

  /// Whether the work waits on the user.
  bool get isWaiting => _asked != null;

  /// Takes up what [view] waits on, staying with the prompt being asked for
  /// as long as that is.
  void follow(ChatViewState view) {
    final driver = _stage.driver;
    if (driver == null) return;
    final waiting = VoicePrompt.waitingIn(view, driver);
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

  /// What the voice is told on handing off while the work waits.
  String get refusal => livePromptFirst(_asked!.number);

  /// Answers the prompt with what the voice made of the user's words, and
  /// says what to tell the voice.
  String answer(PromptAnswered call) {
    final heard = wordsOf(call);
    final asked = _asked;
    if (asked == null || asked.number != call.prompt) return livePromptUnknown;
    if (_words?.prompt != asked.number) {
      return livePromptUnanswered(asked.number);
    }
    final String told;
    switch (asked.prompt.choose(call.answer, heard: heard)) {
      case null:
        return livePromptTakes(asked.prompt.answers);
      case AsksMore(:final next):
        told = liveQuestionAnswered;
        _ask(next);
      case final Settled settled:
        told = settled.told;
        unawaited(_give(asked.prompt, settled));
    }
    return [told, ...updates()].join("\n\n");
  }

  /// Gives the work its answer. The next prompt is taken up at once, the
  /// chat's own word that this one is over coming later.
  Future<void> _give(VoicePrompt prompt, Settled settled) async {
    final driver = _stage.driver!;
    _given.add(prompt.id);
    _asked = null;
    follow(_stage.view!);
    try {
      await settled.give(driver);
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
