import "../model/bot_avatar/pose.dart" show BotMood;
import "../model/l10n/translation.dart";
import "../model/models.dart";
import "../model/shell.dart" show shellBypassCommand;
import "../model/system_notification.dart";
import "../model/wired_skill.dart";
import "reader.dart" show SettingReader;
import "activity.dart";
import "work_row.dart" show WorkRow;

/// What a stretch of a message sits on: nothing — a reply, which is the page
/// rather than something said to one side of it — or the fill of a prompt,
/// a command the user ran, the app's own notice, a tool's or the system's.
enum BubbleTint { none, prompt, command, notice, tool, system }

/// Who the message's name over it says spoke, or null for a reply, which
/// has none: nothing else in a conversation is drawn full width and
/// unbubbled, so a name over every reply was the layout said twice.
class Speaker {
  const Speaker(this.name, this.tint);

  final Phrase? name;
  final BubbleTint tint;
}

/// Who said a system notification, where the user's name would be.
final noticeSpeaker = Phrase((tr) => tr.common.system);

/// One stretch of a message, in the order it happened. A sealed set the
/// bubble switches over.
sealed class MessageBlock {
  const MessageBlock();
}

/// What was said, in a bubble or, for a reply, on the page: the files a
/// prompt was sent with, its text, and what trails the last thing said.
final class BubbleBlock extends MessageBlock {
  const BubbleBlock({
    required this.number,
    required this.tint,
    this.files = const [],
    this.said = const [],
    this.trailing = const [],
  });

  /// Which of the message's bubbles this is, counted from zero in draw order
  /// by the layout that built it: the reply's own bubbles and its steers
  /// together. What `MessageBubble` and `findInChat` both go by.
  final int number;

  final BubbleTint tint;
  final List<FilePart> files;
  final List<Said> said;
  final List<Trailing> trailing;
}

final class ActivityBlock extends MessageBlock {
  const ActivityBlock(this.node);

  final ActivityNode node;
}

/// Two or more activities none of which is important, behind one toggle,
/// collapsed until opened. [start] is the first one's part index, which is
/// what keeps the toggle's state across a streamed delta's rebuild.
final class ActivityRunBlock extends MessageBlock {
  const ActivityRunBlock(this.start, this.nodes);

  final int start;
  final List<ActivityNode> nodes;
}

/// A file the reply made, below the call that made it.
final class FileBlock extends MessageBlock {
  const FileBlock(this.file);

  final FilePart file;
}

/// A command the user ran, and what it printed: the answer to their message
/// rather than something the turn did on its way to one.
final class ShellRunBlock extends MessageBlock {
  const ShellRunBlock(this.run);

  final ShellRunPart run;
}

/// The bar a compaction leaves where it took over a reply that was still
/// being written: what was said above it is in [summary], and what follows
/// was said after the cut.
final class CompactionBlock extends MessageBlock {
  const CompactionBlock(this.summary);

  final String summary;
}

/// A change to the chat's tracked work drawn where it happened inside a reply
/// still being written: the row's label in the reply's gutter, after the parts
/// it followed.
final class WorkBlock extends MessageBlock {
  const WorkBlock(this.row);

  final WorkRow row;
}

/// What the user said while the turn ran, where the turn read it — or what
/// the app said to it, which is not theirs. A bubble of its own under a
/// heading saying who it was from.
final class SteerBlock extends MessageBlock implements BubbleBlock {
  const SteerBlock(this.message, {required this.notice, required this.number});

  final Message message;
  final bool notice;

  @override
  final int number;

  @override
  BubbleTint get tint => notice ? BubbleTint.notice : BubbleTint.prompt;

  @override
  List<FilePart> get files => message.files.toList();

  @override
  List<Said> get said => [
    if (message.hasText)
      notice
          ? NoticeSaid(systemNotificationBody(message.plainText))
          : ProseSaid(message.plainText),
  ];

  @override
  List<Trailing> get trailing => const [];

  String heading(Translations tr) => notice
      ? tr.transcript.systemWhileItWorked
      : tr.transcript.youWhileItWorked;
}

sealed class Said {
  const Said();
}

/// Markdown, ending in a caret while it is still being written.
final class ProseSaid extends Said {
  const ProseSaid(this.markdown, {this.caret = false});

  final String markdown;
  final bool caret;
}

/// The app's notification, its tags off, as the plain text it is: a job's
/// log tail is not markdown, and its lines are its own.
final class NoticeSaid extends Said {
  const NoticeSaid(this.text);

  final String text;
}

final class ErrorSaid extends Said {
  const ErrorSaid(this.message);

  final String message;

  String text(Translations tr) => tr.transcript.errorMessage(message: message);
}

/// A `!` message, set apart as the command it runs.
final class CommandSaid extends Said {
  const CommandSaid(this.command);

  final String command;
}

/// What trails the last thing a message said: turn state rather than parts.
sealed class Trailing {
  const Trailing();
}

/// Stands in for the reply until its first text arrives: [status] is what
/// the turn is doing, [notice] what has gone wrong with it, and trouble wins
/// the one row there is.
final class WaitingTrailing extends Trailing {
  const WaitingTrailing({this.status, this.notice});

  final String? status;
  final String? notice;

  /// A status is a phrase and what varies: "Reading the prompt · 43%".
  String? line(Translations tr) =>
      notice ??
      status?.split(" · ").map((part) => _statusPart(tr, part)).join(" · ");

  /// What a turn says it is doing: a new status, or a tool's new
  /// `runningLabel`, is added here to be drawn translated.
  static final _statuses = [
    Phrase((tr) => tr.transcript.checkingTheGoal),
    Phrase((tr) => tr.transcript.checkingTheWeather),
    Phrase((tr) => tr.transcript.compactingTheConversation),
    Phrase((tr) => tr.transcript.fetchingAPage),
    Phrase((tr) => tr.transcript.findingTheLocation),
    Phrase((tr) => tr.transcript.generatingAnImage),
    Phrase((tr) => tr.transcript.openingAPage),
    Phrase((tr) => tr.transcript.presentingThePlan),
    Phrase((tr) => tr.transcript.publishingTheArtifact),
    Phrase((tr) => tr.transcript.readingTheCalendar),
    Phrase((tr) => tr.transcript.readingTheMessages),
    Phrase((tr) => tr.transcript.readingThePage),
    Phrase((tr) => tr.transcript.readingThePrompt),
    Phrase((tr) => tr.transcript.readingTheTasks),
    Phrase((tr) => tr.transcript.runningACommand),
    Phrase((tr) => tr.transcript.searchingTheMail),
    Phrase((tr) => tr.transcript.searchingTheMusic),
    Phrase((tr) => tr.transcript.searchingTheWeb),
    Phrase((tr) => tr.transcript.settingATrigger),
    Phrase((tr) => tr.transcript.takingAScreenshot),
    Phrase((tr) => tr.transcript.thinking),
    Phrase((tr) => tr.transcript.typing),
    Phrase((tr) => tr.transcript.uploading),
    Phrase((tr) => tr.transcript.waitBeforeCompacting),
    Phrase((tr) => tr.transcript.waitBeforeResumingGoal),
    Phrase((tr) => tr.transcript.waitBeforeResumingPlan),
    Phrase((tr) => tr.transcript.waitBeforeSettingGoal),
    Phrase((tr) => tr.transcript.waitingForYouToHand),
    Phrase((tr) => tr.transcript.waitingForYouToSign),
    Phrase((tr) => tr.transcript.workingOnASubTask),
  ];

  static final _phrases = {
    for (final phrase in _statuses) phrase.english: phrase,
  };

  /// A status is kept and mirrored in English, whatever language it is read
  /// in.
  static String _statusPart(Translations tr, String part) =>
      _phrases[part]?.said(tr) ?? part;
}

final class LiveOutputTrailing extends Trailing {
  const LiveOutputTrailing(this.output);

  final String output;
}

/// A failed turn's way on, so it is not a dead end.
final class RetryTrailing extends Trailing {
  const RetryTrailing();
}

/// The turn state a message is laid out against: whether it is the one
/// being written, what the turn says beside its spinner, and what a running
/// command has printed under it.
class MessageMoment {
  const MessageMoment({
    this.waiting = false,
    this.status,
    this.notice,
    this.shellOutput,
    this.canRetry = false,
    this.answers = const {},
    this.cardStates = CardStates.none,
    this.writeCard,
  });

  static const still = MessageMoment();

  final bool waiting;
  final String? status;
  final String? notice;
  final String? shellOutput;

  /// Whether a failed turn here offers Retry.
  final bool canRetry;

  /// The answers to the integration requests in this message, by request.
  final Map<String, IntegrationAnswer?> answers;

  final CardStates cardStates;

  /// Moves the card on a call's result; null where nothing may.
  final CardStateWrite? writeCard;

  /// What its author's Bot Avatar does: thinks while it is being written.
  BotMood get mood => waiting ? BotMood.thinking : BotMood.idle;
}

/// What a reply draws between its parts at a place that is not one of them: a
/// compaction's divider where the summary took over, or a change to the chat's
/// tracked work where it happened. [after] is how many of the reply's parts
/// come before it, clamped to what the reply has said so far: a place the
/// reply has not yet written past is held at the end, so it keeps its place as
/// the reply grows under it.
sealed class MessageInsert {
  const MessageInsert({required this.after});

  final int after;
}

/// A compaction that took over the reply's first [after] parts: what was said
/// above the divider is in [summary], and what follows was said after the cut.
/// A marker that covers the whole of its message — one taken between turns —
/// is a `CompactionRow` under it instead.
final class CompactionInsert extends MessageInsert {
  const CompactionInsert({required this.summary, required super.after});

  final String summary;

  // By value: a bubble lays the message out again when an insert moves, and
  // not when it has not.
  @override
  bool operator ==(Object other) =>
      other is CompactionInsert &&
      other.summary == summary &&
      other.after == after;

  @override
  int get hashCode => Object.hash(summary, after);
}

/// A change to the chat's tracked work that landed in the reply while it was
/// being written: [row] stands after the parts it followed.
final class MarkInsert extends MessageInsert {
  const MarkInsert(this.row, {required super.after});

  final WorkRow row;

  // By value, as for [CompactionInsert].
  @override
  bool operator ==(Object other) =>
      other is MarkInsert && other.row == row && other.after == after;

  @override
  int get hashCode => Object.hash(row, after);
}

/// Where [marker] cut a message of [parts] parts: null where it took none of
/// them, which is a marker that names the message without dividing it. A cut
/// the reply has not yet written past — the turn compacted and the next part
/// is still to come — is held at the end of what it has said so far, so the
/// divider keeps its place as the reply grows under it.
CompactionInsert? compactionInsertOf(ConversationCompaction marker, int parts) {
  final covered = marker.coveredParts;
  if (covered == null || covered <= 0) return null;
  return CompactionInsert(
    summary: marker.summary,
    after: covered < parts ? covered : parts,
  );
}

/// Where a mark that landed after [afterParts] of a message's parts stands in
/// a reply that has said [parts] of them: null where it is said after the
/// whole message — a mark made between turns, or one an older log wrote with
/// no place of its own. Zero is a place: the top of the reply. Held at the end
/// of what the reply has said so far until it writes past it, as a cut is.
int? placedAfter(int? afterParts, int parts) {
  if (afterParts == null) return null;
  final after = afterParts < 0 ? 0 : afterParts;
  return after < parts ? after : parts;
}

/// A message split the way it reads: everything the model did as activities of
/// their own, everything it said in bubbles, in the order it happened. The
/// rules of the layout — what breaks a run of activities, where the caret goes,
/// when a spinner shows — are here.
class MessageLayout {
  MessageLayout(
    this.message, {
    required this.chatId,
    required this.catalog,
    this.inserts = const [],
  });

  final Message message;
  final String chatId;
  final ActivityCatalog catalog;

  /// What the reply draws between its parts: the divider of a compaction that
  /// took it over, and the marks on the chat's tracked work that landed in it,
  /// each after the parts it followed.
  final List<MessageInsert> inserts;

  bool get _isUser => message.role == MessageRole.user;

  String get _text => message.plainText;

  /// A `!` message's command, or null where it is prose.
  late final String? command = _isUser ? shellBypassCommand(_text) : null;

  /// Whether this prompt runs a callback (`/compact`).
  late final bool wired = _isUser && wiredSkillFromText(_text) != null;

  /// Whether this message is the app's notification rather than the user's.
  late final bool notice = isNotice(message);

  Phrase? get _author => switch (message.author) {
    final author? => Verbatim(author),
    null => null,
  };

  Speaker get speaker => notice
      ? Speaker(noticeSpeaker, BubbleTint.notice)
      : switch (message.role) {
          // A command the user ran is not something they said, so it is not
          // in the colour the things they said are in.
          MessageRole.user => Speaker(
            Phrase((tr) => tr.transcript.you),
            command == null && !wired ? BubbleTint.prompt : BubbleTint.command,
          ),
          MessageRole.assistant => Speaker(_author, BubbleTint.none),
          MessageRole.tool => Speaker(
            Phrase((tr) => tr.transcript.tool),
            BubbleTint.tool,
          ),
          MessageRole.system => Speaker(noticeSpeaker, BubbleTint.system),
        };

  /// The turn's last round failed: within a round nothing follows an error,
  /// so a turn that ended on one has it trailing.
  bool get hasError => message.parts.lastOrNull is ErrorPart;

  List<MessageBlock> blocks(SettingReader reader, MessageMoment moment) =>
      _Assembler(this, reader, moment).run();
}

class _Assembler {
  _Assembler(this.layout, this.reader, this.moment);

  final MessageLayout layout;
  final SettingReader reader;
  final MessageMoment moment;

  final _out = <MessageBlock>[];
  final _said = <Said>[];
  late var _files = layout._isUser
      ? layout.message.files.toList()
      : <FilePart>[];

  final _gathered = <ActivityNode>[];
  var _runStart = -1;

  /// How many bubbles the message has put out, so each one carries its place
  /// in the count.
  var _bubbles = 0;

  Message get _message => layout.message;

  List<MessageBlock> run() {
    final parts = _message.parts;
    // The part a running turn is working on: the thinking block that has
    // not closed, and the text still being written.
    final liveAt = moment.waiting && parts.isNotEmpty ? parts.length - 1 : null;
    // A running turn shows a caret at the end of the text being written, or
    // a spinner when there is no such text, never both.
    final carets = liveAt != null && parts[liveAt] is TextPart;
    final results = _message.toolResults;
    final calls = {
      for (final part in parts.whereType<ToolCallPart>()) part.toolCall.id,
    };

    // An insert that lands here breaks the run and closes what was said: what
    // the reply says next reads below it.
    void place(MessageInsert insert) {
      _flushRun();
      _closeBubble();
      _out.add(switch (insert) {
        CompactionInsert(:final summary) => CompactionBlock(summary),
        MarkInsert(:final row) => WorkBlock(row),
      });
    }

    for (var i = 0; i < parts.length; i++) {
      for (final insert in layout.inserts) {
        if (insert.after == i) place(insert);
      }
      final part = parts[i];
      switch (part) {
        case ToolResultPart(:final result) when calls.contains(result.callId):
          // Shown by the call it answers.
          continue;
        case ReasoningPart() ||
            ToolCallPart() ||
            ToolResultPart() ||
            InstructionsPart() ||
            ApprovalPart() ||
            ArtifactPart() ||
            SkillInstallPart() ||
            IntegrationRequestPart():
          final activity = layout.catalog.of(part)!;
          final run = _runOf(part, i, results, live: i == liveAt);
          final card = run.shownCard;
          // What breaks a run of activities: one important of itself, the
          // call the live turn is on, a run that came back failed, and a
          // card, which is what the turn stopped to show.
          final important =
              activity.important(run) ||
              (i == liveAt && part is ToolCallPart) ||
              run.failed ||
              card != null;
          final label = activity.node(reader, run);
          final node = card == null
              ? label
              : _cardNode(activity, run, label, card);
          if (important) {
            _flushRun();
            _out.add(ActivityBlock(node));
            break;
          }
          if (_runStart == -1) _runStart = i;
          _gathered.add(node);
        case FilePart():
          if (layout._isUser) continue;
          _flushRun();
          _closeBubble();
          _out.add(FileBlock(part));
        case ReactionPart():
          // A reaction shows on the message it answers.
          continue;
        case IntegrationAnswerPart():
          // The notification's text says the answer.
          continue;
        case McpPromptPart():
          // The `/server:prompt` the user typed says which it was.
          continue;
        case ShellRunPart():
          _flushRun();
          _closeBubble();
          _out.add(ShellRunBlock(part));
        case TextPart(:final text):
          // Text with a tool call under it stopped arriving before the call
          // started, so a caret there would point at nothing.
          _flushRun();
          final command = layout.command;
          _said.add(
            command != null
                ? CommandSaid(command)
                : layout.notice
                ? NoticeSaid(systemNotificationBody(text))
                : ProseSaid(text, caret: i == liveAt),
          );
        case ErrorPart(:final message):
          _flushRun();
          _said.add(ErrorSaid(message));
        case SteerPart(:final message):
          _flushRun();
          _closeBubble();
          _out.add(
            SteerBlock(message, notice: isNotice(message), number: _bubbles++),
          );
          _gatherContext(message, i);
      }
    }
    // An insert the reply has not yet written past: it stands after the last
    // part, so what the turn says next reads below it.
    for (final insert in layout.inserts) {
      if (insert.after >= parts.length) place(insert);
    }
    _gatherContext(_message, parts.length);
    _flushRun();
    _closeBubble(
      trailing: [
        if (moment.waiting && !carets && !_message.hasText)
          WaitingTrailing(status: moment.status, notice: moment.notice),
        // Not gated on waiting, which is the last message's: a message said
        // after this reply would take the block.
        if (moment.shellOutput case final output?) LiveOutputTrailing(output),
        if (layout.hasError && !moment.waiting && moment.canRetry)
          const RetryTrailing(),
      ],
    );
    return _out;
  }

  /// What went to the agent with [said], after it: it joins the run of what
  /// the agent does next.
  void _gatherContext(Message said, int at) {
    final context = said.voiceContext;
    if (context == null) return;
    _flushRun();
    _runStart = at;
    _gathered.add(
      layout.catalog
          .ofVoiceContext(context)
          .node(reader, Run(chatId: layout.chatId, at: at)),
    );
  }

  void _closeBubble({List<Trailing> trailing = const []}) {
    if (_said.isEmpty && trailing.isEmpty && _files.isEmpty) return;
    _out.add(
      BubbleBlock(
        number: _bubbles++,
        tint: layout.speaker.tint,
        files: _files,
        said: _said.toList(),
        trailing: trailing,
      ),
    );
    _files = const [];
    _said.clear();
  }

  void _flushRun() {
    if (_gathered.isEmpty) return;
    _closeBubble();
    if (_gathered.length >= 2) {
      _out.add(ActivityRunBlock(_runStart, _gathered.toList()));
    } else {
      _out.addAll(_gathered.map(ActivityBlock.new));
    }
    _gathered.clear();
    _runStart = -1;
  }

  CardNode _cardNode(
    Activity activity,
    Run run,
    ActivityNode label,
    ToolCard card,
  ) {
    final callId = run.callId;
    final write = moment.writeCard;
    return CardNode(
      activity,
      run,
      label: label,
      card: card,
      state: callId == null ? null : moment.cardStates.of(callId),
      write: write == null || callId == null || card.script == null
          ? null
          : (state) => write(callId, state),
    );
  }

  Run _runOf(
    MessagePart part,
    int at,
    Map<String, ToolResult> results, {
    required bool live,
  }) {
    final chatId = layout.chatId;
    return switch (part) {
      ToolCallPart(:final toolCall) => Run(
        chatId: chatId,
        callId: toolCall.id,
        call: toolCall,
        result: results[toolCall.id],
        going: live && _message.hasText,
      ),
      ToolResultPart(:final result) => Run(
        chatId: chatId,
        callId: result.callId,
        result: result,
      ),
      ApprovalPart(:final approvalId) => Run(
        chatId: chatId,
        part: part,
        result: results[approvalId],
      ),
      ReasoningPart(:final durationMs) => Run(
        chatId: chatId,
        part: part,
        at: at,
        going: live && durationMs == null,
      ),
      IntegrationRequestPart(:final requestId) => Run(
        chatId: chatId,
        part: part,
        at: at,
        answered: moment.answers.containsKey(requestId),
        answer: moment.answers[requestId],
      ),
      _ => Run(chatId: chatId, part: part, at: at),
    };
  }
}
