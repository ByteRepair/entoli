import "dart:async";

import "package:collection/collection.dart";
import "package:uuid/uuid.dart";

import "chat_log.dart" show TurnEnd;
import "chat_store.dart";
import "conversation_ref.dart";
import "log.dart";
import "models.dart"
    show Chat, JobEnd, MessageParts, MessageRole, MessageSender, SteerPart;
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

  /// What a later launch needs of it: how it reads, and whether it wakes.
  Map<String, Object?> toJson() => {
    "key": key,
    "note": note,
    "notification": notification,
  };
}

/// A report a launch before this one received and nobody heard: its words,
/// kept on disk until they are.
final class KeptReport extends BackgroundReport {
  const KeptReport({required this.key, required this.note, this.notification});

  /// Null where [json] is not one.
  static KeptReport? fromJson(Object? json) => switch (json) {
    {"key": final String key, "note": final String note} => KeptReport(
      key: key,
      note: note,
      notification: switch (json["notification"]) {
        final String notification => notification,
        _ => null,
      },
    ),
    _ => null,
  };

  @override
  final String key;
  @override
  final String note;
  @override
  final String? notification;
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

  /// How [chat]'s turn writing [replyId] ended with [end]; null where the
  /// reply is not on its thread.
  static SessionReport? ofTurn(Chat chat, String replyId, TurnEnd? end) {
    final messages = chat.messages;
    final at = messages.indexWhere((m) => m.id == replyId);
    if (at < 0) return null;
    final reply = messages[at];
    // Read off the log, so it holds after a restart: the say that opened
    // the turn, or one steered into it. A wake turn is whoever's said what
    // it carries on, so the app's wakes before it are passed over.
    final opener = messages
        .take(at)
        .lastWhereOrNull(
          (m) => m.role == MessageRole.user && m.sender != MessageSender.app,
        );
    const agent = MessageSender.parentAgent;
    return SessionReport(
      chatId: chat.state.id,
      title: chat.state.title,
      end: end,
      reply: reply.plainText,
      asked:
          opener?.sender == agent ||
          reply.parts.whereType<SteerPart>().any(
            (p) => p.message.sender == agent,
          ),
    );
  }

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
  ChatInbox([this._changed]);

  /// Called as what is unheard changes, for it to be kept.
  final void Function()? _changed;

  /// The inbox of a chat that is gone: what is posted to it reaches nobody.
  ChatInbox.closed() : _changed = null {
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
    _changed?.call();
    _posted.add(report);
  }

  /// [kept], from a launch before this one, unheard still: added under
  /// what this one has, without being posted again.
  void restore(List<BackgroundReport> kept) {
    if (closed) return;
    final had = {..._unheard};
    _unheard
      ..clear()
      ..addAll({for (final report in kept) report.key: report})
      ..addAll(had);
  }

  /// The reports the agent has not heard yet, oldest first.
  List<BackgroundReport> get unheard => [..._unheard.values];

  /// The agent was told [report] some other way: a wake.
  void told(BackgroundReport report) {
    if (_unheard.remove(report.key) != null) _changed?.call();
  }

  /// Every unheard report's note, once each: what the next tool result says.
  List<String> takeNotes() {
    final notes = [for (final report in _unheard.values) report.note];
    _unheard.clear();
    if (notes.isNotEmpty) _changed?.call();
    return notes;
  }

  Future<void> close() {
    _unheard.clear();
    return _posted.close();
  }
}

/// Every conversation's [ChatInbox] — a chat's and each sub-agent's — held
/// for as long as the app runs, and what is unheard in a chat's kept in
/// [_store] so a report a launch received outlives it.
class ChatInboxes {
  ChatInboxes([this._store]);

  final ChatStore? _store;
  final _inboxes = <ConversationRef, ChatInbox>{};

  /// The chats whose kept reports this launch has read back, or is reading.
  final _restored = <String, Future<void>>{};

  /// Each chat's last write, the next one after it.
  final _saving = <String, Future<void>>{};

  /// The chats closed, whose inboxes are not made again: a report landing
  /// after its chat was deleted reaches nobody, and holds nothing.
  final _gone = <String>{};

  ChatInbox of(ConversationRef ref) => _gone.contains(ref.chatId)
      ? ChatInbox.closed()
      : _inboxes.putIfAbsent(ref, () => ChatInbox(() => _save(ref.chatId)));

  /// Read back what [chatId] had unheard when a launch before this one
  /// went: once, before its rooms ask after it.
  Future<void> restore(String chatId) {
    final store = _store;
    if (store == null) return Future.value();
    return _restored[chatId] ??= store
        .loadUnheard(chatId)
        .catchError((Object e) {
          // Unread, it is written over by what this launch keeps.
          logFailure("inbox", "could not read $chatId's kept reports", e);
          return const <String, List<Object?>>{};
        })
        .then((kept) {
          if (_gone.contains(chatId)) return;
          for (final MapEntry(:key, :value) in kept.entries) {
            final [_, ...agents] = key.split("/");
            final ref = agents.fold(
              ConversationRef.chat(chatId),
              (ref, id) => ref.child(id),
            );
            of(ref).restore([...value.map(KeptReport.fromJson).nonNulls]);
          }
        });
  }

  /// Keep what [chatId]'s conversations have unheard, after what was kept
  /// before is read back, so this launch's reports do not write over it.
  void _save(String chatId) {
    final store = _store;
    if (store == null) return;
    final saved = (_saving[chatId] ?? Future.value())
        .then((_) => restore(chatId))
        .then((_) {
          if (_gone.contains(chatId)) return null;
          return store.saveUnheard(chatId, {
            for (final MapEntry(key: ref, value: inbox) in _inboxes.entries)
              if (ref.chatId == chatId && inbox.unheard.isNotEmpty)
                ref.key: [for (final report in inbox.unheard) report.toJson()],
          });
        })
        .catchError((Object e) {
          logFailure("inbox", "could not keep $chatId's reports", e);
        });
    _saving[chatId] = saved;
  }

  /// The chat's own inbox.
  ChatInbox forChat(String chatId) => of(ConversationRef.chat(chatId));

  /// Close the inboxes of [chatId] and of every sub-agent in it.
  Future<void> closeChat(String chatId) async {
    _gone.add(chatId);
    // Landed before the chat's directory goes, not into it as it does.
    await _saving.remove(chatId);
    final refs = [
      for (final ref in _inboxes.keys)
        if (ref.chatId == chatId) ref,
    ];
    await Future.wait([for (final ref in refs) _inboxes.remove(ref)!.close()]);
  }

  /// The app is going: what is being kept lands first.
  Future<void> close() async {
    await Future.wait(_saving.values);
    await Future.wait(
      {for (final ref in _inboxes.keys) ref.chatId}.map(closeChat),
    );
  }
}
