import "dart:async";

import "package:flutter/foundation.dart" show protected;

import "../chat_log.dart";
import "../models.dart";
import "../wired_skill.dart";
import "../work.dart";
import "room_command.dart";
import "room_log.dart";
import "room_view.dart";
import "turn.dart";

/// The chat's tracked work — a goal or a plan — as the room writes it and the
/// log keeps it. Every change is a record after a message, and the work as it
/// stands is what those records fold to; the room is the one writer. A chat
/// holds one kind at a time: the newest takes it over from what stood before,
/// which is cleared. See "Tracked work" in
/// `packages/entoli_core/lib/model/goals.md`.
///
/// [S] is the work as it stands, [C] the change that moves it, [R] the record
/// the log keeps, and [D] the kind's own content a mark carries — a goal's
/// objective, a plan's title.
abstract class TrackedWork<
  S extends WorkState,
  C extends WorkChange,
  R extends ChatRecord,
  D
>
    implements RoomCommand {
  TrackedWork(
    this.view,
    this.log, {
    required this.say,
    required this.note,
    required this.clearsOther,
  });

  @protected
  final RoomView view;

  @protected
  final RoomLog log;

  /// Say [text] to the room as its own turn: now, or queued behind what runs.
  @protected
  final Future<void> Function(String text) say;

  /// Write [text] down as a message nobody answers.
  @protected
  final Future<void> Function(String text) note;

  /// The clear mark the other kind leaves after [after], where its work
  /// stands: written with the mark that starts this work, so the hand-over is
  /// one line of the log. [afterParts] places it as the starting mark is.
  @protected
  final ChatRecord? Function(String after, int? afterParts) clearsOther;

  /// The work as it stands in the chat on screen.
  S? get current => switch (view.chat) {
    final chat? => stateOf(chat),
    _ => null,
  };

  /// The work [chat]'s marks fold to.
  @protected
  S? stateOf(Chat chat);

  /// The command [arguments] names.
  @protected
  WorkCommand<S, C, D> commandOf(String arguments);

  /// The record [change] leaves after [afterMessageId], carrying [detail] and
  /// [reason], where there is one, and [afterParts] where it landed inside a
  /// reply still being written.
  @protected
  R recordOf(
    C change,
    String afterMessageId,
    D detail, {
    String? reason,
    int? afterParts,
  });

  /// Writes the row a command that changed nothing leaves, saying what [work]
  /// as it stands found, after [after] or the last message.
  @protected
  Future<void> writeAnswered(S? work, {String? after});

  /// Whether a goal or plan command waits its turn: the two kinds hand over
  /// to each other, so one sent now goes behind it either way.
  @protected
  bool workWaits() => view.state.queued.any(
    (say) => switch (wiredSkillFromText(say.plainText)) {
      (skill: WiredSkill.goal || WiredSkill.plan, arguments: _) => true,
      _ => false,
    },
  );

  /// The clear mark this work leaves after [after] — what its clear command
  /// records, with [reason] in place of the command's — or null where no work
  /// stands. The other kind's start writes it beside its own mark.
  R? clearRecord(String reason, String after, {int? afterParts}) {
    if (commandOf(workClearWord).onWork(current) case WorkMoves(
      :final change,
      :final entry,
    )) {
      return recordOf(
        change,
        after,
        entry.detail,
        reason: reason,
        afterParts: afterParts,
      );
    }
    return null;
  }

  /// What the user's command at [arguments] does: the command itself says.
  /// Behind a command still waiting its turn, every one waits too, so they
  /// apply in the order sent.
  @override
  Future<void> sent(String arguments) async {
    final command = commandOf(arguments);
    final work = current;
    if (workWaits()) return say(command.text);
    switch (command.onWork(work)) {
      case WorkAnswers():
        await answer(command.text, work);
      case WorkMoves(:final change, :final entry):
        await write(change, entry);
      case WorkStarts():
        await say(command.text);
    }
  }

  /// Decided again against the work as it stands when the turn opens, the
  /// command having waited: one that starts work writes its mark after the
  /// prompt and goes to the model; one that no longer does is the turn.
  @override
  bool opened(Turn turn, Message prompt, String arguments) {
    final work = current;
    switch (commandOf(arguments).onWork(work)) {
      case WorkStarts(:final change, :final entry):
        unawaited(write(change, entry, after: prompt.id));
        return false;
      case WorkMoves(:final change, :final entry):
        unawaited(
          turn.runInstead(() async {
            await write(change, entry, after: prompt.id);
            return null;
          }),
        );
      case WorkAnswers():
        unawaited(
          turn.runInstead(() async {
            await writeAnswered(work, after: prompt.id);
            return null;
          }),
        );
    }
    return true;
  }

  /// Writes [change] with [entry] after [after], or after the last message
  /// where none is named; the chat on screen has it at once, so a running turn
  /// reads it at its next stop. A mark that starts this work replaces the
  /// other kind: its clear goes in the same append, so the log holds the
  /// hand-over whole.
  @protected
  Future<void> write(
    C change,
    WorkEntry<D> entry, {
    String? after,
    int? afterParts,
  }) {
    final chat = view.chat;
    final anchor = after ?? chat?.messages.lastOrNull?.id;
    if (chat == null || anchor == null) return Future.value();
    final clear = change.startsWork ? clearsOther(anchor, afterParts) : null;
    final record = recordOf(
      change,
      anchor,
      entry.detail,
      reason: entry.reason,
      afterParts: afterParts,
    );
    final records = [?clear, record];
    final written = log.append(records);
    view.updateChat(
      (chat) => records.fold(chat, (chat, record) => chat.withMark(record)),
    );
    return written;
  }

  /// A verb that changed nothing: [writeAnswered]'s row for [work] as it
  /// stood. In an empty chat the record has nothing to stand after, so
  /// [command] is written down first.
  @protected
  Future<void> answer(String command, S? work) async {
    if (view.chat?.messages.isEmpty ?? false) await note(command);
    await writeAnswered(work);
  }
}

/// [this] with [record]'s mark added among the marks the folds read.
extension on Chat {
  Chat withMark(ChatRecord record) => switch (record) {
    GoalRecord(:final mark) => copyWith(goals: [...goals, mark]),
    PlanRecord(:final mark) => copyWith(planMarks: [...planMarks, mark]),
    _ => throw ArgumentError.value(record, "record", "not a work mark"),
  };
}
