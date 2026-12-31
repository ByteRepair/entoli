import "dart:convert";

import "package:freezed_annotation/freezed_annotation.dart";

import "models.dart";
import "wired_skill.dart";

part "chat_log.freezed.dart";
part "chat_log.g.dart";

/// `conv.jsonl` is a log of these, one per line, appended as a turn happens and
/// never rewritten.

/// Why a turn stopped; its absence means the process died mid-turn. See
/// [ResumableTurn.resumable].
enum TurnEnd {
  done,

  aborted,

  error,

  /// Hit the step limit without finishing; resumable, like [error].
  stepLimit,
}

extension ResumableTurn on TurnEnd {
  /// Whether a turn that ended this way is one to offer to carry on; the reader
  /// and the controller must agree or the offer flickers on the next reload.
  bool get resumable => this == TurnEnd.error || this == TurnEnd.stepLimit;
}

@freezed
sealed class ChatRecord with _$ChatRecord {
  /// A message begins; [siblingOf] names the message it is an alternative to,
  /// and [replacesSibling] takes that one away and forgets what hangs below it.
  const factory ChatRecord.message({
    required String id,
    required MessageRole role,
    required DateTime createdAt,
    String? siblingOf,
    @Default(false) bool replacesSibling,

    /// The message this one comes after, where a merge placed it; [siblingOf]
    /// wins over it.
    @JsonKey(includeIfNull: false) String? follows,

    /// See [Message.references]; about the message, not a part of its own.
    @Default([]) List<String> references,

    /// See [Message.author].
    String? author,

    /// See [Message.addressees].
    @Default([]) List<String> addressees,

    /// See [Message.omadaOn].
    bool? omadaOn,

    /// See [Message.spoken].
    bool? spoken,

    /// See [Message.voiceContext].
    @JsonKey(includeIfNull: false) List<VoiceExchange>? voiceContext,

    /// See [Message.sender].
    MessageSender? sender,
  }) = MessageRecord;

  /// One part of a message; writing the same [index] again supersedes it.
  const factory ChatRecord.part({
    required String messageId,
    required int index,
    required MessagePart part,
  }) = PartRecord;

  /// More text on the end of the part at [index]; superseding the whole part on
  /// every chunk would rewrite the reply each time.
  const factory ChatRecord.append({
    required String messageId,
    required int index,
    required String text,
  }) = AppendRecord;

  /// The turn writing [messageId] is over; [addressees] and [context] ride the
  /// close because they are only known at the end. See [TurnEnd].
  const factory ChatRecord.turnEnd({
    required String messageId,
    required TurnEnd reason,
    @Default([]) List<String> addressees,
    ContextUsage? context,
  }) = TurnEndRecord;

  /// One model call of the reply [messageId] is over; the message's outputTokens
  /// sums these and its provider and model are the last's.
  const factory ChatRecord.usage({
    required String messageId,
    String? provider,
    String? model,
    int? outputTokens,
  }) = UsageRecord;

  /// Read [messageId] rather than whichever of its siblings was being read; the
  /// last one written wins, the way a superseded part does.
  const factory ChatRecord.select({required String messageId}) = SelectRecord;

  /// Forget [messageId] and everything below it; written rather than performed
  /// because truncating the log would rewrite it.
  const factory ChatRecord.rewind({required String messageId}) = RewindRecord;

  /// Forget [messageId] alone, what followed it now following what it did. See
  /// `ChatMerge`.
  const factory ChatRecord.prune({required String messageId}) = PruneRecord;

  /// A compaction: everything up to and including [upToMessageId] is summarized
  /// by [summary] for the model, and still on the log for the user to read.
  const factory ChatRecord.compaction({
    required String upToMessageId,
    required String summary,

    /// See [ConversationCompaction.chatTokens].
    int? chatTokens,

    /// See [ConversationCompaction.coveredParts].
    int? coveredParts,
  }) = CompactionRecord;

  factory ChatRecord.compactionOf(ConversationCompaction marker) =>
      ChatRecord.compaction(
        upToMessageId: marker.upToMessageId,
        summary: marker.summary,
        chatTokens: marker.chatTokens,
        coveredParts: marker.coveredParts,
      );

  /// Something that happened to the call [callId] after its turn, keyed by the
  /// call so it cannot collide with a turn still writing the reply that holds
  /// it.
  const factory ChatRecord.callEvent({
    required String callId,
    required String kind,
    @Default({}) Map<String, dynamic> data,
  }) = CallEventRecord;

  /// The reaction [messageId] is taken back; the message stays on the log. See
  /// [Retraction].
  const factory ChatRecord.retract({
    required String messageId,
    required Retraction retraction,
  }) = RetractRecord;

  /// The chat's goal changed, said after [afterMessageId] so a rewind past that
  /// message un-applies it. See "Goals" in
  /// `packages/entoli_core/lib/model/goals.md`.
  const factory ChatRecord.goal({
    required String afterMessageId,
    required GoalChange change,
    required String objective,
    String? reason,

    /// See [GoalMark.afterParts].
    int? afterParts,
  }) = GoalRecord;

  /// The chat's plan changed, said after [afterMessageId] so a rewind past that
  /// message un-applies it. [title] names the plan the mark is about. See
  /// "Plans" in `packages/entoli_core/lib/model/goals.md`.
  const factory ChatRecord.plan({
    required String afterMessageId,
    required PlanChange change,
    String? title,
    String? reason,

    /// See [PlanMark.afterParts].
    int? afterParts,
  }) = PlanRecord;

  factory ChatRecord.fromJson(Map<String, dynamic> json) =>
      _$ChatRecordFromJson(json);
}

/// What a log describes: the one thread through it that is on screen, and the
/// alternatives the messages on that thread sit among.
class Replayed {
  const Replayed({
    required this.messages,
    required this.branches,
    this.compactions = const [],
    this.callEvents = const {},
    this.goals = const [],
    this.planMarks = const [],
    this.calls = const {},
  });

  /// The thread being read, oldest message first.
  final List<Message> messages;

  /// For each message in [messages] that has any, every message written as an
  /// alternative to it, oldest first.
  final Map<String, List<String>> branches;

  /// The compaction markers on the thread being read, oldest first, each naming
  /// a message still on it.
  final List<ConversationCompaction> compactions;

  /// The ids of the calls on every thread the log still has.
  final Set<String> calls;

  /// See [Chat.callEvents].
  final Map<String, Map<String, Map<String, dynamic>>> callEvents;

  /// See [Chat.goals]: thread order, and log order after any one message.
  final List<GoalMark> goals;

  /// See [Chat.planMarks]: thread order, and log order after any one message.
  final List<PlanMark> planMarks;
}

/// The tree a log describes, folded one record at a time; the reader salvages
/// what it can.
class ChatTree {
  ChatTree.of(Iterable<ChatRecord> records) {
    records.forEach(_apply);
  }

  final nodes = <String, Message>{};

  /// What each message follows; null for one that opens the conversation.
  final parent = <String, String?>{};

  /// What follows each message, oldest first, the openings under null.
  final children = <String?, List<String>>{};

  final _shown = <String?, String>{};
  final _compactions = <String, ConversationCompaction>{};
  final _goals = <String, List<GoalMark>>{};
  final _planMarks = <String, List<PlanMark>>{};
  var _callEvents = <String, Map<String, Map<String, dynamic>>>{};

  /// The child of [of] the thread runs through: the one last selected, or
  /// failing that the newest. [_shown] only ever holds a child of [children],
  /// so there is nothing to check here.
  String? through(String? of) {
    final kids = children[of];
    if (kids == null || kids.isEmpty) return null;
    return _shown[of] ?? kids.last;
  }

  /// The thread being read, oldest first; walked from the root each time because
  /// a select or a delete can move it anywhere. It costs O(n·depth) — measured
  /// at a few milliseconds for several hundred messages — so it is left as the
  /// shorter code.
  Iterable<String> get thread sync* {
    for (var at = through(null); at != null; at = through(at)) {
      yield at;
    }
  }

  void _forget(String id) {
    final stack = [id];
    while (stack.isNotEmpty) {
      final at = stack.removeLast();
      stack.addAll(children.remove(at) ?? const []);
      nodes.remove(at);
      final of = parent.remove(at);
      children[of]?.remove(at);
      if (_shown[of] == at) _shown.remove(of);
    }
  }

  /// Forgets [id] alone: what followed it follows what it followed.
  void _prune(String id) {
    final of = parent[id];
    final orphans = children.remove(id) ?? const <String>[];
    final next = _shown.remove(id) ?? orphans.lastOrNull;
    for (final orphan in orphans) {
      parent[orphan] = of;
    }
    final siblings = children[of]!;
    final at = siblings.indexOf(id);
    siblings.replaceRange(at, at + 1, orphans);
    if (_shown[of] == id) {
      next == null ? _shown.remove(of) : _shown[of] = next;
    }
    nodes.remove(id);
    parent.remove(id);
  }

  void _apply(ChatRecord record) {
    switch (record) {
      case MessageRecord(
        :final id,
        :final role,
        :final createdAt,
        :final siblingOf,
        :final replacesSibling,
        :final follows,
        :final references,
        :final author,
        :final addressees,
        :final omadaOn,
        :final spoken,
        :final voiceContext,
        :final sender,
      ):
        // A branch of a message that has since been deleted goes on the end
        // instead, which is where it would have gone naming nothing at all.
        final beside = siblingOf != null && nodes.containsKey(siblingOf)
            ? siblingOf
            : null;
        final under = switch ((beside, follows)) {
          (final beside?, _) => parent[beside],
          (_, final follows?) when nodes.containsKey(follows) => follows,
          _ => thread.lastOrNull,
        };
        parent[id] = under;
        (children[under] ??= []).add(id);
        // A thread just written is the one being read, until a [SelectRecord]
        // further down the log says the user cycled off it.
        _shown[under] = id;
        nodes[id] = Message(
          id: id,
          role: role,
          createdAt: createdAt,
          references: references,
          author: author,
          addressees: addressees,
          omadaOn: omadaOn,
          spoken: spoken,
          voiceContext: voiceContext,
          sender: sender,
        );
        // After this one has joined them, so what it replaces is still there to
        // be found.
        if (beside != null && replacesSibling) _forget(beside);

      case SelectRecord(:final messageId):
        if (!nodes.containsKey(messageId)) return;
        _shown[parent[messageId]] = messageId;

      case PartRecord(:final messageId, :final index, :final part):
        final into = nodes[messageId];
        if (into == null || index < 0 || index > into.parts.length) return;
        final parts = List<MessagePart>.of(into.parts);
        if (index == parts.length) {
          parts.add(part);
        } else {
          parts[index] = part;
        }
        nodes[messageId] = into.copyWith(parts: parts);

      case AppendRecord(:final messageId, :final index, :final text):
        final into = nodes[messageId];
        if (into == null || index < 0 || index >= into.parts.length) return;
        final parts = List<MessagePart>.of(into.parts);
        parts[index] = withMoreText(parts[index], text);
        nodes[messageId] = into.copyWith(parts: parts);

      case TurnEndRecord(:final messageId, :final addressees, :final context):
        // A resumed turn closes again, and the last close's routing is the
        // reply's.
        final into = nodes[messageId];
        if (into == null || into.role != MessageRole.assistant) return;
        nodes[messageId] = into.copyWith(
          addressees: addressees,
          context: context ?? into.context,
        );

      case UsageRecord(
        :final messageId,
        :final provider,
        :final model,
        :final outputTokens,
      ):
        final into = nodes[messageId];
        if (into == null || into.role != MessageRole.assistant) return;
        nodes[messageId] = into.withUsage(provider, model, outputTokens);

      case RewindRecord(:final messageId):
        if (nodes.containsKey(messageId)) _forget(messageId);

      case PruneRecord(:final messageId):
        if (nodes.containsKey(messageId)) _prune(messageId);

      case RetractRecord(:final messageId, :final retraction):
        final into = nodes[messageId];
        if (into == null) return;
        nodes[messageId] = into.copyWith(retraction: retraction);

      case CompactionRecord(
        :final upToMessageId,
        :final summary,
        :final chatTokens,
        :final coveredParts,
      ):
        // Applied where the boundary is still live; keyed by the boundary, so a
        // marker written twice is the last one.
        if (nodes.containsKey(upToMessageId)) {
          _compactions[upToMessageId] = ConversationCompaction(
            upToMessageId: upToMessageId,
            summary: summary,
            chatTokens: chatTokens,
            coveredParts: coveredParts,
          );
        }

      case CallEventRecord(:final callId, :final kind, :final data):
        _callEvents = withCallEvent(_callEvents, callId, kind, data);

      case final GoalRecord goal:
        // Kept where the message it follows is live, as a compaction marker
        // is.
        if (nodes.containsKey(goal.afterMessageId)) {
          (_goals[goal.afterMessageId] ??= []).add(goal.mark);
        }

      case final PlanRecord plan:
        if (nodes.containsKey(plan.afterMessageId)) {
          (_planMarks[plan.afterMessageId] ??= []).add(plan.mark);
        }
    }
  }

  Replayed get replayed {
    final messages = <Message>[];
    final branches = <String, List<String>>{};
    // Thread order, not log order: a marker's place on the screen is where its
    // boundary is.
    final liveCompactions = <ConversationCompaction>[];
    final liveGoals = <GoalMark>[];
    final livePlanMarks = <PlanMark>[];
    for (final id in thread) {
      liveGoals.addAll(_goals[id] ?? const []);
      livePlanMarks.addAll(_planMarks[id] ?? const []);
      messages.add(nodes[id]!);
      final kids = children[parent[id]]!;
      if (kids.length > 1) branches[id] = List.unmodifiable(kids);
      final marker = _compactions[id];
      if (marker != null) liveCompactions.add(marker);
    }

    return Replayed(
      messages: messages,
      branches: branches,
      compactions: liveCompactions,
      callEvents: _callEvents,
      goals: liveGoals,
      planMarks: livePlanMarks,
      calls: {for (final node in nodes.values) ...node.toolResults.keys},
    );
  }
}

Replayed replayTree(Iterable<ChatRecord> records) =>
    ChatTree.of(records).replayed;

/// The thread a log describes; see [replayTree] for the branches beside it.
List<Message> replay(Iterable<ChatRecord> records) =>
    replayTree(records).messages;

/// The chat a log describes; both stores load through here, so one that reads
/// the conversation and forgets the turn cannot exist.
Chat chatFrom(ChatState state, List<ChatRecord> records) {
  final replayed = replayTree(records);
  return Chat(
    state: state,
    messages: replayed.messages,
    branches: replayed.branches,
    unfinished: endsUnfinished(replayed.messages, records),
    cutOff: endsCutOff(replayed.messages, records),
    compactions: replayed.compactions,
    callEvents: replayed.callEvents,
    goals: replayed.goals,
    planMarks: replayed.planMarks,
  );
}

/// Whether a turn [prompt] opened is one Continue could carry on; false for a
/// `!` command and a wired callback that runs no model.
bool carriesOn(Message prompt) => answeredByModel(prompt.plainText);

/// Whether the log stops in the middle of a turn: the last message is a reply,
/// and nothing closed it. See "Carrying on an interrupted turn" in
/// `packages/entoli_core/lib/model/resuming.md`.
bool endsUnfinished(List<Message> messages, List<ChatRecord> records) =>
    switch (_lastEnd(messages, records)) {
      null => false,
      (ended: final ended) => ended?.resumable ?? true,
    };

/// Whether the log stops in a turn that never ended: cut off rather than
/// given up.
bool endsCutOff(List<Message> messages, List<ChatRecord> records) =>
    switch (_lastEnd(messages, records)) {
      null => false,
      (ended: final ended) => ended == null,
    };

/// How the turn the log stops in ended, its end null where none was written;
/// null itself where the log does not stop in one Continue could carry on.
({TurnEnd? ended})? _lastEnd(List<Message> messages, List<ChatRecord> records) {
  final last = messages.lastOrNull;
  if (last == null || last.role != MessageRole.assistant) return null;
  // A sub-agent's transcript is the reply alone, so there is not always one.
  final prompt = messages.length < 2 ? null : messages[messages.length - 2];
  if (prompt != null && !carriesOn(prompt)) return null;
  TurnEnd? ended;
  for (final record in records) {
    if (record is TurnEndRecord && record.messageId == last.id) {
      ended = record.reason;
    }
  }
  return (ended: ended);
}

/// The two parts an [AppendRecord] can land on; anything else is left alone.
MessagePart withMoreText(MessagePart part, String text) => switch (part) {
  TextPart(text: final had) => part.copyWith(text: "$had$text"),
  ReasoningPart(text: final had) => part.copyWith(text: "$had$text"),
  _ => part,
};

/// The text [part] has beyond [was], when growing is the only thing that
/// happened to it; null means it changed some other way and has to be written
/// whole — a thinking block timed and signed as it closes is the case that
/// matters.
String? textGrownFrom(MessagePart was, MessagePart part) {
  final had = _growingText(was);
  final now = _growingText(part);
  if (had == null || now == null) return null;
  if (now.length <= had.length) return null;
  final grew = now.substring(had.length);
  // Asking [withMoreText] rather than comparing the fields by hand, so a field
  // added to a part cannot quietly start being dropped by an append.
  return withMoreText(was, grew) == part ? grew : null;
}

String? _growingText(MessagePart part) => switch (part) {
  TextPart(:final text) || ReasoningPart(:final text) => text,
  _ => null,
};

/// The records [messages] are made of: each message, then each part it already
/// has; [siblingOf] and [replacing] apply to the first.
List<ChatRecord> recordsOf(
  List<Message> messages, {
  String? siblingOf,
  bool replacing = false,
}) => [
  for (final (at, message) in messages.indexed) ...[
    ChatRecord.message(
      id: message.id,
      role: message.role,
      createdAt: message.createdAt,
      references: message.references,
      author: message.author,
      addressees: message.addressees,
      omadaOn: message.omadaOn,
      spoken: message.spoken,
      voiceContext: message.voiceContext,
      sender: message.sender,
      siblingOf: at == 0 ? siblingOf : null,
      replacesSibling: at == 0 && replacing,
    ),
    for (final (index, part) in message.parts.indexed)
      ChatRecord.part(messageId: message.id, index: index, part: part),
  ],
];

/// The log's own encoding, so the one place that describes the format is the
/// one that reads and writes it.
String encodeLog(Iterable<ChatRecord> records) =>
    records.map((r) => "${jsonEncode(r.toJson())}\n").join();

/// Records out of a log, stopping at the first line that will not parse; a broken
/// line is where a kill landed mid-append.
List<ChatRecord> decodeLog(String text) {
  final records = <ChatRecord>[];
  // `split` rather than `convert`: the whole file is already one string, and
  // materialising a list of every line again doubles that for nothing.
  for (final line in LineSplitter.split(text)) {
    if (line.isEmpty) continue;
    try {
      records.add(
        ChatRecord.fromJson(jsonDecode(line) as Map<String, dynamic>),
      );
    } catch (_) {
      break;
    }
  }
  return records;
}

/// The goal change a `goal` record holds, as the chat carries it — one
/// construction for the replay and the room's live copy.
extension GoalRecordMark on GoalRecord {
  GoalMark get mark => GoalMark(
    afterMessageId: afterMessageId,
    change: change,
    objective: objective,
    reason: reason,
    afterParts: afterParts,
  );
}

/// The plan change a `plan` record holds, as the chat carries it — one
/// construction for the replay and the room's live copy.
extension PlanRecordMark on PlanRecord {
  PlanMark get mark => PlanMark(
    afterMessageId: afterMessageId,
    change: change,
    title: title,
    reason: reason,
    afterParts: afterParts,
  );
}
