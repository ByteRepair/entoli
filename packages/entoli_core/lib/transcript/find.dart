import "../model/end_turn.dart" show drawnAsRow;
import "../model/l10n/translation.dart";
import "../model/models.dart";
import "../model/reply_markdown.dart";
import "../model/rendered_outline.dart";
import "activity.dart" show ActivityCatalog;
import "message.dart"
    show
        BubbleBlock,
        CommandSaid,
        ErrorSaid,
        MessageLayout,
        MessageMoment,
        NoticeSaid,
        ProseSaid,
        Said,
        SteerBlock;
import "reader.dart" show SettingReader;
import "transcript.dart" show insertsOf;

/// One place the query matched in what the conversation draws.
///
/// [messageId] is the row it belongs to — a prompt's, or the reply's for a
/// steer read into it, which names itself in [within]. [bubble] is which of
/// the message's bubbles it falls in, in draw order (a reply's own bubble or
/// one of its steers), and [ordinal] counts the matches within that bubble,
/// which is what picks one of the drawn occurrences for emphasis.
class FindMatch {
  const FindMatch({
    required this.messageId,
    this.within,
    required this.bubble,
    required this.ordinal,
  });

  final String messageId;
  final String? within;
  final int bubble;
  final int ordinal;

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
      "b$bubble#$ordinal)";
}

/// Where [query] matches what [chat] draws, oldest first.
///
/// Only what the conversation says is searched: prose as markdown renders it
/// — the marks themselves are never matched — notices, errors, `!` commands
/// and the steers read into a reply. Reasoning, tool calls and their labels,
/// attachments and a shell run's output are not: the first two are chrome, and
/// the output is a block of its own rather than something said. The query is
/// literal and case-insensitive; a blank one matches nothing.
///
/// What a message says, and which bubble it is in, comes from [MessageLayout],
/// the layout the reply is drawn from, so a match is numbered the way the
/// screen numbers it: [catalog] and [reader] are what laying a message out
/// needs, and [tr] words what an error is drawn as. [drawn] remembers what
/// each reply was drawn as, since a keystroke on the query walks every reply
/// again.
List<FindMatch> findInChat(
  Chat chat,
  String query, {
  required ActivityCatalog catalog,
  required SettingReader reader,
  required DrawnMarkdown drawn,
  required Translations tr,
}) {
  final needle = findNeedle(query);
  if (needle == null) return const [];
  final matches = <FindMatch>[];
  for (final message in chat.messages) {
    if (!drawnAsRow(message)) continue;
    final blocks = MessageLayout(
      message,
      chatId: chat.state.id,
      catalog: catalog,
      inserts: insertsOf(chat, message),
    ).blocks(reader, MessageMoment.still);
    for (final block in blocks) {
      // Only what is drawn as a bubble is searched: a reply's own, or a steer's.
      if (block is! BubbleBlock) continue;
      final within = block is SteerBlock ? block.message.id : null;
      var ordinal = 0;
      for (final s in block.said) {
        for (final _ in findOccurrences(_saidText(s, tr, drawn), needle)) {
          matches.add(
            FindMatch(
              messageId: message.id,
              within: within,
              bubble: block.number,
              ordinal: ordinal++,
            ),
          );
        }
      }
    }
  }
  return matches;
}

/// [said] as the reader sees it, which is what the query is matched against.
String _saidText(Said said, Translations tr, DrawnMarkdown drawn) =>
    switch (said) {
      ProseSaid(:final markdown) => drawn.draw(markdown),
      NoticeSaid(:final text) => text,
      ErrorSaid() => said.text(tr),
      CommandSaid(:final command) => command,
    };

/// Markdown find has drawn, kept by its source so a keystroke on the query
/// lays out only the replies that changed. Held to a budget of source
/// characters rather than a count, so a chat of many replies still has what it
/// drew last time, and evicted oldest-first. One belongs to one chat and goes
/// when the chat's find does.
class DrawnMarkdown {
  final _drawn = <String, String>{};
  var _chars = 0;
  static const _limit = 256 * 1024;

  /// [markdown] as it reads once drawn.
  String draw(String markdown) {
    final cached = _drawn[markdown];
    if (cached != null) return cached;
    final drawn = const ReplyMarkdown()
        .parse(markdown)
        .map(RenderedOutline.drawn)
        .join("\n");
    // One reply bigger than the whole budget is drawn and not kept, so that it
    // does not empty the cache on its way through.
    if (markdown.length <= _limit) {
      while (_chars + markdown.length > _limit) {
        final oldest = _drawn.keys.first;
        _chars -= oldest.length;
        _drawn.remove(oldest);
      }
      _chars += markdown.length;
      _drawn[markdown] = drawn;
    }
    return drawn;
  }
}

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
