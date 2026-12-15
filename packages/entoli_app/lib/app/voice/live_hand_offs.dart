import "package:entoli_core/model/hand_off.dart";
import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/reaction.dart";
import "package:entoli_core/model/room/room_state.dart";

import "agent_report.dart";
import "live_captions.dart";
import "voice_dialogue.dart";

/// What the model asks to have done, said into the chat: a turn where none
/// runs, and a steer of the one that does.
class LiveHandOffs {
  LiveHandOffs(this._session, this._stage, this._captions);

  final LiveSession _session;
  final VoiceStage _stage;
  final LiveCaptions _captions;

  /// The one that started the turn, answered when that ends. One that joins a
  /// turn is answered at once.
  String? _open;

  /// Whether what comes of the running turn is to be said aloud: it answers
  /// something asked aloud, and nothing typed has taken its place.
  bool get isAloud => _aloud;
  var _aloud = false;

  /// The user's own says met so far, by id.
  final _typed = <String>{};

  Future<void> take(HandOffAsked asked) async {
    final joins = _open != null || (_stage.view?.isRunning ?? false);
    if (!joins) _open = asked.id;
    _aloud = true;
    final handOff = HandOff(asked.request, _captions.takeUntold());
    if (joins) {
      _session
        ..completeHandOff(asked.id, AgentReport.joined.text)
        ..askReply();
    }
    try {
      final chat = await _stage.openChat();
      await chat?.send(handOff.request, spoken: true, relayed: handOff.talk);
    } catch (e) {
      logFailure("voice", "a hand-off was not sent", e);
    }
    // Nothing runs to answer it, as it would have by now.
    if (_open == asked.id && !(_stage.view?.isRunning ?? false)) {
      answer(AgentReport.nothing);
    }
  }

  /// The turn is over, with [report].
  void answer(AgentReport report) {
    switch (_open) {
      case final id?:
        _session.completeHandOff(id, report.text);
      case null:
        _session.tell(report.text);
    }
    _open = null;
    if (_aloud) _session.askReply();
    _aloud = false;
  }

  /// Takes a message typed into the chat for what the user wants now.
  void follow(ChatViewState now) {
    if (_typedIn(now)) _supersede();
  }

  /// What is in the chat already is not for the conversation to make way for.
  void join(ChatViewState now) => _typedIn(now);

  bool _typedIn(ChatViewState now) {
    var any = false;
    final thread = now.chat?.messages ?? const <Message>[];
    for (final m in [
      // The newest of what is new: all before one already met was met.
      ...thread.reversed
          .where((m) => m.role == MessageRole.user)
          .takeWhile((m) => !_typed.contains(m.id)),
      ...now.steering,
    ]) {
      if (_typed.add(m.id) && _isTyped(m)) any = true;
    }
    return any;
  }

  static bool _isTyped(Message m) =>
      m.isPrompt && m.sender == null && m.spoken != true;

  void _supersede() {
    if (!_aloud) return;
    _aloud = false;
    _session.withdrawAsk();
    if (_open case final id?) {
      _session.completeHandOff(id, AgentReport.superseded.text);
      _open = null;
    } else {
      _session.tell(AgentReport.superseded.text);
    }
  }
}
