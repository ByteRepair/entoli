import "dart:async";

import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/speech_text.dart";
import "package:entoli_core/model/system_notification.dart";
import "package:flutter/foundation.dart" show ValueListenable;

import "voice_dialogue.dart";
import "voice_prompts.dart";
import "voice_state.dart";

/// A conversation a [LiveSession] holds: its voice answers what it can, which
/// the chat keeps as the user's message and a reply, and hands the agent the
/// rest as the user's own words, an ordinary spoken turn whose result the
/// voice is told and says. What the work stops on is asked and answered
/// aloud, by its [VoicePrompts].
///
/// Held for [work], the session is lent its tools and sight too: Cephalon is
/// this dialogue at the desk.
class LiveDialogue implements VoiceDialogue {
  LiveDialogue(this._stage, this._session, {this._work});

  final VoiceStage _stage;
  final LiveSession _session;
  final LiveWork? _work;
  late final _prompts = VoicePrompts(_stage, onUpdate: _tellHeld);
  StreamSubscription<LiveEvent>? _events;

  /// What the agent said as it works that the voice has not been told: held
  /// while the voice speaks, so it hears the lot at once.
  final _progress = <String>[];

  /// What the user typed that the voice has not been told, held the same way.
  final _typed = <String>[];

  @override
  Future<void> open() async {
    final work = _work;
    await work?.begin(watches: _session.watches);
    final instructions = liveInstructions(
      _stage.view?.chat?.messages ?? const [],
    );
    await _session.open(
      work == null
          ? LiveBrief(instructions)
          : LiveBrief(
              "$instructions\n\n${work.instructions}",
              tools: work.tools,
              sight: work.sight,
            ),
    );
    _events = _session.events.listen(_onLive);
    _prompts.follow();
    _tellHeld();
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
    await _work?.end();
  }

  void _onLive(LiveEvent event) {
    if (!_stage.isOn) return;
    switch (event) {
      case VoiceSpeaking(:final speaking):
        _stage.show(speaking ? VoiceStatus.speaking : _stage.unspoken);
        if (!speaking) _prompts.voiceFellSilent();
        _tellHeld();
      case Answered(:final heard, :final said):
        _prompts.wordsAnswered();
        unawaited(_exchanged(VoiceExchange(heard: heard, said: said)));
      case HandedOff():
        unawaited(_handOff(event));
      case PromptAnswered():
        _session.report(_prompts.answer(event), to: event);
      case LiveEnded(:final error):
        _stage.fail(error);
    }
  }

  /// One side alone matters only to a turn that runs, as what the next
  /// hand-off follows from.
  Future<void> _exchanged(VoiceExchange exchange) async {
    final VoiceExchange(:heard, :said) = exchange;
    if (_stage.isWorking
        ? heard.isEmpty && said.isEmpty
        : heard.isEmpty || said.isEmpty) {
      return;
    }
    await (await _stage.chat())?.exchange(exchange);
  }

  /// The user's own words go to the agent, into the turn that is running
  /// where one is. The voice hears back at once, so it is never left waiting
  /// on work that may take minutes; what came of it follows in [chatChanged].
  Future<void> _handOff(HandedOff call) async {
    final heard = _prompts.wordsOf(call);
    if (_prompts.refusal case final refusal?) {
      return _session.report(refusal, to: call);
    }
    _prompts.wordsAnswered();
    if (heard.isEmpty) return _session.report(liveNothingHeard, to: call);
    final chat = await _stage.chat();
    if (chat == null) return;
    final steered = _stage.isWorking;
    if (_stage.isOn && _stage.status != VoiceStatus.speaking) {
      _stage.show(VoiceStatus.thinking);
    }
    _session.report(steered ? liveAgentSteered : liveAgentStarted, to: call);
    await chat.send(heard, spoken: true);
  }

  @override
  void chatChanged(ChatViewState? was, ChatViewState now) {
    if (!_stage.isOn || was == null) return;
    _typed.addAll(_newlyTyped(was.chat, now.chat));
    if (now.isRunning) _progress.addAll(_newlySaid(was.chat, now.chat));
    _prompts.follow();
    if (was.isRunning && !now.isRunning) {
      // What came of it says it all.
      _progress.clear();
      _report([
        ..._heldTyped(),
        ..._prompts.updates(),
        liveReport(now.chat?.messages.lastOrNull),
      ]);
      if (_stage.status == VoiceStatus.thinking) {
        _stage.show(VoiceStatus.listening);
      }
    } else {
      _tellHeld();
    }
  }

  void _tellHeld() {
    if (!_stage.isOn || _stage.status == VoiceStatus.speaking) return;
    _report([
      ..._heldTyped(),
      if (_progress.isNotEmpty) liveProgress(_taken(_progress).join("\n")),
      ..._prompts.updates(),
    ]);
  }

  List<String> _heldTyped() => [
    if (_typed.isNotEmpty) liveTyped(_taken(_typed).join("\n")),
  ];

  /// All of [updates] at once, since each report costs a reply.
  void _report(List<String> updates) {
    if (updates.isNotEmpty) _session.report(updates.join("\n\n"));
  }

  /// What [held] holds, which it then holds no more.
  static List<T> _taken<T>(List<T> held) {
    final taken = [...held];
    held.clear();
    return taken;
  }

  /// What the user wrote between [was] and [now], into a running turn or
  /// not; what they said aloud came from the voice.
  static Iterable<String> _newlyTyped(Chat? was, Chat? now) {
    if (was == null || now == null) return const [];
    final steered = _steersOf(was).map((m) => m.id).toSet();
    return now.messages
        .skip(was.messages.length)
        .where((m) => m.role == MessageRole.user)
        .followedBy(_steersOf(now).where((m) => !steered.contains(m.id)))
        .where((m) => m.spoken != true && m.sender == null && !isNotice(m))
        .map((m) => m.plainText.trim())
        .where((typed) => typed.isNotEmpty);
  }

  /// What was said into the turn [chat] ends with.
  static Iterable<Message> _steersOf(Chat chat) =>
      (chat.messages.lastOrNull?.parts ?? const []).whereType<SteerPart>().map(
        (part) => part.message,
      );

  /// What the agent said before a step it took between [was] and [now]. Its
  /// last words are not among them until a step follows: they may be its
  /// answer, which the turn's end reports.
  static Iterable<String> _newlySaid(Chat? was, Chat? now) {
    final reply = now?.messages.lastOrNull;
    if (was == null || reply == null || reply.role != MessageRole.assistant) {
      return const [];
    }
    final before = was.messages.lastOrNull;
    final told = before?.id == reply.id ? _steps(before!) : 0;
    return reply.parts
        .take(_steps(reply))
        .skip(told)
        .whereType<TextPart>()
        .map((part) => speakable(part.text).trim())
        .where((said) => said.isNotEmpty);
  }

  /// How many of [reply]'s parts lead up to its last tool call.
  static int _steps(Message reply) =>
      reply.parts.lastIndexWhere((part) => part is ToolCallPart) + 1;
}
