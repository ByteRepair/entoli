import "dart:async";

import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart" show ChatExchange;
import "package:flutter/foundation.dart" show ValueListenable;

import "session_failure.dart";
import "voice_dialogue.dart";
import "voice_prompt.dart";
import "voice_prompts.dart";
import "voice_state.dart";

/// A [LiveSession] held over a chat: what it answers by itself the chat keeps
/// as an exchange, and what it hands off the agent does, as a turn in the
/// user's own words. What else there is to it is each dialogue's own.
abstract class SessionDialogue<S extends LiveSession> implements VoiceDialogue {
  SessionDialogue(this.stage, this.session);

  final VoiceStage stage;
  final S session;

  /// What waits on the user, which they may answer by speaking.
  late final prompts = VoicePrompts(
    stage,
    waiting: () => waiting,
    onUpdate: tellPrompts,
  );

  List<VoicePrompt> get waiting => VoicePrompt.waitingIn(stage);

  /// Tells the session what became of the [prompts].
  void tellPrompts();

  StreamSubscription<LiveEvent>? _events;
  final _over = Completer<void>();

  /// What the session starts from.
  String get instructions;

  /// Whether the user's words were said aloud, which the chat marks.
  bool get spoken;

  @override
  Future<void> open() async {
    await session.open(instructions);
    _events = session.events.listen(
      onLive,
      onError: (Object e) => stage.fail(sessionFailure(e)),
      onDone: _over.complete,
    );
  }

  @override
  ValueListenable<double>? get level => session.level;

  @override
  bool hearsDuring(VoiceStatus status) =>
      session.canBeSpokenOver || status != VoiceStatus.speaking;

  @override
  void setMicrophone(bool on, {required bool finish}) =>
      session.setMicrophone(on, finish: finish);

  @override
  Future<void> hush() async => session.hush();

  @override
  Future<void> close() async {
    await _events?.cancel();
    await session.close();
  }

  /// [close], once the chat has what the session says as it ends.
  Future<void> closeHeardOut() async {
    await session.close();
    if (_events != null) await _over.future;
  }

  void onLive(LiveEvent event) {
    if (event case Answered(:final heard, :final said)) {
      prompts.wordsAnswered();
      unawaited(exchanged(ChatExchange(heard: heard, said: said)));
    }
    if (!stage.isOn) return;
    switch (event) {
      case Working(:final working):
        stage.show(working ? VoiceStatus.thinking : stage.unspoken);
      case HandedOff(:final heard):
        unawaited(handOff(event, heard));
      case Deafened(:final why):
        stage.deafen(why);
      case LiveEnded(:final error):
        stage.fail(error);
      case Answered() || VoiceSpeaking() || PromptAnswered():
        break;
    }
  }

  Future<void> exchanged(ChatExchange exchange) async =>
      (await stage.chat())?.exchange(exchange, spoken: spoken);

  /// [words] go to the agent, into the turn that is running where one is. The
  /// session hears back at once, so it is never left waiting on work that may
  /// take minutes.
  Future<void> handOff(HandedOff call, String words) async {
    final chat = await stage.chat();
    if (chat == null) return;
    final steered = stage.isWorking;
    if (stage.isOn && stage.status != VoiceStatus.speaking) {
      stage.show(VoiceStatus.thinking);
    }
    session.report(steered ? liveAgentSteered : liveAgentStarted, to: call);
    try {
      await chat.send(words, spoken: spoken);
    } catch (e) {
      logFailure("voice", "a hand-off was not sent", e);
      session.report("The work could not start: $e");
    }
  }
}
