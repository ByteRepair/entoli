import "dart:typed_data";

import "package:collection/collection.dart";
import "package:path/path.dart" as p;

import "../model/ask.dart";
import "../model/end_turn.dart";
import "../model/file_tools.dart" show readToolName;
import "../model/models.dart";
import "../model/prompt_library.dart";
import "../model/reaction.dart";
import "../model/shell_command_analysis.dart" show isFileToolWork;
import "../model/system_notification.dart";
import "../model/todo.dart";
import "../model/tool_arg.dart";
import "../model/wired_skill.dart";
import "../model/shell.dart" show bashToolName;
import "compact_prompt.dart" show estimateTokens;
import "llm/llm_client.dart";
import "templates.dart";

/// Where [messages] stop being summarized: the newest of [compactions] whose
/// boundary they hold, and the index of the first message after it — 0, with
/// no marker, where they hold none. Everything from [from] on is what a model
/// reads verbatim, so it is also what a read of [messages] costs.
///
/// Reversed firstWhere: an earlier marker is a shadow the newest one replaced,
/// and the log can hold any number of those. Ids are unique on a thread, so the
/// newest marker's boundary is where its message sits.
({ConversationCompaction? marker, int from}) verbatimFrom(
  List<Message> messages,
  List<ConversationCompaction> compactions,
) {
  final ids = {for (final m in messages) m.id};
  final marker = compactions.lastWhereOrNull(
    (c) => ids.contains(c.upToMessageId),
  );
  final from = marker == null
      ? 0
      : messages.lastIndexWhere((m) => m.id == marker.upToMessageId) + 1;
  return (marker: marker, from: from);
}

/// The viewer's task list where the summary swallowed it: the newest one its
/// own replies wrote before [from], with nothing written since and tasks
/// still open. [boundaryParts] trims the boundary reply to the parts the
/// summary covered, where the marker cut inside it: a list written after the
/// cut is not one the summary swallowed.
TodoList? _carriedTodos(
  List<Message> messages,
  int from,
  String? viewer, {
  int? boundaryParts,
}) {
  if (TodoList.latestIn(messages.skip(from), viewer: viewer) != null) {
    return null;
  }
  final covered = messages.take(from).toList();
  if (covered.isNotEmpty && boundaryParts != null) {
    final boundary = covered.removeLast();
    if (boundaryParts > 0) {
      covered.add(
        boundary.copyWith(parts: boundary.parts.take(boundaryParts).toList()),
      );
    }
  }
  final list = TodoList.latestIn(covered, viewer: viewer);
  return list == null || list.unfinished.isEmpty ? null : list;
}

/// The conversation as a provider has to see it, built out of what `conv.jsonl`
/// kept, so a session that missed it — rewound, or in a chat reopened after a
/// restart — answers as though it had been there all along.
///
/// A domain assistant [Message] is a whole turn of several provider responses,
/// each one assistant message with its own thinking, text and calls followed
/// by the results answering them; the parts say which response they came out
/// of, so the grouping is read rather than guessed.
///
/// Named for the projection rather than `project`, which everywhere else in
/// this codebase is the directory a chat lives in.
///
/// **This is the only thing that words a conversation for a model**, the turn
/// being sent included. See "The projection" in
/// `packages/entoli_core/lib/model/projection.md` for what that is worth and what
/// it costs.
///
/// [first] says whether a user message in [messages] may be dressed as the
/// task: false for a fragment appended to a session that already holds the
/// rest, see `_runBypass`. What is dressed is the viewer's first own mail, not
/// the conversation's opener.
///
/// [viewer] is whose session this words the conversation for: another
/// participant's words, and mail the user sent elsewhere, reach the viewer
/// labeled with who wrote or was sent them.
///
/// [load] answers with a resource's bytes, asynchronous for that alone.
///
/// [resourcesDir] is where the chat's attachments are as a command reaches
/// them; null names them alone.
///
/// [library] is what a `/skill` message expands from, the message having
/// recorded only that it named one; null expands nothing.
///
/// [compactions] are the markers on the thread: the last one is what the model
/// reads instead of everything before its boundary, and a marker whose
/// boundary is not among [messages] is ignored, which lets a fragment project
/// the span it was handed whole. The boundary message itself is summarized
/// too, except where the marker cuts inside it: [ConversationCompaction
/// .coveredParts] says how many of that reply's parts it covered, and the rest
/// of the reply — written after the summary was taken — is read verbatim.
///
/// [userTailTokens] is the budget the summary keeps the user's own recent
/// messages word for word above itself in, as Codex does: the messages a
/// summary is likeliest to hand back re-worded. They read above the summary,
/// which is then the last thing before what follows the cut. Zero keeps none.
///
/// [mail] collects the viewer's own messages the projection emitted, in order,
/// which is what a compaction inside a running turn keeps verbatim: the
/// session has no log to read them out of again.
Future<List<LlmMessage>> projectionOf(
  List<Message> messages, {
  bool first = true,
  required ResourceLoader load,
  String? resourcesDir,
  PromptLibrary? library,
  String? viewer,
  List<ConversationCompaction> compactions = const [],
  int userTailTokens = 0,
  List<LlmMessage>? mail,
}) async {
  // Decided before the bytes are read, which is the point: the attachments of
  // the summarized span are the expensive half of what the summary replaces,
  // and the compacted tail is loaded whole.
  final (:marker, :from) = verbatimFrom(messages, compactions);
  // How many of [index]'s parts the summary covers: all of a message before the
  // boundary, [ConversationCompaction.coveredParts] of the boundary reply where
  // a marker cut inside one, and none of what follows [from].
  int coveredIn(int index) {
    final parts = messages[index].parts.length;
    if (index >= from) return 0;
    if (index != from - 1) return parts;
    return marker!.coveredParts ?? parts;
  }

  // The conversation's first own message is the one dressed as the task,
  // wherever the walk meets it: one a summary keeps above it words as it was
  // said, and one the summary swallows is not restated for the message after
  // the cut.
  int? task;
  if (first) {
    for (final (index, message) in messages.indexed) {
      if (isMailTo(message, viewer) &&
          message.reaction == null &&
          message.retraction != Retraction.beforeItsTurn &&
          _userText(message, resourcesDir, library).isNotEmpty) {
        task = index;
        break;
      }
    }
  }

  // The user's own recent messages the summary keeps word for word above
  // itself, newest first while they fit the budget.
  final candidates = marker == null || userTailTokens <= 0
      ? const <(int, LlmMessage)>[]
      : _keptCandidates(
          messages,
          from,
          userTailTokens,
          viewer,
          resourcesDir,
          library,
          first: first,
          task: task,
        );
  final kept = {for (final (index, _) in candidates) index};

  // Every resource at once rather than a message at a time, so a long
  // conversation's reads overlap rather than queue. Only the verbatim half's
  // bytes are read — the summarized span's are what the summary replaced —
  // and those of the messages it keeps word for word.
  // A reply's are the images its tools made, which ride their results.
  final files = await Future.wait(
    messages.asMap().entries.map(
      (e) =>
          (coveredIn(e.key) < e.value.parts.length || kept.contains(e.key)) &&
              _filesOf(e.value).isNotEmpty
          ? attachmentsOf(e.value, load)
          : _noFiles,
    ),
  );
  final projected = <LlmMessage>[];
  // What the summary keeps reads above it, in the order it was said: the
  // summary is the last thing before what follows the cut.
  for (final said in keptMailWithin([
    for (final (index, said) in candidates)
      files[index].isEmpty
          ? said
          : said.copyWith(attachments: files[index].values.toList()),
  ], userTailTokens)) {
    projected.add(said);
    mail?.add(said);
  }
  if (marker != null) {
    projected.add(
      summaryTurn(
        marker.summary,
        carried: _carriedTodos(
          messages,
          from,
          viewer,
          boundaryParts: marker.coveredParts,
        )?.carried,
      ),
    );
  }
  for (final (index, message) in messages.indexed) {
    // Before the marker: summarized, and the attachments with it — the bytes
    // are the expensive half of what the summary replaces. A marker that cut
    // inside the boundary reply keeps the parts after the ones it covered.
    var fromPart = 0;
    if (index < from) {
      final covered = coveredIn(index);
      if (covered >= message.parts.length) continue;
      fromPart = covered;
    }
    // Taken back before its turn ran: nobody was ever told it.
    if (message.retraction == Retraction.beforeItsTurn) continue;
    // Before the roles, the app logging its notices under two of them.
    if (isNotice(message)) {
      if (noticeFor(message, viewer)) {
        projected.add(
          LlmMessage(
            role: LlmRole.user,
            text: noticeTurnText(message.plainText, at: message.createdAt),
          ),
        );
      }
      continue;
    }
    switch (message.role) {
      case MessageRole.user:
        final text = _userText(message, resourcesDir, library);
        if (text.isEmpty) break;
        // The dress is the conversation's first own mail: in [first], once. A
        // call that worded a delta or a live prompt already decided it is that
        // message, and a fragment (first false) dresses nothing.
        final mine = addressedTo(message, viewer);
        final wording = mine
            ? userTurnText(
                text,
                at: message.createdAt,
                first: first && index == task,
              )
            // Somebody else's mail: who it was for rides the wording, the
            // way a peer reply's author does.
            : addressedUserTurnText(
                text,
                to: message.addressees.join(", "),
                at: message.createdAt,
              );
        final said = LlmMessage(
          role: LlmRole.user,
          text: wording,
          attachments: files[index].values.toList(),
          skill: _sentSkill(message, library),
        );
        projected.add(said);
        // A reaction is the app's phrasing of the user's, not something they
        // wrote, so a summary never keeps it word for word.
        if (mine && message.reaction == null) mail?.add(said);
      case MessageRole.assistant:
        // Someone else's reply reaches this viewer labeled as theirs: an
        // assistant message is, by provider convention, the model's own words,
        // and another participant's reply projected as one would have the
        // viewer's model believe it wrote what it reads. A reply with no author
        // is the viewer's own.
        final theirs = nameOf(message.author);
        if (theirs != null && theirs != viewer) {
          // Silence is for the room too: another reader is not told a member
          // said nothing, which would be one more message to answer.
          if (endedSilently(message)) continue;
          final said = _saidText(message);
          if (said != null) {
            projected.add(
              LlmMessage(
                role: LlmRole.user,
                text: peerTurnText(
                  said,
                  by: theirs,
                  at: message.createdAt,
                  to: [
                    for (final a in message.addressees)
                      if (nameOf(a) != viewer) a,
                  ],
                  toYou:
                      viewer != null &&
                      message.addressees.map(nameOf).contains(viewer),
                ),
              ),
            );
          }
          // A peer reply's tool calls are its own session's business: the
          // viewer reads what was said, not the commands behind it.
          continue;
        }
        projected.addAll(
          _assistant(
            message,
            files[index],
            resourcesDir,
            library,
            fromPart: fromPart,
          ),
        );
      case MessageRole.system:
      case MessageRole.tool:
        // The system prompt is rewritten every turn, and a result is a part of
        // the turn that ran it rather than a message of its own.
        break;
    }
  }
  return projected;
}

/// The user's own messages a summary keeps word for word above itself, before
/// their files are read: the newest of the span the summary covers walking back
/// from [from], while their words alone fit [budget] tokens, oldest first.
/// [keptMailWithin] settles which of them the files of still let fit.
///
/// A reaction is not a message the user wrote, and a message addressed to
/// somebody else is not the viewer's own.
List<(int, LlmMessage)> _keptCandidates(
  List<Message> messages,
  int from,
  int budget,
  String? viewer,
  String? resourcesDir,
  PromptLibrary? library, {
  required bool first,
  required int? task,
}) {
  final candidates = <(int, LlmMessage)>[];
  var left = budget;
  for (var index = from - 1; index >= 0; index--) {
    final message = messages[index];
    if (!isMailTo(message, viewer) ||
        message.reaction != null ||
        message.retraction == Retraction.beforeItsTurn) {
      continue;
    }
    final text = _userText(message, resourcesDir, library);
    if (text.isEmpty) continue;
    final said = LlmMessage(
      role: LlmRole.user,
      text: userTurnText(
        text,
        at: message.createdAt,
        first: first && index == task,
      ),
      skill: _sentSkill(message, library),
    );
    final cost = estimateTokens([said]);
    if (cost > left) break;
    left -= cost;
    candidates.add((index, said));
  }
  return candidates.reversed.toList();
}

/// The newest of [mail] — oldest first, as it was said — that fits [budget]
/// tokens, whole messages only: one too big for what [budget] has left is not
/// kept, nor is anything older than it. Counted on everything a message
/// carries, its files included, so the live turn and a reload keep the same
/// ones.
List<LlmMessage> keptMailWithin(Iterable<LlmMessage> mail, int budget) {
  final kept = <LlmMessage>[];
  var left = budget;
  for (final said in mail.toList().reversed) {
    final cost = estimateTokens([said]);
    if (cost > left) break;
    left -= cost;
    kept.add(said);
  }
  return kept.reversed.toList();
}

/// What a request leaves out of a long conversation to keep it inside the
/// context: every tool result but the last [keep], replaced by a note saying
/// so. Nothing is lost — the log keeps every result, and a call again gives
/// the same answer — so this is the projection's to do and the session's to
/// keep out of.
final class ToolResultElision {
  const ToolResultElision(this.keep);

  /// How many of the newest results are sent whole. Zero is a value: every
  /// result is elided.
  final int keep;

  /// What a result nobody may read any more says in the result's place.
  static const note =
      "This result was dropped to keep the conversation within the context. "
      "Call the tool again if you need what it said.";

  /// [messages] with every tool result but the newest [keep] worded as
  /// [note], and the images one carried dropped with the text they rode.
  List<LlmMessage> apply(List<LlmMessage> messages) {
    final results = [
      for (final (index, message) in messages.indexed)
        if (message.role == LlmRole.tool) index,
    ];
    if (results.length <= keep) return messages;
    final asked = {
      for (final message in messages)
        for (final call in message.toolCalls)
          if (call.name == askToolName) call.id,
    };
    final elided = <int>{
      for (final index in results.take(results.length - keep))
        if (!asked.contains(messages[index].toolCallId)) index,
    };
    if (elided.isEmpty) return messages;
    return [
      for (final (index, message) in messages.indexed)
        if (!elided.contains(index))
          message
        else
          message.copyWith(text: note, attachments: const []),
    ];
  }
}

/// Where a resource's bytes are, given the name a [FilePart] holds. Null for
/// one that is no longer on disk, which is a file named to the model rather
/// than a turn that fails.
typedef ResourceLoader = Future<Uint8List?> Function(String resource);

/// Whether [message] is mail for [viewer], the way the projection counts it:
/// addressed to them, and not the app's own notice.
bool isMailTo(Message message, String? viewer) =>
    addressedTo(message, viewer) && !isNotice(message);

/// A projection with nothing behind it to read bytes from: a sub-agent's
/// transcript, which holds no user message and so no file part, and the tests
/// that project a conversation no chat on disk ever held.
Future<Uint8List?> noResources(String resource) async => null;

/// A message no log will hold: the reply a `!` turn writes, a sub-agent's task.
/// The id is the one field [projectionOf] does not read.
Message unloggedMessage(
  MessageRole role,
  DateTime at,
  List<MessagePart> parts,
) => Message(id: "", role: role, createdAt: at, parts: parts);

String? _sentSkill(Message message, PromptLibrary? library) =>
    sentSkill(message.plainText, message.references, library)?.document.name;

/// Expanded first, decorated second. The other order hands `$ARGUMENTS` the
/// `(attached: …)` note, so `/review` with a file attached would substitute the
/// decoration into the middle of the command's template.
///
/// Files are named as well as sent: the bytes carry no filename, and one whose
/// resource has gone is left with nothing but its name. Where [resourcesDir]
/// is known each also says where it is, for a command, and that it is not to
/// be written: `attachment_save` makes the copy that can be.
String _userText(
  Message message,
  String? resourcesDir,
  PromptLibrary? library,
) {
  final reaction = message.reaction;
  if (reaction != null) return reactionTurnText(reaction);
  final said =
      message.mcpPrompt?.text ??
      wiredModelText(message.plainText) ??
      expandedPrompt(message.plainText, message.references, library).trim();
  final text = [
    if (message.voiceContext case final context?) voiceContextText(context),
    said,
    if (message.spoken == true) spokenNote,
  ].join("\n\n");
  if (message.files.isEmpty) return text;
  final files = message.files
      .map(
        (f) => resourcesDir == null
            ? f.filename
            : "${f.filename} at ${p.join(resourcesDir, f.resource)}",
      )
      .join(", ");
  final note = resourcesDir == null
      ? "(attached: $files)"
      : "(attached, read-only: $files)";
  return text.isEmpty ? note : "$text\n\n$note";
}

final Future<Map<String, LlmAttachment>> _noFiles = Future.value(const {});

/// A message's own files, and those of what the user said into it mid-turn.
Iterable<FilePart> _filesOf(Message message) sync* {
  yield* message.files;
  for (final steer in message.parts.whereType<SteerPart>()) {
    yield* steer.message.files;
  }
}

/// By resource name, which is how a reply's [FilePart] finds its bytes.
Future<Map<String, LlmAttachment>> attachmentsOf(
  Message message,
  ResourceLoader load,
) async {
  final loaded = await Future.wait(
    _filesOf(message).map((file) async {
      final bytes = await load(file.resource);
      return bytes == null
          ? null
          : MapEntry(
              file.resource,
              LlmAttachment(
                filename: file.filename,
                mimeType: file.mimeType,
                bytes: bytes,
              ),
            );
    }),
  );
  return Map.fromEntries(loaded.nonNulls);
}

/// One turn's reply as the provider messages it becomes: one per response, each
/// followed by the results answering its calls, and the same function for a
/// live turn and a reload, so there is nothing to keep level. See "One
/// accumulation" in `packages/entoli_core/lib/model/projection.md`.
///
/// [files] are the bytes of the reply's [FilePart]s by resource.
Iterable<LlmMessage> assistantMessages(
  List<MessagePart> parts, {
  Map<String, LlmAttachment> files = const {},
  String? resourcesDir,
  PromptLibrary? library,
}) => _assistant(
  unloggedMessage(MessageRole.assistant, _noDate, parts),
  files,
  resourcesDir,
  library,
);

/// What another participant said in a reply, worded for a different viewer:
/// the plain text of it, which is what one agent owes another. Thinking and
/// tool calls are the author's own session's business; a run the reader never
/// watches is reported by what was said about it.
String? _saidText(Message message) {
  final said = message.plainText.trim();
  return said.isEmpty ? null : said;
}

/// A reply's date is not read by anything that words one, so a turn being
/// assembled has none to give.
final _noDate = DateTime.fromMillisecondsSinceEpoch(0);

Iterable<LlmMessage> _assistant(
  Message message,
  Map<String, LlmAttachment> files,
  String? resourcesDir,
  PromptLibrary? library, {
  int fromPart = 0,
}) sync* {
  // Over the whole message rather than per response: a result is paired to its
  // call by id, and one that landed in a later response than the call it
  // answers must not be read as missing.
  final results = message.toolResults;
  // What a marker left verbatim, where one cut inside this reply.
  final parts = fromPart == 0 ? message.parts : message.parts.sublist(fromPart);

  // The directory the shell is standing in, as the parts of this message
  // report it, walked in the order the commands ran. It starts nowhere, which
  // keeps the turn's opening move un-noted, and a reload walks the same parts
  // in the same order, so it words the same notes.
  String? cwd;
  String noted(String text, String? moved) {
    final note = cwdChangedNote(cwd, moved);
    if (moved != null) cwd = moved;
    return note == null ? text : "$text\n\n$note";
  }

  // Counted over the reply's own calls, like the cwd above, so a reload
  // reminds where the live turn did.
  var fileWork = 0;
  bool reminded(LlmToolCall call) {
    if (call.name != bashToolName) return false;
    final command = stringArg(call.argumentsJson, "command");
    if (command == null || !isFileToolWork(command)) return false;
    return fileWork++ % fileToolReminderEvery == 0;
  }

  for (final response in _responses(parts)) {
    final reasoning = StringBuffer();
    final text = StringBuffer();
    String? signature;
    final calls = <LlmToolCall>[];
    // A tool's images go back on its result, the way an attachment rides the
    // message it came with. Recorded between the call that made them and its
    // result; an image outside that is the model's own answer, which it has.
    final images = <String, List<LlmAttachment>>{};
    String? lastCall;
    // Said by the user after this response's results landed: it names no
    // response, so it groups here, and goes after the results.
    final steers = <Message>[];

    for (final part in response) {
      switch (part) {
        case ReasoningPart():
          reasoning.write(part.text);
          signature ??= part.signature;
        case TextPart():
          text.write(part.text);
        case ToolCallPart(:final toolCall):
          lastCall = toolCall.id;
          calls.add(
            LlmToolCall(
              id: toolCall.id,
              name: toolCall.name,
              argumentsJson: toolCall.argumentsJson ?? "{}",
              signature: toolCall.signature,
            ),
          );
        case ShellRunPart():
          // The user's own command, worded as what the app did for them.
          text.write(
            noted(
              shellRunTranscript(
                command: part.command,
                returnCode: part.returnCode,
                output: part.output,
                exceptionInfo: part.exceptionInfo,
                violations: part.violations,
                outputFile: part.outputFile,
              ),
              part.cwd,
            ),
          );
        case FilePart(:final resource):
          final image = files[resource];
          if (lastCall != null && image != null) {
            images.putIfAbsent(lastCall, () => []).add(image);
          }
        case ToolResultPart():
          lastCall = null;
        case SteerPart(:final message):
          steers.add(message);
        // A reaction and a server's prompt are a user message's, never part
        // of a reply.
        case ReactionPart():
        case McpPromptPart():
        case ArtifactPart():
        case SkillInstallPart():
        case IntegrationRequestPart():
        case IntegrationAnswerPart():
        case ApprovalPart():
        case InstructionsPart():
        case ErrorPart():
          // Results are read off `results` by the call they answer. An error,
          // an artifact, a permission banner and an instructions record are
          // not the model's words: it saw the call and its result, not the
          // page or banner between them.
          break;
      }
    }

    if (reasoning.isEmpty && text.isEmpty && calls.isEmpty) {
      yield* _steered(steers, files, resourcesDir, library);
      continue;
    }

    yield LlmMessage(
      role: LlmRole.assistant,
      text: text.toString(),
      reasoning: reasoning.isEmpty ? null : reasoning.toString(),
      reasoningSignature: signature,
      toolCalls: calls,
    );

    // Every call is answered, including one whose result never landed: a
    // provider that sees a tool call with no result rejects the next turn.
    for (final call in calls) {
      final result = results[call.id];
      final answer = result == null
          ? _interruptedText(call.name)
          : noted(_toolResultText(call.name, result), result.cwd);
      yield LlmMessage(
        role: LlmRole.tool,
        toolCallId: call.id,
        text: [
          answer,
          if (result != null && reminded(call)) fileToolReminder,
          if (result?.shownCard != null) cardShownNote,
        ].join("\n\n"),
        attachments: images[call.id] ?? const [],
      );
    }
    yield* _steered(steers, files, resourcesDir, library);
  }
}

Iterable<LlmMessage> _steered(
  List<Message> steers,
  Map<String, LlmAttachment> files,
  String? resourcesDir,
  PromptLibrary? library,
) => steers.map(
  (said) => LlmMessage(
    role: LlmRole.user,
    text: steerTurnText(
      _userText(said, resourcesDir, library),
      at: said.createdAt,
    ),
    attachments: [for (final file in said.files) ?files[file.resource]],
    skill: _sentSkill(said, library),
  ),
);

/// The parts of one turn, split into the responses they came out of. A part
/// naming no response — a result, an error — continues the one before it, since
/// that is the response it belongs to.
List<List<MessagePart>> _responses(List<MessagePart> parts) {
  final responses = <List<MessagePart>>[];
  String? current;
  for (final part in parts) {
    final id = _responseIdOf(part);
    if (responses.isEmpty || (id != null && id != current)) {
      responses.add([]);
      current = id;
    }
    responses.last.add(part);
  }
  return responses;
}

/// Enumerated rather than defaulted: a new part that carries a `responseId`
/// and is not named here groups into the response before it, which is a wrong
/// answer no test would ask about. See "One accumulation".
String? _responseIdOf(MessagePart part) => switch (part) {
  TextPart(:final responseId) ||
  ReasoningPart(:final responseId) ||
  ToolCallPart(:final responseId) => responseId,
  ToolResultPart() ||
  ShellRunPart() ||
  FilePart() ||
  ArtifactPart() ||
  SkillInstallPart() ||
  IntegrationRequestPart() ||
  IntegrationAnswerPart() ||
  ApprovalPart() ||
  InstructionsPart() ||
  SteerPart() ||
  ReactionPart() ||
  McpPromptPart() ||
  ErrorPart() => null,
};

/// **How a tool's outcome is worded for a model, and the only place it is.**
/// A turn reports its results and nothing else: the model is answered with
/// this, off the part that was reported.
///
/// An `ask_user` that was answered reads as the answers themselves, it being
/// the user talking; one that failed reads as any other failure would.
String _toolResultText(String tool, ToolResult result) {
  final text = tool == askToolName && result.returnCode == 0
      ? result.output
      : _observed(tool, result);
  return result.notes.isEmpty ? text : "${result.notes.join("\n")}\n\n$text";
}

/// [observation] of a result, memoised on the result itself: a running turn
/// re-words its whole reply after every step, and encoding a ten-kilobyte
/// command output as JSON forty times over is the bulk of what that costs.
/// Only this branch is memoised, being the expensive one. A result is an
/// immutable value in an immutable part, so one instance always words the same
/// way, and a reload's fresh instances simply miss.
String _observed(String tool, ToolResult result) =>
    _observations[result] ??= _worded(tool, result);

String _worded(String tool, ToolResult result) {
  final text = observation(
    returnCode: result.returnCode,
    output: result.output,
    exceptionInfo: result.exceptionInfo,
    violations: result.violations,
    outputFile: result.outputFile,
    // It pages itself, and the instructions it pulls in go in whole.
    whole: tool == readToolName,
  );
  // A failure's reason is the app's own words.
  return result.untrusted && result.returnCode == 0
      ? untrustedText(text)
      : text;
}

final _observations = Expando<String>("observation");

/// A call whose result never landed, which is a turn killed between making it
/// and writing the answer down. One wording for every tool: which one it was
/// is in the call the model can already see.
String _interruptedText(String tool) =>
    tool == askToolName ? _askInterrupted : _interrupted;

const _askInterrupted =
    "The turn was interrupted before these questions reached "
    "the user, so nothing was answered.";

final _interrupted = observation(
  returnCode: -1,
  output: "",
  exceptionInfo:
      "The turn was interrupted before this returned, so its result "
      "was never recorded. It may or may not have run — check rather than assume.",
);
