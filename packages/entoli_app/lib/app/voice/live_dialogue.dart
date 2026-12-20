import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/speech_text.dart";
import "package:entoli_core/model/system_notification.dart";

import "session_dialogue.dart";
import "voice_dialogue.dart";
import "voice_prompts.dart";
import "voice_state.dart";

/// A conversation a [LiveSession] holds: its voice answers what it can, which
/// the chat keeps as the user's message and a reply, and hands the agent the
/// rest as the user's own words, an ordinary spoken turn whose result the
/// voice is told and says. What the work stops on is asked and answered
/// aloud, by its [VoicePrompts].
class LiveDialogue extends SessionDialogue<LiveSession> {
  LiveDialogue(super.stage, super.session);

  late final _prompts = VoicePrompts(stage, onUpdate: _tellHeld);

  /// What the agent said as it works that the voice has not been told: held
  /// while the voice speaks, so it hears the lot at once.
  final _progress = <String>[];

  /// What the user typed that the voice has not been told, held the same way.
  final _typed = <String>[];

  @override
  String get instructions =>
      liveInstructions(stage.view?.chat?.messages ?? const []);

  @override
  bool get spoken => true;

  @override
  Future<void> open() async {
    await super.open();
    _prompts.follow();
    _tellHeld();
  }

  @override
  void onLive(LiveEvent event) {
    if (!stage.isOn) return;
    switch (event) {
      case VoiceSpeaking(:final speaking):
        stage.show(speaking ? VoiceStatus.speaking : stage.unspoken);
        if (!speaking) _prompts.voiceFellSilent();
        _tellHeld();
      case PromptAnswered():
        session.report(_prompts.answer(event), to: event);
      case Answered():
        _prompts.wordsAnswered();
        super.onLive(event);
      default:
        super.onLive(event);
    }
  }

  /// One side alone matters only to a turn that runs, as what the next
  /// hand-off follows from.
  @override
  Future<void> exchanged(ChatExchange exchange) async {
    final ChatExchange(:heard, :said) = exchange;
    if (stage.isWorking
        ? heard.isEmpty && said.isEmpty
        : heard.isEmpty || said.isEmpty) {
      return;
    }
    await super.exchanged(exchange);
  }

  /// What came of it follows in [chatChanged].
  @override
  Future<void> handOff(HandedOff call, String words) async {
    final heard = _prompts.wordsOf(call);
    if (_prompts.refusal case final refusal?) {
      return session.report(refusal, to: call);
    }
    _prompts.wordsAnswered();
    if (heard.isEmpty) return session.report(liveNothingHeard, to: call);
    await super.handOff(call, heard);
  }

  @override
  void chatChanged(ChatViewState? was, ChatViewState now) {
    if (!stage.isOn || was == null) return;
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
      if (stage.status == VoiceStatus.thinking) {
        stage.show(VoiceStatus.listening);
      }
    } else {
      _tellHeld();
    }
  }

  void _tellHeld() {
    if (!stage.isOn || stage.status == VoiceStatus.speaking) return;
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
    if (updates.isNotEmpty) session.report(updates.join("\n\n"));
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
