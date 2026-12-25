import "dart:convert";

import "package:path/path.dart" as p;
import "package:uuid/uuid.dart";

import "../agent_definition.dart" show athena;
import "../chat_log.dart";
import "../models.dart";
import "../project.dart" show projectNameFrom;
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

  /// The records [conversation] becomes, and how many messages had to be cut.
  /// Returns an empty list where nothing in it is text.
  List<ChatRecord> recordsOf(
    ImportedConversation conversation, {
    List<String>? issues,
  }) {
    final fallback = conversation.createdAt ?? DateTime.now();

    // Adjacent messages of one side are one message: a turn that called tools
    // in between arrives as several assistant texts with nothing of the user's
    // between them.
    final merged = <_Line>[];
    for (final message in conversation.messages) {
      final text = message.text.trim();
      if (text.isEmpty) continue;
      if (merged.isNotEmpty && merged.last.fromUser == message.fromUser) {
        final last = merged.removeLast();
        merged.add(_Line(last.fromUser, "${last.text}\n\n$text", last.at));
      } else {
        merged.add(_Line(message.fromUser, text, message.at ?? fallback));
      }
    }

    var cut = 0;
    while (merged.length > maxMessages) {
      merged.removeAt(0);
      cut++;
    }
    var bytes = merged.fold<int>(0, (n, l) => n + utf8.encode(l.text).length);
    while (bytes > maxTextBytes && merged.length > 1) {
      bytes -= utf8.encode(merged.removeAt(0).text).length;
      cut++;
    }
    if (cut > 0) issues?.add("$cut earlier message(s) cut");

    final records = <ChatRecord>[];
    const uuid = Uuid();
    var i = 0;
    while (i < merged.length) {
      final line = merged[i];
      if (line.fromUser) {
        final userId = uuid.v4();
        records.add(
          ChatRecord.message(
            id: userId,
            role: MessageRole.user,
            createdAt: line.at,
            addressees: [_athenaHandle],
          ),
        );
        records.add(
          ChatRecord.part(
            messageId: userId,
            index: 0,
            part: MessagePart.text(text: line.text),
          ),
        );
        final reply = i + 1 < merged.length && !merged[i + 1].fromUser
            ? merged[i + 1]
            : null;
        if (reply == null) {
          // Closed without a reply, so the reader does not take the imported
          // chat for one whose turn died.
          records.add(
            ChatRecord.turnEnd(messageId: userId, reason: TurnEnd.done),
          );
          i++;
        } else {
          final replyId = uuid.v4();
          records.add(
            ChatRecord.message(
              id: replyId,
              role: MessageRole.assistant,
              createdAt: reply.at,
              author: _athenaHandle,
            ),
          );
          records.add(
            ChatRecord.part(
              messageId: replyId,
              index: 0,
              part: MessagePart.text(text: reply.text),
            ),
          );
          records.add(
            ChatRecord.turnEnd(messageId: replyId, reason: TurnEnd.done),
          );
          i += 2;
        }
      } else {
        final replyId = uuid.v4();
        records.add(
          ChatRecord.message(
            id: replyId,
            role: MessageRole.assistant,
            createdAt: line.at,
            author: _athenaHandle,
          ),
        );
        records.add(
          ChatRecord.part(
            messageId: replyId,
            index: 0,
            part: MessagePart.text(text: line.text),
          ),
        );
        records.add(
          ChatRecord.turnEnd(messageId: replyId, reason: TurnEnd.done),
        );
        i++;
      }
    }

    return records;
  }

  /// [conversation] as a chat, unless it is already in the ledger, its project
  /// was not picked, or it holds nothing to import.
  Future<ImportOutcome> importOne(
    ImportTool tool,
    ImportedConversation conversation,
    ImportSelection selection, {
    List<String>? issues,
  }) async {
    if (ledger.has(tool, conversation.sourceId)) {
      return const ImportOutcome.skipped("already imported");
    }
    final folder = conversation.projectFolder;
    if (folder != null && !selection.includesFolder(folder)) {
      return const ImportOutcome.skipped("project not selected");
    }
    final records = recordsOf(conversation, issues: issues);
    if (records.isEmpty) {
      return const ImportOutcome.skipped("nothing to import");
    }
    String? project;
    if (folder != null) {
      final outcome = await targets.projectFor(
        ImportedProject(
          folder: folder,
          name: projectNameFrom(p.basename(folder)) ?? "imported",
        ),
        setFolder: selection.setProjectFolders,
      );
      project = outcome.name;
      if (project == null) {
        return const ImportOutcome.failed("the project could not be made");
      }
    }
    final outcome = await targets.addChat(
      project: project,
      title: conversation.title,
      records: records,
    );
    if (outcome.imported) {
      await ledger.record(tool, conversation.sourceId, chat: outcome.chat);
    }
    return outcome;
  }
}

class _Line {
  const _Line(this.fromUser, this.text, this.at);

  final bool fromUser;
  final String text;
  final DateTime at;
}
