import "package:flutter/foundation.dart" show protected;

import "../chat_log.dart";
import "../models.dart";
import "../work.dart";
import "room_command.dart";
import "room_log.dart";
import "room_view.dart";

/// The chat's tracked work — a goal or a plan — as the room writes it and the
/// log keeps it. Every change is a record after a message, and the work as it
/// stands is what those records fold to; the room is the one writer. See
/// "Tracked work" in `packages/entoli_core/lib/model/goals.md`.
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
  TrackedWork(this.view, this.log, {required this.say, required this.note});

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

  /// The work as it stands in the chat on screen.
  S? get current => switch (view.chat) {
    final chat? => stateOf(chat),
    _ => null,
  };

  /// The work [chat]'s marks fold to.
  @protected
  S? stateOf(Chat chat);

  /// The record [change] leaves after [afterMessageId], carrying [detail] and
  /// [reason], where there is one.
  @protected
  R recordOf(C change, String afterMessageId, D detail, {String? reason});

  /// [chat] with [record]'s mark added to the marks the fold reads.
  @protected
  Chat copyWithRecord(Chat chat, R record);

  /// Writes [change] after [after], or after the last message where none is
  /// named; the chat on screen has it at once, so a running turn reads it at
  /// its next stop.
  @protected
  Future<void> write(C change, D detail, {String? after, String? reason}) {
    final chat = view.chat;
    final anchor = after ?? chat?.messages.lastOrNull?.id;
    if (chat == null || anchor == null) return Future.value();
    final record = recordOf(change, anchor, detail, reason: reason);
    final written = log.append([record]);
    view.updateChat((chat) => copyWithRecord(chat, record));
    return written;
  }

  /// A verb that changed nothing: [mark] writes the record saying what it
  /// found. In an empty chat the record has nothing to stand after, so
  /// [command] is written down first.
  @protected
  Future<void> answer(String command, Future<void> Function() mark) async {
    if (view.chat?.messages.isEmpty ?? false) await note(command);
    await mark();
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
