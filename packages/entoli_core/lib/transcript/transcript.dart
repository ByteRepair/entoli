import "package:collection/collection.dart";

import "../model/agent_face.dart";
import "../model/goal.dart";
import "../model/end_turn.dart" show drawnAsRow;
import "../model/l10n/translation.dart";
import "../model/models.dart";
import "../model/plan.dart" show PlanChangeLifecycle, PlanStatus, planFileName;
import "../model/work.dart";
import "../model/prompt_library.dart" show nameOf;
import "../model/integration_request.dart" show integrationAnswers;
import "../model/reaction.dart";
import "../model/reply_suggestions.dart";
import "../model/room/room_state.dart"
    show ChatViewState, CompactionFailed, CompactionFailure, CompactionRefused;
import "reader.dart" show SettingReader;
import "turn_driver.dart";
import "activity.dart";
import "host.dart";
import "message.dart"
    show
        MarkInsert,
        MessageInsert,
        MessageMoment,
        compactionInsertOf,
        placedAfter;
import "work_row.dart";

export "work_row.dart" show WorkRow;

/// The conversation as rows, the core's account of what is on the page:
/// the chat page draws these, and nothing it draws decides what a row is.
class Transcript {
  const Transcript(this.chatId, this.rows);

  /// [chat] walked off its thread in order. A turn opener carrying a mode that
  /// differs from the running one leads with a [ModeRow]. A whole-message
  /// compaction boundary is said after the message it covers; one that cut a
  /// reply still being written is that reply's own ([MessageRow.inserts]),
  /// drawn between the parts it took and those said after it, and no
  /// [CompactionRow] is drawn. So is a change to the chat's tracked work that
  /// landed in a reply while it was being written; every other is said after
  /// the message its record names. A reply that ended with `end_turn` is not a
  /// row: it is on the log, not the page. Nor is a reaction: it shows on the
  /// message it answers. A compaction with no turn [running] to say it on ends
  /// the rows as a [CompactingRow].
  factory Transcript.of(
    String chatId,
    Chat chat, {
    CompactionFailure? compactFailure,
    bool running = false,
    bool compacting = false,
  }) {
    final rows = <TranscriptRow>[];
    var on = false;
    final byBoundary = {for (final c in chat.compactions) c.upToMessageId: c};
    final goals = chat.goals.groupListsBy((g) => g.afterMessageId);
    final plans = chat.planMarks.groupListsBy((p) => p.afterMessageId);
    final reactions = reactionsOn(chat.messages);
    final answers = integrationAnswers(chat.messages);
    // What a running turn appends to: the newest message that is not a
    // reaction, which a reaction queued behind the turn must not displace.
    final newest = chat.messages.lastWhereOrNull((m) => m.reaction == null);
    for (final m in chat.messages) {
      final opener = m.omadaOn;
      if (opener != null && opener != on) {
        on = opener;
        rows.add(ModeRow(on, at: m.id));
      }
      final marker = byBoundary[m.id];
      final drawn = drawnAsRow(m);
      final parts = m.parts.length;
      final cut = drawn && marker != null
          ? compactionInsertOf(marker, parts)
          : null;
      if (drawn) {
        rows.add(
          MessageRow(
            m,
            last: identical(m, newest),
            reactions: reactions[m.id] ?? const [],
            answers: {
              for (final p in m.parts.whereType<IntegrationRequestPart>())
                if (answers.containsKey(p.requestId))
                  p.requestId: answers[p.requestId],
            },
            cardStates: chat.cardStates,
            inserts: insertsOf(chat, m),
          ),
        );
      }
      if (marker != null && cut == null) {
        rows.add(CompactionRow(marker.summary, after: m.id));
      }
      // A mark that landed in the reply is drawn there; the rest stand after
      // the message, as does every mark of a message that is not a row.
      for (final (i, mark) in (goals[m.id] ?? const <GoalMark>[]).indexed) {
        if (!drawn || placedAfter(mark.afterParts, parts) == null) {
          rows.add(GoalRow(mark, key: "goal:${m.id}:$i"));
        }
      }
      for (final (i, mark) in (plans[m.id] ?? const <PlanMark>[]).indexed) {
        if (!drawn || placedAfter(mark.afterParts, parts) == null) {
          rows.add(PlanRow(mark, key: "plan:${m.id}:$i"));
        }
      }
    }
    if (compactFailure case final failure?) {
      rows.add(
        CompactionFailedRow(
          failure.reason,
          onRetry: switch (failure) {
            // A running turn is not asked to compact: Retry comes back with
            // the turn's end, as a reply's does.
            CompactionFailed() =>
              running || compacting
                  ? null
                  : (handOff) => handOff.retryCompaction(chatId),
            CompactionRefused() => null,
          },
        ),
      );
    }
    if (compacting && !running) rows.add(const CompactingRow());
    return Transcript(chatId, rows);
  }

  final String chatId;
  final List<TranscriptRow> rows;
}

/// What [chat] places inside [message] between its parts: the compaction that
/// cut the reply while it was being written, then the changes to the chat's
/// tracked work that landed in it — a goal's before the plan's, the order a
/// hand-over is written in — each after the parts it followed. What
/// `Transcript.of` gives the reply's own row, so a find numbers the bubbles
/// the page draws.
List<MessageInsert> insertsOf(Chat chat, Message message) {
  final parts = message.parts.length;
  final marker = chat.compactions
      .where((c) => c.upToMessageId == message.id)
      .lastOrNull;
  return [
    if (marker != null) ?compactionInsertOf(marker, parts),
    for (final (i, mark)
        in chat.goals.where((g) => g.afterMessageId == message.id).indexed)
      if (placedAfter(mark.afterParts, parts) case final at?)
        MarkInsert(GoalRow(mark, key: "goal:${message.id}:$i"), after: at),
    for (final (i, mark)
        in chat.planMarks.where((p) => p.afterMessageId == message.id).indexed)
      if (placedAfter(mark.afterParts, parts) case final at?)
        MarkInsert(PlanRow(mark, key: "plan:${message.id}:$i"), after: at),
  ];
}

/// One row of the conversation. [key] is stable across a streamed delta,
/// which is what the list keys its row by.
sealed class TranscriptRow {
  const TranscriptRow();

  String get key;
}

/// A [WorkRow] as a row of the conversation, after the message the change
/// names: the change's label as the detail's title, the glyph of how it got
/// there, and the status after — or what the command found, where nothing
/// moved. A kind supplies its own words, glyph and sections.
abstract class WorkMarkRow<C extends WorkChange>
    implements WorkRow, TranscriptRow {
  const WorkMarkRow({required this.key});

  @override
  final String key;

  /// The change this row records.
  C get change;

  /// The change as the detail's title.
  String title(Translations tr);

  /// The status the change leaves, worded.
  Phrase statusWord(Translations tr);

  /// The sections the detail opens to.
  List<DetailSection> sections(Translations tr);

  @override
  ActivityDetail detail(Translations tr) => ActivityDetail(
    title: title(tr),
    glyph: glyph,
    status: DetailStatus(
      // An answer changed nothing, so there is no "now" to name: the status
      // after would lie about work that still stands.
      !change.changesWork
          ? tr.transcript.noChange
          : tr.transcript.nowStatus(status: statusWord(tr).said(tr)),
      isError: isError,
    ),
    sections: sections(tr),
  );
}

final class MessageRow extends TranscriptRow {
  const MessageRow(
    this.message, {
    required this.last,
    this.reactions = const [],
    this.answers = const {},
    this.cardStates = CardStates.none,
    this.inserts = const [],
  });

  final Message message;

  /// The newest message of the thread, which a running turn appends to —
  /// the spinner and the caret live on it.
  final bool last;

  /// The emoji it has been reacted with.
  final List<String> reactions;

  /// The answers to its integration requests, by request: what a request
  /// card in it shows once answered.
  final Map<String, IntegrationAnswer?> answers;

  final CardStates cardStates;

  /// What the reply draws between its parts: a compaction that took it over
  /// while it was being written, and the changes to the chat's tracked work
  /// that landed in it, each after the parts it followed (`insertsOf`).
  final List<MessageInsert> inserts;

  @override
  String get key => keyOf(message.id);

  static String keyOf(String id) => "message:$id";

  /// The turn state it is laid out against in [view], acted on through
  /// [driver].
  MessageMoment moment(ChatViewState view, TurnDriver? driver) => MessageMoment(
    waiting: view.isRunning && last,
    status: view.status,
    notice: view.retry,
    shellOutput: view.shellOutput[message.id],
    // MessageActions.canRegenerate, without building a row's actions per token.
    canRetry: driver != null && !view.isRunning && !view.compacting,
    answers: answers,
    cardStates: cardStates,
    writeCard: driver?.setCardState,
  );

  /// Its author's face in [project], where it names an addressed member;
  /// null for the main agent, or until the picture is read.
  AgentFace? face(SettingReader reader, {String? project}) {
    final member = nameOf(message.author);
    if (member == null) return null;
    return reader
        .watch(
          reader
              .read(transcriptHostProvider)
              .face(project: project, name: member),
        )
        .value;
  }
}

/// A line saying the room's mode changed before message [at].
final class ModeRow extends TranscriptRow {
  const ModeRow(this.omada, {required this.at});

  final bool omada;
  final String at;

  String text(Translations tr) =>
      omada ? tr.transcript.omadaIsTurnedOn : tr.transcript.omadaIsTurnedOff;

  @override
  String get key => "mode:$at";
}

/// Where a compaction's summary took over, [summary] being what the model
/// reads in place of the messages above. The divider names the boundary; the
/// summary itself is behind it, in the activity drawer.
final class CompactionRow extends TranscriptRow {
  const CompactionRow(this.summary, {required this.after});

  final String summary;
  final String after;

  static final text = Phrase((tr) => tr.transcript.compactConversation);

  /// What pressing the divider opens: the summary the model reads in place of
  /// the messages above. By summary rather than by row, so a divider drawn
  /// inside the reply it cut (`CompactionBlock`) opens the same.
  static ActivityDetail detailOf(String summary, Translations tr) =>
      ActivityDetail(
        title: text.said(tr),
        glyph: TranscriptGlyph.compact,
        sections: [DetailSection(body: DetailProse(summary))],
      );

  @override
  String get key => "compaction:$after";
}

/// The divider a compaction would have left, saying why it did not — at the
/// end of the thread.
final class CompactionFailedRow extends TranscriptRow {
  const CompactionFailedRow(this.reason, {this.onRetry});

  final Phrase reason;

  /// Runs the compaction again; null where it cannot be retried now — a
  /// `/compact` refused while a turn runs, or a failure while one does.
  final Future<void> Function(TranscriptHandOff handOff)? onRetry;

  static final text = Phrase(
    (tr) => tr.transcript.couldNotCompactTheConversation,
  );

  @override
  String get key => "compaction-failed";
}

/// A compaction with no turn to say it on, spinner and all; what is said
/// meanwhile waits behind it.
final class CompactingRow extends TranscriptRow {
  const CompactingRow();

  String line(Translations tr) => tr.transcript.compactingTheConversation;

  @override
  String get key => "compacting";
}

/// A change to the chat's goal, where the log says it happened: one label
/// opening the goal's prompt and where the goal stood after it. See "Goals" in
/// `packages/entoli_core/lib/model/goals.md`.
final class GoalRow extends WorkMarkRow<GoalChange> {
  const GoalRow(this.mark, {required super.key});

  final GoalMark mark;

  // By value, as for [MarkInsert]: a bubble lays out again when the row it
  // stands for changes, and not when an identical one is built for it.
  @override
  bool operator ==(Object other) =>
      other is GoalRow && other.key == key && other.mark == mark;

  @override
  int get hashCode => Object.hash(key, mark);

  @override
  GoalChange get change => mark.change;

  static Phrase _statusWord(GoalStatus? status) => switch (status) {
    GoalStatus.active => Phrase((tr) => tr.transcript.active),
    GoalStatus.paused => Phrase((tr) => tr.transcript.paused),
    GoalStatus.met => Phrase((tr) => tr.transcript.met),
    GoalStatus.blocked => Phrase((tr) => tr.transcript.blocked),
    null => Phrase((tr) => tr.transcript.noGoal),
  };

  @override
  String title(Translations tr) => mark.change.label.said(tr);

  @override
  Phrase statusWord(Translations tr) => _statusWord(mark.change.statusAfter);

  @override
  String label(Translations tr) => tr.transcript.changeObjective(
    change: title(tr),
    objective: mark.objective,
  );

  @override
  bool get isError => mark.change == GoalChange.blocked;

  /// The status it leaves, but for the two that say how it got there.
  @override
  TranscriptGlyph get glyph => switch (mark.change) {
    GoalChange.resumed => TranscriptGlyph.goalResumed,
    GoalChange.cleared => TranscriptGlyph.goalCleared,
    // Nothing moved; the icon says the command was heard and answered.
    final change when !change.changesWork => TranscriptGlyph.info,
    final change => goalGlyph(change.statusAfter!),
  };

  @override
  List<DetailSection> sections(Translations tr) => [
    DetailSection(
      label: tr.transcript.objective,
      body: DetailText(mark.objective),
    ),
    DetailSection(
      label: switch (mark.change) {
        GoalChange.met || GoalChange.blocked => tr.transcript.reviewer,
        _ => tr.transcript.why,
      },
      body: DetailText.of(mark.reason),
    ),
    // A command that changed nothing sent the model no kickoff.
    if (mark.change.changesWork)
      DetailSection(
        label: tr.transcript.goalPrompt,
        body: DetailText(goalKickoff(mark.objective)),
      ),
  ];
}

TranscriptGlyph goalGlyph(GoalStatus status) => switch (status) {
  GoalStatus.active => TranscriptGlyph.goalActive,
  GoalStatus.paused => TranscriptGlyph.goalPaused,
  GoalStatus.met => TranscriptGlyph.goalMet,
  GoalStatus.blocked => TranscriptGlyph.goalBlocked,
};

TranscriptGlyph planGlyph(PlanStatus status) => switch (status) {
  PlanStatus.active => TranscriptGlyph.plan,
  PlanStatus.paused => TranscriptGlyph.goalPaused,
  PlanStatus.done => TranscriptGlyph.goalMet,
  PlanStatus.cleared => TranscriptGlyph.goalCleared,
};

/// A change to the chat's plan, where the log says it happened: one label
/// opening where the plan stood after it and why. See "Plans" in
/// `packages/entoli_core/lib/model/goals.md`.
final class PlanRow extends WorkMarkRow<PlanChange> {
  const PlanRow(this.mark, {required super.key});

  final PlanMark mark;

  // By value, as for [MarkInsert].
  @override
  bool operator ==(Object other) =>
      other is PlanRow && other.key == key && other.mark == mark;

  @override
  int get hashCode => Object.hash(key, mark);

  @override
  PlanChange get change => mark.change;

  static Phrase _statusWord(PlanStatus status) => switch (status) {
    PlanStatus.active => Phrase((tr) => tr.transcript.active),
    PlanStatus.paused => Phrase((tr) => tr.transcript.paused),
    PlanStatus.done => Phrase((tr) => tr.transcript.done),
    PlanStatus.cleared => Phrase((tr) => tr.transcript.cleared),
  };

  String get _name => mark.title ?? planFileName;

  @override
  String title(Translations tr) => mark.change.label.said(tr);

  @override
  Phrase statusWord(Translations tr) => _statusWord(mark.change.statusAfter!);

  @override
  String label(Translations tr) => tr.transcript.changeObjective(
    change: title(tr),
    // A command that changed nothing says what it found, not a plan it never
    // found.
    objective: !mark.change.changesWork ? (mark.reason ?? _name) : _name,
  );

  @override
  bool get isError => false;

  @override
  TranscriptGlyph get glyph => switch (mark.change) {
    PlanChange.resumed => TranscriptGlyph.goalResumed,
    // Nothing moved; the icon says the command was heard and answered.
    final change when !change.changesWork => TranscriptGlyph.info,
    final change => planGlyph(change.statusAfter!),
  };

  @override
  List<DetailSection> sections(Translations tr) => [
    DetailSection(label: tr.transcript.plan, body: DetailText(_name)),
    DetailSection(label: tr.transcript.why, body: DetailText.of(mark.reason)),
  ];
}

/// What a delete asks first, worded by whether anything is left: the last
/// thread at a branch takes the rest of the conversation with it, which is a
/// different thing to be agreeing to.
class DeleteQuestion {
  const DeleteQuestion(this.message);

  final String message;

  static final title = Phrase((tr) => tr.transcript.deleteThread);
  static final confirmLabel = Phrase((tr) => tr.common.delete);
}

/// What can be done to one message, and doing it: the threads written where
/// it is and the steps between them, delete, edit, regenerate, react. Every
/// rule of when each is on offer is here, so the action row is a drawing of
/// this.
class MessageActions {
  MessageActions({
    required this.message,
    required this.driver,
    required this.running,
    required this.last,
    this.compacting = false,
    this.threads,
    this.suggested,
    this.conversation = const [],
  });

  /// No driver: a transcript shown read-only, a sub-agent's.
  MessageActions.none(this.message)
    : driver = null,
      running = false,
      last = false,
      compacting = false,
      threads = null,
      suggested = null,
      conversation = const [];

  final Message message;
  final TurnDriver? driver;
  final bool running;
  final bool last;

  /// A compaction is under way: a turn opened now would wait behind it and
  /// the says queued meanwhile, so nothing rewrites the thread either.
  final bool compacting;

  /// The threads written where this message is, oldest first and including
  /// it; null where nothing was branched here.
  final List<String>? threads;

  /// The replies suggested under this message, kept on its log.
  final SuggestedReplies? suggested;

  /// The thread being read, which a picked reply is said in.
  final List<Message> conversation;

  List<String> get suggestions => suggested?.replies ?? const [];

  /// While a turn runs or a compaction is under way, the controller refuses
  /// every edit.
  bool get _mutable => driver != null && !running && !compacting;

  int get threadCount => threads?.length ?? 1;
  int get thread => threads?.indexOf(message.id) ?? 0;

  /// The counter and arrows are there only where there is more than one
  /// thread: `1/1` and two dead arrows say nothing.
  bool get showsThreads => threadCount > 1;

  String get threadLabel => "${thread + 1}/$threadCount";

  /// The arrows stop at either end rather than wrapping, and are dead during
  /// a turn.
  bool canStep(int step) {
    final to = thread + step;
    return _mutable && to >= 0 && to < threadCount;
  }

  Future<void> step(int step) async {
    if (canStep(step)) await driver!.stepThread(message.id, step);
  }

  String get markdown => message.plainText;

  /// An app's note between turns is not a thread anyone branched: cutting
  /// from it would take the prompt and reply below it with it. Only the
  /// messages a turn is made of can be deleted, or answered again.
  bool get _turnMade => message.role != MessageRole.system;

  bool get canDelete => _mutable && _turnMade;

  DeleteQuestion deleteQuestion(Translations tr) {
    final others = threadCount - 1;
    return DeleteQuestion(
      others > 0
          ? tr.transcript.deleteThreadLeavesMany(n: others)
          : tr.transcript.thisMessageAndEverythingBelow,
    );
  }

  Future<void> delete() async {
    if (canDelete) await driver!.deleteThread(message.id);
  }

  bool get canEdit => _mutable && message.role == MessageRole.user;

  /// A blank message says nothing, so sending one is not what was meant.
  Future<void> edit(String text) async {
    final trimmed = text.trim();
    if (canEdit && trimmed.isNotEmpty) {
      await driver!.editAndResend(message.id, trimmed);
    }
  }

  bool get canRegenerate => _mutable && _turnMade;

  Future<void> regenerate() async {
    if (canRegenerate) await driver!.regenerate(message.id);
  }

  bool get canReplyWith => _mutable;

  /// Send [reply], one of [suggestions]: a new thread where something was
  /// already said after this message, as an edit of that is.
  Future<void> replyWith(String reply) async {
    final suggested = this.suggested;
    if (!canReplyWith || suggested == null) return;
    await switch (suggested.pick(reply, conversation)) {
      ReplyOnTheEnd(:final text) => driver!.send(text),
      ReplyBeside(:final text, :final messageId) => driver!.editAndResend(
        messageId,
        text,
      ),
    };
  }

  /// Any message, the user's own included; not the reply still being
  /// written.
  bool get canReact => driver != null && !(running && last);

  Future<void> react(Reaction reaction) async {
    if (canReact) await driver!.react(message.id, reaction);
  }

  static MessageActions of(
    MessageRow row,
    ChatViewState view,
    TurnDriver? driver,
  ) => MessageActions(
    message: row.message,
    driver: driver,
    running: view.isRunning,
    compacting: view.compacting,
    last: row.last,
    threads: driver == null ? null : view.chat?.branches[row.message.id],
    suggested: switch (view.chat) {
      final chat? when driver != null => SuggestedReplies.of(
        chat,
        row.message.id,
      ),
      _ => null,
    },
    conversation: view.chat?.messages ?? const [],
  );
}
