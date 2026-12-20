import "dart:async";

import "package:entoli_core/agent/conversation_prompt.dart"
    show conversationSoFar, workReport;
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/permission.dart"
    show Asked, ClassifierRequest;
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart";

import "../voice/session_dialogue.dart";
import "../voice/voice_prompt.dart";
import "../voice/voice_state.dart";
import "action_prompt.dart";
import "cephalon_desktop.dart";

/// Whether the chat's classifier lets an action run, for what was asked.
typedef CephalonJudge =
    Future<bool> Function(CephalonRequest request, ClassifierRequest? asked);

/// A session whose driver acts on the desktop: the window is its bar while it
/// is on, and an action waits there on the user where nothing else allows it.
/// The prompts are on screen, so nothing says them; speaking answers them.
class CephalonDialogue extends SessionDialogue<CephalonDriver> {
  CephalonDialogue(
    super.stage,
    super.session, {
    required this._desktop,
    required this._judge,
  });

  final CephalonDesktop _desktop;
  final CephalonJudge _judge;

  /// The action waiting on the user's [answer], if any.
  ValueListenable<CephalonRequest?> get request => _request;
  final _request = ValueNotifier<CephalonRequest?>(null);
  Completer<bool>? _answer;
  var _requests = 0;

  /// What the driver was last told is being asked.
  String? _asking;

  /// The agent is at work on what the driver handed it.
  var _handedOff = false;
  var _closed = false;

  @override
  bool get spoken => false;

  @override
  List<VoicePrompt> get waiting => [
    if (_request.value case final request?)
      ActionPrompt("action-$_requests", request, _settle),
    ...super.waiting,
  ];

  @override
  void tellPrompts() {
    if (!stage.isOn) return;
    prompts.follow();
    final asking = prompts.shown();
    if (asking == _asking) return;
    _asking = asking;
    session.ask(asking);
  }

  @override
  void onLive(LiveEvent event) {
    super.onLive(event);
    if (event is! PromptAnswered || !stage.isOn) return;
    session.report(prompts.answer(event), to: event);
    tellPrompts();
  }

  @override
  String get instructions {
    final talk = conversationSoFar(stage.view?.chat?.messages ?? const []);
    return talk.isEmpty ? "" : "The conversation so far:\n$talk";
  }

  @override
  Future<void> open() async {
    await _desktop.take();
    if (_closed) throw LiveFailure.over;
    await super.open();
    tellPrompts();
  }

  @override
  Future<void> close() {
    _closed = true;
    _settle(false);
    return _desktop.release(closeHeardOut);
  }

  /// What the user typed. The first words make the chat.
  Future<void> tell(String text) async {
    final words = text.trim();
    if (!stage.isOn || stage.status == VoiceStatus.starting || words.isEmpty) {
      return;
    }
    session.tell(words);
    await stage.chat();
  }

  @override
  Future<void> handOff(HandedOff call, String words) {
    _handedOff = true;
    return super.handOff(call, words);
  }

  @override
  void chatChanged(ChatViewState? was, ChatViewState now) {
    tellPrompts();
    if (!stage.isOn || !_handedOff || was == null) return;
    if (!was.isRunning || now.isRunning) return;
    _handedOff = false;
    session.report(workReport(now.chat?.messages.lastOrNull));
  }

  /// The driver's [CephalonApproval].
  Future<bool> approve(CephalonRequest request) async {
    final asked = ClassifierRequest.of(
      asked: Asked.fromLog(
        stage.view?.chat?.messages ?? const [],
        null,
      ).steer(session.asking),
    );
    final allowed = request.on != null && await _judge(request, asked);
    if (!stage.isOn || _closed) return false;
    return allowed || await _ask(request);
  }

  /// Asks the user, answering no to the one that was waiting.
  Future<bool> _ask(CephalonRequest request) {
    _settle(false);
    final asked = _answer = Completer<bool>();
    _requests++;
    _request.value = request;
    tellPrompts();
    unawaited(_desktop.reveal());
    return asked.future;
  }

  /// The user's answer to [request], given on screen.
  void answer(bool allow) {
    _settle(allow);
    tellPrompts();
  }

  void _settle(bool allow) {
    _answer?.complete(allow);
    _answer = null;
    _request.value = null;
  }
}
