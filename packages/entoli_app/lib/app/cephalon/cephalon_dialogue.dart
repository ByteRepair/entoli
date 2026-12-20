import "dart:async";

import "package:entoli_core/agent/conversation_prompt.dart"
    show conversationSoFar, workReport;
import "package:entoli_core/agent/desktop_classifier.dart";
import "package:entoli_core/model/cephalon/cephalon_driver.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/permission.dart"
    show Asked, ClassifierCall, ClassifierRequest, UserAnswer;
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart";

import "../voice/session_dialogue.dart";
import "../voice/voice_prompt.dart";
import "../voice/voice_state.dart";
import "action_prompt.dart";
import "cephalon_desktop.dart";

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

  /// Who judges an action now, null where that is the user.
  final DesktopClassifier? Function() _judge;

  /// The actions let run, and what the user answered to those they were asked
  /// about, which a later one is judged beside.
  final _ran = <ClassifierCall>[];
  final _answered = <UserAnswer>[];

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

  /// The driver's [CephalonApproval]. The user's own pointer is theirs alone
  /// to give.
  Future<bool> approve(CephalonRequest request) async {
    final judge = request.realPointer ? null : _judge();
    var allowed = judge != null && await judge.allows(request, _serving());
    if (_isOver) return false;
    if (!allowed) allowed = await _askUser(request);
    if (_isOver || !allowed) return false;
    _ran.add((
      tool: DesktopClassifier.tool,
      argumentsJson: DesktopClassifier.argumentsOf(request),
      refused: const [],
    ));
    return true;
  }

  bool get _isOver => !stage.isOn || _closed;

  /// What the next action serves.
  ClassifierRequest? _serving() {
    var asked = Asked.fromLog(
      stage.view?.chat?.messages ?? const [],
      null,
    ).steer(session.asking);
    for (final answer in _answered) {
      asked = asked.answer(answer);
    }
    return ClassifierRequest.of(asked: asked, calls: [..._ran]);
  }

  Future<bool> _askUser(CephalonRequest request) async {
    final allowed = await _ask(request);
    _answered.add(
      UserAnswer(
        tool: DesktopClassifier.tool,
        argumentsJson: DesktopClassifier.argumentsOf(request),
        allowed: allowed,
      ),
    );
    return allowed;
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
