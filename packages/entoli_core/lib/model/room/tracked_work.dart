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
/// "Goals" in `packages/entoli_core/lib/model/goals.md`.
///
/// [S] is the work as it stands, [C] the change that moves it, [M] the mark a
/// record leaves on the chat, and [D] the kind's own content a mark carries —
/// a goal's objective, a plan's title.
abstract class TrackedWork<
  S extends WorkState,
  C extends WorkChange,
  M extends WorkMark,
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
    final chat? => fold(marksOf(chat)),
    _ => null,
  };

  /// The marks [chat] holds for this kind of work, in thread order.
  @protected
  Iterable<M> marksOf(Chat chat);

  /// The work [marks] fold to.
  @protected
  S? fold(Iterable<M> marks);

  /// The mark [change] leaves after [afterMessageId], carrying [detail] and
  /// [reason], where there is one.
  @protected
  M markOf(C change, String afterMessageId, D detail, {String? reason});

  /// The record that writes [mark] to the log.
  @protected
  ChatRecord recordOf(M mark);

  /// [chat] with [mark] added to the marks the fold reads.
  @protected
  Chat copyWithMark(Chat chat, M mark);

  /// Writes [change] after [after], or after the last message where none is
  /// named; the chat on screen has it at once, so a running turn reads it at
  /// its next stop.
  @protected
  Future<void> write(C change, D detail, {String? after, String? reason}) {
    final chat = view.chat;
    final anchor = after ?? chat?.messages.lastOrNull?.id;
    if (chat == null || anchor == null) return Future.value();
    final mark = markOf(change, anchor, detail, reason: reason);
    final written = log.append([recordOf(mark)]);
    view.updateChat((chat) => copyWithMark(chat, mark));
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
    if (view.isRunning) return view.status(tooEarly);
    await say(command);
  }
}
