import "dart:async";

import "package:flutter/foundation.dart" show protected;

import "../chat_log.dart";
import "../models.dart";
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

  /// Say [text] to the room, starting the turn that answers it.
  @protected
  final Future<void> Function(String text) say;

  /// Write [text] down as a message nobody answers.
  @protected
  final Future<void> Function(String text) note;

  /// Clears the other kind of tracked work after [after], when this kind
  /// starts work and takes the chat over from it.
  @protected
  final Future<void> Function(String? after) clearsOther;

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
  /// [reason], where there is one.
  @protected
  R recordOf(C change, String afterMessageId, D detail, {String? reason});

  /// [chat] with [record]'s mark added to the marks the fold reads.
  @protected
  Chat copyWithRecord(Chat chat, R record);

  /// Writes the row a command that changed nothing leaves, saying what [work]
  /// as it stands found.
  @protected
  Future<void> writeAnswered(S? work);

  /// Ends this work where the other kind takes over: the clear mark after
  /// [after], with [reason] on it; nothing where no work stands.
  Future<void> clear(String reason, {String? after});

  /// What the user's command at [arguments] does: the command itself says.
  @override
  Future<void> sent(String arguments) async {
    final command = commandOf(arguments);
    switch (command.onWork(current)) {
      case WorkAnswers():
        await answer(command.text);
      case WorkMoves(:final change, :final entry):
        await write(change, entry);
      case WorkStarts(:final tooEarly):
        await start(command.text, tooEarly: tooEarly);
    }
  }

  /// A command that opens a turn writes its mark once the prompt is on the
  /// log, so the row stands after what the user said.
  @override
  bool opened(Turn turn, Message prompt, String arguments) {
    if (commandOf(arguments).onWork(current) case WorkStarts(
      :final change,
      :final entry,
    )) {
      unawaited(write(change, entry, after: prompt.id));
    }
    return false;
  }

  /// Writes [change] with [entry] after [after], or after the last message
  /// where none is named; the chat on screen has it at once, so a running turn
  /// reads it at its next stop. A mark that starts this work clears the other
  /// kind first, so the row that takes the chat over stands after the one that
  /// gave way.
  @protected
  Future<void> write(C change, WorkEntry<D> entry, {String? after}) async {
    final chat = view.chat;
    final anchor = after ?? chat?.messages.lastOrNull?.id;
    if (chat == null || anchor == null) return;
    if (change.startsWork) await clearsOther(anchor);
    final record = recordOf(change, anchor, entry.detail, reason: entry.reason);
    final written = log.append([record]);
    view.updateChat((chat) => copyWithRecord(chat, record));
    await written;
  }

  /// A verb that changed nothing: [writeAnswered]'s row. In an empty chat the
  /// record has nothing to stand after, so [command] is written down first.
  @protected
  Future<void> answer(String command) async {
    if (view.chat?.messages.isEmpty ?? false) await note(command);
    await writeAnswered(current);
  }

  /// Runs [command] as a turn while the room is idle; [tooEarly] is the status
  /// line where a turn is running.
  @protected
  Future<void> start(String command, {required String tooEarly}) async {
    if (view.chat == null) return;
    if (view.isRunning) return view.status(tooEarly);
    await say(command);
  }
}
