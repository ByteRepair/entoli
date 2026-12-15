import "dart:async";

import "package:entoli_core/model/live_voice.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/room/room_state.dart";

import "agent_report.dart";
import "live_hand_offs.dart";

/// What the agent does in the chat, told to the model holding the
/// conversation. Text is an answer or a step on the way by where it stands in
/// the turn: one a tool call follows is narration, and what stands after the
/// last when the turn ends is the answer.
class LiveReports {
  LiveReports(this._session, this._handOffs);

  final LiveSession _session;
  final LiveHandOffs _handOffs;

  /// How long narration gathers, so a turn of quick steps is told in a few
  /// reports rather than one a step.
  static const gatherFor = Duration(seconds: 4);
  Timer? _due;

  ChatViewState? _now;

  /// The messages with nothing more to tell, and how many of its parts each
  /// other reply has been told up to.
  Set<String> _done = {};
  final _told = <String, int>{};

  /// The approvals and questions told of, by id.
  final _waits = <String>{};

  /// Takes what [view] holds for told.
  void join(ChatViewState view) {
    _now = view;
    final thread = view.chat?.messages ?? const <Message>[];
    _done = {for (final m in thread) m.id};
    final reply = thread.lastOrNull;
    if (view.isRunning && reply?.role == MessageRole.assistant) {
      _done.remove(reply!.id);
      _told[reply.id] = reply.parts.length;
    }
  }

  void follow(ChatViewState? was, ChatViewState now) {
    _now = now;
    _tellWaits(now);
    if (now.isRunning) {
      if (_due == null && _replies.any((r) => _narration(r).isNotEmpty)) {
        _due = Timer(gatherFor, _tellProgress);
      }
    } else if (was?.isRunning ?? false) {
      _tellAnswer();
    }
  }

  void close() => _due?.cancel();

  /// The replies with something left to tell, oldest first.
  List<Message> get _replies => [
    ...?_now?.chat?.messages.reversed
        .takeWhile((m) => !_done.contains(m.id))
        .where((m) => m.role == MessageRole.assistant),
  ].reversed.toList();

  static int _lastCall(Message reply) =>
      reply.parts.lastIndexWhere((p) => p is ToolCallPart);

  /// What [reply] says from part [from] until part [to].
  static String _text(Message reply, int from, [int? to]) => reply.parts
      .take(to ?? reply.parts.length)
      .skip(from)
      .whereType<TextPart>()
      .map((p) => p.text.trim())
      .where((t) => t.isNotEmpty)
      .join("\n\n");

  int _toldOf(Message reply) => _told[reply.id] ?? 0;

  String _narration(Message reply) =>
      _text(reply, _toldOf(reply), _lastCall(reply) + 1);

  void _tellProgress() {
    _due = null;
    final said = [for (final r in _replies) (r, _narration(r))];
    for (final (reply, _) in said) {
      final upTo = _lastCall(reply) + 1;
      if (upTo > _toldOf(reply)) _told[reply.id] = upTo;
    }
    final text = _joined(said);
    if (text.isEmpty) return;
    _session.tell(AgentReport.progress(text).text);
    if (_handOffs.isAloud) _session.askReply();
  }

  void _tellWaits(ChatViewState now) {
    final reports = [
      for (final approval in now.approvals.values.expand((a) => a))
        if (_waits.add(approval.id))
          AgentReport.approval(approval.argumentsText ?? approval.toolName),
      for (final ask in now.questions.values.expand((q) => q))
        if (_waits.add(ask.id))
          AgentReport.questions(ask.questions.map((q) => q.question)),
    ];
    if (reports.isEmpty) return;
    for (final report in reports) {
      _session.tell(report.text);
    }
    _session.askReply();
  }

  void _tellAnswer() {
    _due?.cancel();
    _due = null;
    final replies = _replies;
    final answer = _joined([for (final r in replies) (r, _answer(r))]);
    final error = replies
        .expand((r) => r.parts)
        .whereType<ErrorPart>()
        .lastOrNull;
    _handOffs.answer(
      error != null
          ? AgentReport.failed(error.message)
          : answer.isEmpty
          ? AgentReport.nothing
          : AgentReport.answer(answer),
    );
    _told.clear();
    _done = {...?_now?.chat?.messages.map((m) => m.id)};
  }

  /// What stands after its last tool call, or else what it said last.
  String _answer(Message reply) {
    final told = _toldOf(reply);
    final after = _lastCall(reply) + 1;
    final last = _text(reply, after > told ? after : told);
    return last.isEmpty ? _text(reply, told) : last;
  }

  /// Each under its author's handle where more than one has something to say.
  static String _joined(List<(Message, String)> said) {
    final spoke = [
      for (final (reply, text) in said)
        if (text.isNotEmpty) (reply, text),
    ];
    if (spoke.length < 2) return spoke.map((s) => s.$2).join();
    return [
      for (final (reply, text) in spoke) "${reply.author}: $text",
    ].join("\n\n");
  }
}
