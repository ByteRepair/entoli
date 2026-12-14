import "dart:async";

import "package:uuid/uuid.dart";

import "chat_log.dart" show TurnEnd;
import "conversation_ref.dart";
import "models.dart" show JobEnd;
import "shell_job.dart" show firstLine, jobEndedNotification;
import "system_notification.dart";

/// What a turn left running, said back to the agent once it is over: a
/// background job's end, a background sub-agent's answer, a sub-session's
/// reply. Each kind says for itself how it reads on the next tool result
/// ([note]) and what it says when it wakes the agent between turns
/// ([notification]), so the inbox and the room never ask which kind it is.
/// See "Hearing what was left running" in `packages/entoli_core/lib/agent/AGENTS.md`.
sealed class BackgroundReport {
  const BackgroundReport();

  /// Unique within its chat: a report a wake told is not noted again.
  String get key;

  /// The line the next tool result carries.
  String get note;

  /// What a wake between turns says, or null where this wakes nobody.
  String? get notification;
}

/// A background job ended. One that was stopped wakes nobody: whoever
/// stopped it knows.
final class JobReport extends BackgroundReport {
  const JobReport({
    required this.callId,
    required this.command,
    required this.end,
  });

  /// The `bash` call that started the job.
  final String callId;
  final String command;
  final JobEnd end;

  @override
  String get key => "job:${end.jobId}";

  @override
  String get note =>
      "Background job ${end.jobId} (`${firstLine(command)}`) "
      "${end.exitCode == null ? "was stopped" : "exited with code ${end.exitCode}"}.";

  @override
  String? get notification => switch (end.exitCode) {
    null => null,
    final code => jobEndedNotification(
      jobId: end.jobId,
      command: command,
      exitCode: code,
      tail: end.tail,
    ),
  };
}

/// A sub-agent answered the call [callId] — the `task` that started it, or
/// a `send_message` that carried it on — where nobody was waiting for the
/// answer: it ran in the background, or the message reached it while it
/// worked. One that was stopped wakes nobody, as a job does.
final class SubAgentReport extends BackgroundReport {
  const SubAgentReport({
    required this.agentId,
    required this.agent,
    required this.callId,
    required this.output,
    this.failed = false,
    this.stopped = false,
  });

  final String agentId;

  /// The `@agent` it runs as, sigil off.
  final String agent;
  final String callId;
  final String output;
  final bool failed;
  final bool stopped;

  @override
  String get key => "agent:$callId";

  String get _headline => stopped
      ? "Sub-agent $agentId (@$agent) was stopped."
      : failed
      ? "Sub-agent $agentId (@$agent) failed."
      : "Sub-agent $agentId (@$agent) finished.";

  @override
  String get note =>
      [_headline, if (output.trim().isNotEmpty) output.trim()].join("\n");

  @override
  String? get notification => stopped
      ? null
      : systemNotification([
          _headline,
          if (output.trim().isNotEmpty) ...["Its report:", output.trim()],
        ]);
}

/// A sub-agent or sub-session at work said something to the conversation
/// that started it, with `send_message` to its parent: a question, or word of
/// what it found so far. Heard mid-turn on the next tool result, or as a wake
/// where the parent is idle, as any report is.
final class ParentMessage extends BackgroundReport {
  ParentMessage({required this.from, required this.id, required this.text})
    : key = "message:${const Uuid().v4()}";

  /// Who said it, as the parent knows them: `Sub-agent s1 (@explore)`.
  final String from;

  /// What `send_message` answers it by.
  final String id;
  final String text;

  /// Its own: a child may say several things.
  @override
  final String key;

  String get _headline =>
      "$from says, while it works (`send_message` to $id to answer):";

  @override
  String get note => "$_headline\n${text.trim()}";

  @override
  String? get notification => systemNotification([_headline, text.trim()]);
}

/// A sub-session ended a turn, with [reply] as what it said last. Only one
/// the agent [asked] for wakes it; the rest, the turns the user drove there,
/// wait for its next step.
final class SessionReport extends BackgroundReport {
  SessionReport({
    required this.chatId,
    required this.title,
    required this.end,
    required this.reply,
    required this.asked,
  }) : key = "session:${const Uuid().v4()}";

  final String chatId;
  final String title;

  /// How the turn ended; null where it was cut off, to carry on.
  final TurnEnd? end;
  final String reply;

  /// Whether the parent asked for the turn, rather than the user.
  final bool asked;

  /// Its own, since a sub-session reports once for every turn it is sent.
  @override
  final String key;

  String get _headline {
    final ended = switch (end) {
      TurnEnd.done => "finished",
      TurnEnd.error => "stopped on an error in",
      TurnEnd.stepLimit => "ran out of steps in",
      TurnEnd.aborted => "was stopped in",
      null => "was interrupted in",
    };
    final turn = asked ? "the turn you started" : "a turn you did not start";
    return 'Sub-session $chatId ("$title") $ended $turn.';
  }

  @override
  String get note =>
      [_headline, if (reply.trim().isNotEmpty) reply.trim()].join("\n");

  @override
  String? get notification => !asked || end == TurnEnd.aborted
      ? null
      : systemNotification([
          _headline,
          if (reply.trim().isNotEmpty) ...["Its last reply:", reply.trim()],
        ]);
}

/// One conversation's reports, held by the backend so they outlive the turn
/// that started what they report on. A report is unheard until a tool result
/// carries its note or a wake tells it; the room asks after the unheard ones
/// once a turn is over.
class ChatInbox {
  ChatInbox();

  /// The inbox of a chat that is gone: what is posted to it reaches nobody.
  ChatInbox.closed() {
    _posted.close();
  }

  /// By key, oldest first.
  final _unheard = <String, BackgroundReport>{};

  // Synchronous, so a listener has the report before whoever posted it moves
  // on: a job's end reaches the chat before the job leaves the running list.
  final _posted = StreamController<BackgroundReport>.broadcast(sync: true);

  /// Each report as it is posted.
  Stream<BackgroundReport> get posted => _posted.stream;

  /// Whether its chat is gone.
  bool get closed => _posted.isClosed;

  void post(BackgroundReport report) {
    if (closed) return;
    _unheard[report.key] = report;
    _posted.add(report);
  }

  /// The reports the agent has not heard yet, oldest first.
  List<BackgroundReport> get unheard => [..._unheard.values];

  /// The agent was told [report] some other way: a wake.
  void told(BackgroundReport report) => _unheard.remove(report.key);

  /// Every unheard report's note, once each: what the next tool result says.
  List<String> takeNotes() {
    final notes = [for (final report in _unheard.values) report.note];
    _unheard.clear();
    return notes;
  }

  Future<void> close() {
    _unheard.clear();
    return _posted.close();
  }
}

/// Every conversation's [ChatInbox] — a chat's and each sub-agent's — held
/// for as long as the app runs.
class ChatInboxes {
  final _inboxes = <ConversationRef, ChatInbox>{};

  /// The chats closed, whose inboxes are not made again: a report landing
  /// after its chat was deleted reaches nobody, and holds nothing.
  final _gone = <String>{};

  ChatInbox of(ConversationRef ref) => _gone.contains(ref.chatId)
      ? ChatInbox.closed()
      : _inboxes.putIfAbsent(ref, ChatInbox.new);

  /// The chat's own inbox.
  ChatInbox forChat(String chatId) => of(ConversationRef.chat(chatId));

  /// Close the inboxes of [chatId] and of every sub-agent in it.
  Future<void> closeChat(String chatId) async {
    _gone.add(chatId);
    final refs = [
      for (final ref in _inboxes.keys)
        if (ref.chatId == chatId) ref,
    ];
    await Future.wait([for (final ref in refs) _inboxes.remove(ref)!.close()]);
  }

  Future<void> close() =>
      Future.wait({for (final ref in _inboxes.keys) ref.chatId}.map(closeChat));
}
