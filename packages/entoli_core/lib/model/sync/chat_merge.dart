import "dart:convert";

import "package:collection/collection.dart";
import "package:uuid/uuid.dart";

import "../chat_log.dart";

/// One conversation that went on in two places, brought back together.
///
/// Every message either copy has is kept unless the other deleted it: a log
/// is never rewritten, so one a log mentions and no longer holds is one its
/// device deleted. What both added after the same message is a branch there,
/// and a reply to a message since deleted follows what that one followed.
///
/// The merge is what [ours] is still missing, as [records] to append to it.
/// Merging the same copy again finds nothing to add.
class ChatMerge {
  ChatMerge({
    required Iterable<ChatRecord> ours,
    required Iterable<ChatRecord> theirs,
  }) : _ours = _Copy(ours),
       _theirs = _Copy(theirs);

  final _Copy _ours;
  final _Copy _theirs;

  /// Where one of their messages landed under another id: see [_grow].
  final _moved = <String, String>{};

  /// The messages of theirs added here.
  final _added = <String>{};

  late final List<ChatRecord> records = [
    ..._messages(),
    ..._notes(),
    ..._selections(),
    for (final id in _theirs.deleted)
      if (_ours.tree.nodes.containsKey(id)) ChatRecord.prune(messageId: id),
  ];

  /// Whether one of their messages is in the merged conversation.
  bool _kept(String id) =>
      _theirs.tree.nodes.containsKey(id) && !_ours.deleted.contains(id);

  /// What [id] follows once merged; null opens the conversation.
  String? _parent(String id) {
    var at = _theirs.tree.parent[id];
    while (at != null && !_kept(at)) {
      at = _theirs.tree.parent[at];
    }
    return _moved[at] ?? at;
  }

  Iterable<ChatRecord> _messages() sync* {
    // Anything opening a conversation that already has an opening stands
    // beside it.
    var opening = _ours.tree.children[null]?.firstOrNull;
    for (final id in _theirs.messages.where(_kept)) {
      if (_ours.tree.nodes.containsKey(id)) {
        yield* _grow(id);
        continue;
      }
      final follows = _parent(id);
      yield _theirs.openings[id]!.copyWith(
        follows: follows,
        siblingOf: follows == null ? opening : null,
        replacesSibling: false,
      );
      yield* _theirs.bodyOf(id);
      _added.add(id);
      if (follows == null) opening ??= id;
    }
  }

  /// What their copy of a message both hold says beyond ours. Where each side
  /// went on with it in its own words, theirs stands beside ours, under an id
  /// any device would give it.
  Iterable<ChatRecord> _grow(String id) sync* {
    final ours = _ours.linesOf(id);
    final theirs = _theirs.linesOf(id);
    final shared = _sharedLength(ours, theirs);
    final more = _theirs.bodyOf(id).skip(shared).toList();
    if (shared == ours.length) {
      yield* more;
    } else if (more.any((r) => r is PartRecord || r is AppendRecord)) {
      final beside = const Uuid().v5(
        Namespace.url.value,
        "$id ${theirs.join()}",
      );
      _moved[id] = beside;
      if (_ours.openings.containsKey(beside)) return;
      _added.add(beside);
      yield _theirs.openings[id]!.copyWith(
        id: beside,
        siblingOf: id,
        replacesSibling: false,
      );
      yield* [for (final r in _theirs.bodyOf(id)) _about(r, beside)];
    } else {
      yield* more.whereNot((r) => ours.contains(jsonEncode(r)));
    }
  }

  static int _sharedLength(List<String> a, List<String> b) {
    var at = 0;
    while (at < a.length && at < b.length && a[at] == b[at]) {
      at++;
    }
    return at;
  }

  static ChatRecord _about(ChatRecord record, String id) => switch (record) {
    final PartRecord r => r.copyWith(messageId: id),
    final AppendRecord r => r.copyWith(messageId: id),
    final TurnEndRecord r => r.copyWith(messageId: id),
    final UsageRecord r => r.copyWith(messageId: id),
    final RetractRecord r => r.copyWith(messageId: id),
    _ => record,
  };

  /// Their compactions, goals and calls' ends that ours lacks.
  Iterable<ChatRecord> _notes() {
    final held = {for (final note in _ours.notes) jsonEncode(note)};
    return _theirs.notes.where((note) => !held.contains(jsonEncode(note)));
  }

  /// A message just added is read at once; where that would turn the reader
  /// off a thread of their own, or onto one the other device was not
  /// reading, it is turned back.
  Iterable<ChatRecord> _selections() sync* {
    for (final at in _ours.tree.children.keys) {
      final reading = _ours.tree.through(at);
      if (reading == null) continue;
      final forked = _added.any(
        (id) => _theirs.tree.nodes.containsKey(id)
            ? _parent(id) == at
            : _moved.entries.any(
                (e) => e.value == id && _ours.tree.parent[e.key] == at,
              ),
      );
      if (forked) yield ChatRecord.select(messageId: reading);
    }
    for (final at in [null, ..._added]) {
      if (at == null && _ours.tree.nodes.isNotEmpty) continue;
      final reading = _theirs.tree.through(at);
      if (reading != null && _added.contains(reading)) {
        yield ChatRecord.select(messageId: reading);
      }
    }
  }
}

/// One device's log, read for a merge.
class _Copy {
  _Copy(Iterable<ChatRecord> records) : tree = ChatTree.of(records) {
    for (final record in records) {
      switch (record) {
        case final MessageRecord r:
          openings[r.id] = r;
        case RewindRecord(:final messageId) || PruneRecord(:final messageId):
          _named.add(messageId);
        case PartRecord(:final messageId) ||
            AppendRecord(:final messageId) ||
            TurnEndRecord(:final messageId) ||
            UsageRecord(:final messageId) ||
            RetractRecord(:final messageId):
          (_bodies[messageId] ??= []).add(record);
        case CompactionRecord() || CallEventRecord() || GoalRecord():
          notes.add(record);
        case SelectRecord():
          break;
      }
    }
  }

  final ChatTree tree;
  final openings = <String, MessageRecord>{};
  final notes = <ChatRecord>[];
  final _bodies = <String, List<ChatRecord>>{};
  final _named = <String>{};

  /// The messages this device has had and has no more.
  late final Set<String> deleted = {
    ...openings.keys,
    ..._named,
  }.difference(tree.nodes.keys.toSet());

  /// Every message, each after the one it follows.
  Iterable<String> get messages sync* {
    final pending = [...?tree.children[null]?.reversed];
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      yield id;
      pending.addAll(tree.children[id]?.reversed ?? const []);
    }
  }

  List<ChatRecord> bodyOf(String id) => _bodies[id] ?? const [];

  List<String> linesOf(String id) => [
    for (final record in bodyOf(id)) jsonEncode(record),
  ];
}
