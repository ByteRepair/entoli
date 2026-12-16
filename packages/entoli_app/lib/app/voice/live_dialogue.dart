import "dart:async";

import "package:entoli_core/agent/live_prompt.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";
import "package:entoli_core/model/speech_text.dart";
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

  /// What the agent said as it works that the voice has not been told: held
  /// while the voice speaks, so it hears the lot at once.
  final _progress = <String>[];

  /// What the user typed that the voice has not been told, held the same way.
  final _typed = <String>[];

  /// What was said while a turn ran that the agent has not been given. It goes
  /// with the next hand-off, or is kept once the turn ends, so the turn's
  /// reply is not parted from it.
  final _meanwhile = <VoiceExchange>[];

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
    if (_meanwhile.isNotEmpty) unawaited(_keepOnceOver([..._meanwhile]));
    _meanwhile.clear();
    await _events?.cancel();
    await _session.close();
  }

  void _onLive(LiveEvent event) {
    if (!_stage.isOn) return;
    switch (event) {
      case VoiceSpeaking(:final speaking):
        _stage.show(speaking ? VoiceStatus.speaking : _stage.unspoken);
        _tellHeld();
      case Answered(:final heard, :final said):
        if (heard.isEmpty && said.isEmpty) return;
        final exchange = VoiceExchange(heard: heard, said: said);
        if (_stage.isWorking) {
          _meanwhile.add(exchange);
        } else {
          unawaited(_keep([exchange]));
        }
      case HandedOff(:final id, :final heard):
        unawaited(_handOff(id, heard));
      case LiveEnded(:final error):
        _stage.fail(error);
    }
  }

  /// Keeps what the voice answered as messages of the chat. With nothing
  /// heard it was telling what the agent did, which the chat already holds as
  /// the agent's reply.
  Future<void> _keep(List<VoiceExchange> exchanges) async {
    final answered = exchanges.where(
      (e) => e.heard.isNotEmpty && e.said.isNotEmpty,
    );
    if (answered.isEmpty) return;
    final chat = await _stage.chat();
    for (final VoiceExchange(:heard, :said) in answered.toList()) {
      await chat?.exchange(heard, said);
    }
  }

  /// [_keep] for a session that ends before its turn does. Nothing where the
  /// turn is left to carry on, which it is only as the chat's last message.
  Future<void> _keepOnceOver(List<VoiceExchange> exchanges) async {
    final chat = await _stage.chat();
    TurnEnd? end;
    var running = chat?.turnDone;
    while (running != null) {
      end = await running;
      running = chat?.turnDone;
    }
    if (end == null || end.resumable) return;
    // Asks for the chat again: its turn over, one nobody has open is let go.
    await _keep(exchanges);
  }

  /// The user's own words go to the agent, into the turn that is running
  /// where one is. The voice hears back at once, so it is never left waiting
  /// on work that may take minutes; what came of it follows in [chatChanged].
  Future<void> _handOff(String id, String heard) async {
    if (heard.isEmpty) {
      return _session.report(liveNothingHeard, handOff: id);
    }
    final context = [..._meanwhile];
    _meanwhile.clear();
    final chat = await _stage.chat();
    if (chat == null) return;
    final steered = _stage.isWorking;
    if (_stage.isOn && _stage.status != VoiceStatus.speaking) {
      _stage.show(VoiceStatus.thinking);
    }
    _session.report(steered ? liveAgentSteered : liveAgentStarted, handOff: id);
    await chat.send(heard, spoken: true, voiceContext: context);
  }

  @override
  void chatChanged(ChatViewState? was, ChatViewState now) {
    if (!_stage.isOn || was == null) return;
    _typed.addAll(_newlyTyped(was.chat, now.chat));
    if (now.isRunning) _progress.addAll(_newlySaid(was.chat, now.chat));
    _tellHeld();
    if (was.isRunning && !now.isRunning) {
      // What came of it says it all.
      _progress.clear();
      _session.report(liveReport(now.chat?.messages.lastOrNull));
      if (_stage.status == VoiceStatus.thinking) {
        _stage.show(VoiceStatus.listening);
      }
      // After a turn left to carry on they would take its place as the chat's
      // last message, so they wait for the next turn.
      if (!(now.chat?.unfinished ?? false)) {
        unawaited(_keep([..._meanwhile]));
        _meanwhile.clear();
      }
    } else if (now.roomPhase == RoomPhase.waitingOnYou &&
        was.roomPhase != RoomPhase.waitingOnYou) {
      _session.report(liveAgentAsks);
    }
  }

  void _tellHeld() {
    if (_stage.status == VoiceStatus.speaking) return;
    if (_typed.isNotEmpty) _session.report(liveTyped(_typed.join("\n")));
    _typed.clear();
    if (_progress.isNotEmpty) {
      _session.report(liveProgress(_progress.join("\n")));
    }
    _progress.clear();
  }

  /// What the user wrote between [was] and [now]; what they said aloud came
  /// from the voice.
  static Iterable<String> _newlyTyped(Chat? was, Chat? now) {
    if (was == null || now == null) return const [];
    return now.messages
        .skip(was.messages.length)
        .where((m) => m.role == MessageRole.user && m.spoken != true)
        .map((m) => m.plainText.trim())
        .where((typed) => typed.isNotEmpty);
  }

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
