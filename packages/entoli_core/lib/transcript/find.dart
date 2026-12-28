import "../model/end_turn.dart" show drawnAsRow;
import "../model/l10n/translation.dart";
import "../model/models.dart";
import "../model/reply_markdown.dart";
import "../model/rendered_outline.dart";
import "../model/shell.dart" show shellBypassCommand;
import "../model/system_notification.dart"
    show isNotice, systemNotificationBody;
import "message.dart" show CompactionCut, ErrorSaid, cutOfMessage;

/// One place the query matched in what the conversation draws.
///
/// [messageId] is the row it belongs to — a prompt's, or the reply's for a
/// steer read into it, which names itself in [within]. [bubble] is which of
/// the message's bubbles it falls in, in draw order (a reply's own bubble or
/// one of its steers), and [ordinal] counts the matches within that bubble,
/// which is what picks one of the drawn occurrences for emphasis. [start] and
/// [end] are offsets in the message's drawn text, a match never spanning two
/// things it said.
class FindMatch {
  const FindMatch({
    required this.messageId,
    this.within,
    required this.bubble,
    required this.ordinal,
    required this.start,
    required this.end,
  });

  final String messageId;
  final String? within;
  final int bubble;
  final int ordinal;
  final int start;
  final int end;

  /// Whether this is the same place in the conversation as [other]: what
  /// survives a turn landing while the reader is on it.
  bool sameAs(FindMatch other) =>
      messageId == other.messageId &&
      within == other.within &&
      bubble == other.bubble &&
      ordinal == other.ordinal;

  @override
  String toString() =>
      "FindMatch($messageId${within == null ? "" : "/$within"} "
      "b$bubble#$ordinal $start..$end)";
}

/// Where [query] matches what [chat] draws, oldest first.
///
/// Only what the conversation says is searched: prose as markdown renders it
/// — the marks themselves are never matched — notices, errors, `!` commands
/// and the steers read into a reply. Reasoning, tool calls and their labels,
/// attachments and a shell run's output are not: the first two are chrome, and
/// the output is a block of its own rather than something said. The query is
/// literal and case-insensitive; a blank one matches nothing.
List<FindMatch> findInChat(
  Chat chat,
  String query, {
  required Translations tr,
}) {
  final needle = findNeedle(query);
  if (needle == null) return const [];
  final matches = <FindMatch>[];
  for (final message in chat.messages) {
    if (!drawnAsRow(message)) continue;
    final bubbles = _bubblesOf(message, cutOfMessage(chat, message), tr);
    var base = 0;
    for (final (bubble, said) in bubbles.indexed) {
      var ordinal = 0;
      for (final (:text, :within) in said) {
        for (final (start, end) in findOccurrences(text, needle)) {
          matches.add(
            FindMatch(
              messageId: message.id,
              within: within,
              bubble: bubble,
              ordinal: ordinal++,
              start: base + start,
              end: base + end,
            ),
          );
        }
        // The pieces of a message are laid out one under another, so the
        // text read back has a line between them.
        base += text.length + 1;
      }
    }
  }
  return matches;
}

/// One thing a message says, as drawn, and the steer it came from if any.
typedef _Said = ({String text, String? within});

/// The text of [message] the way its bubbles are drawn, in order: the rules
/// are `MessageLayout`'s, which is what puts them on screen. Each entry is
/// one bubble — a reply's own, or a steer's — so a bubble's matches can be
/// counted on their own. [cut] splits the reply where a compaction took over
/// it, and [tr] words what an error is drawn as.
List<List<_Said>> _bubblesOf(
  Message message,
  CompactionCut? cut,
  Translations tr,
) {
  final command = message.role == MessageRole.user
      ? shellBypassCommand(message.plainText)
      : null;
  final notice = isNotice(message);
  final bubbles = <List<_Said>>[];
  var said = <_Said>[];
  void close() {
    if (said.isEmpty) return;
    bubbles.add(said);
    said = <_Said>[];
  }

  for (final (i, part) in message.parts.indexed) {
    // The summary covered the parts before the cut; what the reply says after
    // it is the next bubble, the way `MessageLayout` lays it out.
    if (cut != null && i == cut.covered) close();
    switch (part) {
      case TextPart(:final text):
        if (command != null) {
          said.add((text: command, within: null));
        } else if (notice) {
          said.add((text: systemNotificationBody(text), within: null));
        } else {
          said.add((text: _rendered(text), within: null));
        }
      case ErrorPart(message: final error):
        said.add((text: ErrorSaid(error).text(tr), within: null));
      case SteerPart(message: final steer):
        close();
        final text = isNotice(steer)
            ? systemNotificationBody(steer.plainText)
            : _rendered(steer.plainText);
        // Counted whether or not it said anything: a steer bubble is drawn
        // either way, and every bubble after it is numbered from there.
        bubbles.add([if (text.isNotEmpty) (text: text, within: steer.id)]);
      // What a turn did breaks the bubble it did it between — the activities
      // are drawn as rows of their own.
      case ReasoningPart() ||
          ToolCallPart() ||
          ToolResultPart() ||
          InstructionsPart() ||
          ApprovalPart() ||
          ArtifactPart() ||
          SkillInstallPart() ||
          IntegrationRequestPart():
        close();
      // A run and the reply's own files are shown apart from what it said.
      case ShellRunPart():
        close();
      case FilePart():
        if (message.role != MessageRole.user) close();
      case ReactionPart() || IntegrationAnswerPart() || McpPromptPart():
        break;
    }
  }
  close();
  return bubbles;
}

/// [markdown] as it reads once drawn.
String _rendered(String markdown) =>
    const ReplyMarkdown().parse(markdown).map(RenderedOutline.drawn).join("\n");

/// [query] as it is matched: lower case, and null where it is blank and so
/// matches nothing.
String? findNeedle(String query) {
  final needle = query.toLowerCase();
  return needle.trim().isEmpty ? null : needle;
}

/// Where [needle] falls in [text], non-overlapping, left to right. [needle]
/// is what [findNeedle] answered; [text] is searched case-insensitively.
/// The painter counts its occurrences with this too, so the match the model
/// picked and the one it paints cannot disagree.
Iterable<(int, int)> findOccurrences(String text, String needle) sync* {
  final haystack = text.toLowerCase();
  for (var from = 0; ;) {
    final at = haystack.indexOf(needle, from);
    if (at < 0) return;
    yield (at, at + needle.length);
    from = at + needle.length;
  }
}
