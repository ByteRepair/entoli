import "dart:convert";

import "package:uuid/uuid.dart";

import "../agent_definition.dart" show athena;
import "../chat_log.dart";
import "../log.dart" show logFailure;
import "../models.dart";
import "import_ledger.dart";
import "import_targets.dart";
import "import_tool.dart";
import "import_types.dart";

/// Turns the conversations a source read into chats here. The mapping is one
/// rule for every tool: only the user's and the assistant's words survive,
/// because Entoli resends the transcript and a tool call whose result was
/// dropped would make the next request invalid.
class ConversationImporter {
  const ConversationImporter({required this.ledger, required this.targets});

  final ImportLedgerPort ledger;
  final ImportTargets targets;

  /// Most messages one chat is given; the oldest are cut first.
  static const maxMessages = 200;

  /// Most text one chat is given, in bytes.
  static const maxTextBytes = 256 * 1024;

  static final _athenaHandle = "${CompletionKind.agent.trigger}$athena";

  /// The records [conversation] becomes; an empty list where nothing in it is
  /// text. A cut by either cap is noted in [notes]: the chat still imported
  /// whole.
  List<ChatRecord> recordsOf(
    ImportedConversation conversation, {
    List<String>? notes,
  }) {
    final fallback = conversation.createdAt ?? DateTime.now();

    // Adjacent messages of one side are one message: a turn that called tools
    // in between arrives as several assistant texts with nothing of the user's
    // between them.
    final merged = <ImportedMessage>[];
    StringBuffer? buffer;
    bool? bufferUser;
    DateTime? bufferAt;
    void flush() {
      if (buffer == null) return;
      merged.add(
        ImportedMessage(
          fromUser: bufferUser!,
          text: buffer.toString(),
          at: bufferAt,
        ),
      );
      buffer = null;
    }

    for (final message in conversation.messages) {
      final text = message.text.trim();
      if (text.isEmpty) continue;
      if (buffer != null && bufferUser == message.fromUser) {
        buffer!
          ..write("\n\n")
          ..write(text);
      } else {
        flush();
        buffer = StringBuffer(text);
        bufferUser = message.fromUser;
        bufferAt = message.at ?? fallback;
      }
    }
    flush();

    var drop = merged.length > maxMessages ? merged.length - maxMessages : 0;
    final lengths = [
      for (final message in merged.skip(drop)) utf8.encode(message.text).length,
    ];
    var bytes = lengths.fold<int>(0, (n, l) => n + l);
    var first = 0;
    while (bytes > maxTextBytes && lengths.length - first > 1) {
      bytes -= lengths[first];
      first++;
      drop++;
    }
    if (drop > 0) merged.removeRange(0, drop);
    var trimmed = false;
    if (bytes > maxTextBytes) {
      final only = merged.single;
      final text = _tailOfBytes(only.text, maxTextBytes);
      if (text.length != only.text.length) {
        merged[0] = ImportedMessage(
          fromUser: only.fromUser,
          text: text,
          at: only.at,
        );
        trimmed = true;
      }
    }
    if (drop > 0) notes?.add("$drop earlier message(s) cut");
    if (trimmed) notes?.add("a message was cut to fit");

    final records = <ChatRecord>[];
    const uuid = Uuid();

    /// One message and its text; [closes] writes the turn's `turnEnd` on it,
    /// which is the assistant reply's (or a lone user message's, so the chat
    /// does not read as a turn that died).
    void message(
      MessageRole role,
      String text,
      DateTime at, {
      bool closes = false,
    }) {
      final id = uuid.v4();
      records.add(
        ChatRecord.message(
          id: id,
          role: role,
          createdAt: at,
          author: role == MessageRole.assistant ? _athenaHandle : null,
          addressees: role == MessageRole.user
              ? [_athenaHandle]
              : const <String>[],
        ),
      );
      records.add(
        ChatRecord.part(
          messageId: id,
          index: 0,
          part: MessagePart.text(text: text),
        ),
      );
      if (closes) {
        records.add(ChatRecord.turnEnd(messageId: id, reason: TurnEnd.done));
      }
    }

    var i = 0;
    while (i < merged.length) {
      final line = merged[i];
      if (!line.fromUser) {
        message(
          MessageRole.assistant,
          line.text,
          line.at ?? fallback,
          closes: true,
        );
        i++;
        continue;
      }
      final reply = i + 1 < merged.length && !merged[i + 1].fromUser
          ? merged[i + 1]
          : null;
      message(
        MessageRole.user,
        line.text,
        line.at ?? fallback,
        closes: reply == null,
      );
      if (reply == null) {
        i++;
        continue;
      }
      message(
        MessageRole.assistant,
        reply.text,
        reply.at ?? fallback,
        closes: true,
      );
      i += 2;
    }

    return records;
  }

  /// Whether the ledger already holds [conversation]: by its own id, or by
  /// the session it was imported from another tool.
  bool alreadyImported(ImportTool tool, ImportedConversation conversation) {
    if (ledger.has(tool, conversation.sourceId)) return true;
    final originTool = conversation.originTool;
    final originSession = conversation.originSession;
    return originTool != null &&
        originSession != null &&
        ledger.has(originTool, originSession);
  }

  /// [conversation] as a chat, unless it is already in the ledger, its project
  /// was not picked, or it holds nothing to import.
  Future<ImportOutcome> importOne(
    ImportTool tool,
    ImportedConversation conversation,
    ImportChoice choice, {
    List<String>? notes,
  }) async {
    if (alreadyImported(tool, conversation)) {
      return const ImportOutcome.skipped("already imported");
    }
    final folder = conversation.projectFolder;
    if (!choice.includesFolder(folder)) {
      return const ImportOutcome.skipped("project not selected");
    }
    final records = recordsOf(conversation, notes: notes);
    if (records.isEmpty) {
      return const ImportOutcome.skipped("nothing to import");
    }
    String? project;
    if (folder != null) {
      final outcome = await targets.projectFor(
        ImportedProject.of(folder),
        setFolder: choice.setProjectFolders,
      );
      if (outcome.failed) {
        return const ImportOutcome.failed("the project could not be made");
      }
      project = outcome.name;
    }
    final outcome = await targets.addChat(
      project: project,
      title: conversation.title,
      records: records,
    );
    if (outcome.imported) {
      try {
        await ledger.record(tool, conversation.sourceId, chat: outcome.chat);
        final originTool = conversation.originTool;
        final originSession = conversation.originSession;
        if (originTool != null && originSession != null) {
          await ledger.record(originTool, originSession, chat: outcome.chat);
        }
      } catch (e) {
        // The chat is written; a ledger that would not take its key is the
        // ledger's failure, not the chat's.
        logFailure(
          "import",
          "could not record an imported chat in the ledger",
          e,
        );
      }
    }
    return outcome;
  }

  /// The end of [text] that fits in [maxBytes] UTF-8 bytes.
  static String _tailOfBytes(String text, int maxBytes) {
    int length(int rune) => rune < 0x80
        ? 1
        : rune < 0x800
        ? 2
        : rune < 0x10000
        ? 3
        : 4;
    final runes = text.runes.toList();
    var bytes = 0;
    var start = runes.length;
    while (start > 0) {
      final size = length(runes[start - 1]);
      if (bytes + size > maxBytes) break;
      bytes += size;
      start--;
    }
    return String.fromCharCodes(runes.skip(start));
  }
}
