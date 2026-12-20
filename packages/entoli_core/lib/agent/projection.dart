import "dart:typed_data";

import "package:collection/collection.dart";
import "package:path/path.dart" as p;

import "../model/ask.dart";
import "../model/end_turn.dart";
import "../model/file_tools.dart" show readToolName;
import "../model/goal.dart";
import "../model/models.dart";
import "../model/prompt_library.dart";
import "../model/reaction.dart";
import "../model/shell_command_analysis.dart" show isFileToolWork;
import "../model/system_notification.dart";
import "../model/todo.dart";
import "../model/tool_arg.dart";
import "../model/wired_skill.dart";
import "../model/shell.dart" show bashToolName;
import "llm/llm_client.dart";
import "templates.dart";

/// Where [messages] stop being summarized: the newest of [compactions] whose
/// boundary they hold, and the index of the first message after it — 0, with
/// no marker, where they hold none. Everything from [from] on is what a model
/// reads verbatim, so it is also what a read of [messages] costs.
///
/// Reversed firstWhere: an earlier marker is a shadow the newest one replaced,
/// and the log can hold any number of those. The ids are one set up front, so
/// the scan is one pass over ids plus one per marker, not a pass per marker.
/// Ids are unique on a thread, so the newest marker's boundary is where its
/// message sits.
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
/// still open. One written after [from] is read verbatim, and a finished one
/// is nothing left to work from.
TodoList? _carriedTodos(List<Message> messages, int from, String? viewer) {
  if (TodoList.latestIn(messages.skip(from), viewer: viewer) != null) {
    return null;
  }
  final list = TodoList.latestIn(messages.take(from), viewer: viewer);
  return list == null || list.unfinished.isEmpty ? null : list;
}

/// The conversation as a provider has to see it, built out of what `conv.jsonl`
/// kept. This is what makes a session that missed the conversation — rewound,
/// or belonging to a chat opened after a restart — answer as though it had been
/// there all along.
///
/// A domain assistant [Message] is a whole turn, and a turn is several provider
/// responses; each has to go back as one assistant message with its own
/// thinking, text and calls, followed by the results answering them. The parts
/// say which response they came out of, so the grouping is read rather than
/// guessed.
///
/// Named for the projection rather than `project`, which everywhere else in
/// this codebase is the directory a chat lives in.
///
/// **This is the only thing that words a conversation for a model**, the turn
/// being sent included — `BuiltinAgent._openTurn` projects the message it is
/// about to log rather than wording one of its own. See "The projection" in
/// `packages/entoli_core/lib/model/AGENTS.md` for what that is worth and what it costs.
///
/// [first] says whether a user message in [messages] may be dressed as the
/// task — the fragment question: false where this is a fragment appended to a
/// session that already holds the rest, see `_runBypass`. The one dressed is
/// the message that opened the viewer's work, not the conversation's opener:
/// its first own mail — the first message the room addressed to [viewer].
/// A call that has already decided the message
/// is that first mail — a live prompt, a delta the session has never worded —
/// passes the decision through [first]; the walk only adds that it dresses
/// once and only its own mail.
///
/// [viewer] is whose session this projection words the conversation for — a
/// participant's or a sub-agent's bare name. A reply authored by
/// another participant is worded as a user-role message labeled with who wrote
/// it and who it handed to, so the viewer's model never reads another agent's
/// words as its own, nor a handoff to someone else as work of its own; the
/// mail the user sent somewhere else is worded the same way, labeled with who
/// it was for ([addressedUserTurnText], off `Message.addressees`, the room's
/// routing record) — so no reader of a room mistakes someone else's mail for
/// theirs. What the addressee's view word verbatim is theirs.
///
/// [load] answers with a resource's bytes. Asynchronous for that alone, which
/// is what it costs to hand a model the image it was sent rather than the name
/// of it.
///
/// [resourcesDir] is where the chat's attachments are, at the path a command
/// reaches them by — every shell binds them at their host path — so the note
/// naming a file says where to find it. Null names them alone.
///
/// [library] is what a `/skill` message expands from — the skill as it reads
/// now, the message having recorded only that it named one. Null expands
/// nothing, which is a sub-agent's transcript: no user composed its task.
///
/// [compactions] are the markers on the thread [messages] walks — the last one
/// is what the model reads instead of everything before its boundary, the
/// earlier ones being shadows an earlier compaction left. A marker whose
/// boundary is not among [messages] is ignored, which is what makes a fragment
/// (a `history` that stops short of it) project the span it was handed whole.
/// The boundary message itself is summarized too, so the first message after a
/// marker is the first thing the model reads verbatim — and `first` applies
/// to the message the summary stands in for, so the task dress lands on the
/// turn that opened the work.
Future<List<LlmMessage>> projectionOf(
  List<Message> messages, {
  bool first = true,
  required ResourceLoader load,
  String? resourcesDir,
  PromptLibrary? library,
  String? viewer,
  List<ConversationCompaction> compactions = const [],
}) async {
  // Decided before the bytes are read, which is the point: the attachments of
  // the summarized span are the expensive half of what the summary replaces,
  // and the compacted tail is loaded whole.
  final (:marker, :from) = verbatimFrom(messages, compactions);
  // Every resource at once rather than a message at a time, so a long
  // conversation's reads overlap rather than queue. Only the verbatim half's bytes
  // are read — the summarized span's are what the summary replaced.
  // A reply's are the images its tools made, which ride their results.
  final files = await Future.wait(
    messages.asMap().entries.map(
      (e) => e.key >= from && _filesOf(e.value).isNotEmpty
          ? attachmentsOf(e.value, load)
          : _noFiles,
    ),
  );
  final projected = <LlmMessage>[];
  // Whether the viewer's first mail has gone by: the dress is once per walk.
  var myMailSeen = false;
  if (marker != null) {
    projected.add(
      LlmMessage(
        role: LlmRole.user,
        text: summarizedTurnText(
          marker.summary,
          carried: _carriedTodos(messages, from, viewer)?.carried,
        ),
      ),
    );
  }
  for (final (index, message) in messages.indexed) {
    // Before the marker: summarized, and the attachments with it — the bytes
    // are the expensive half of what the summary replaces.
    if (index < from) continue;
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
        // The dress is the viewer's first mail: in [first], once. A call
        // that worded a delta or a live prompt already decided it is that
        // message, and a fragment (first false) dresses nothing.
        final mine = addressedTo(message, viewer);
        final wording = mine
            ? userTurnText(
                text,
                at: message.createdAt,
                first: first && !myMailSeen,
              )
            // Somebody else's mail: who it was for rides the wording, the
            // way a peer reply's author does.
            : addressedUserTurnText(
                text,
                to: message.addressees.join(", "),
                at: message.createdAt,
              );
        if (mine) myMailSeen = true;
        projected.add(
          LlmMessage(
            role: LlmRole.user,
            text: wording,
            attachments: files[index].values.toList(),
            skill: _sentSkill(message, library),
          ),
        );
      case MessageRole.assistant:
        // Someone else's reply reaches this viewer labeled as theirs: an
        // assistant message is, by provider convention, the model's own words,
        // and another participant's reply projected as one would have the
        // viewer's model believe it wrote what it reads. Identities are
        // compared in the library's dialect, the sigil off, which is the one
        // [viewer] is carried in. A reply with no author is the viewer's own:
        // a sub-agent's from before its transcript named it.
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
          _assistant(message, files[index], resourcesDir, library),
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
      _goalText(message.plainText) ??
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

/// What the model reads for a `/goal` that hands it the work — the kickoff,
/// or the word that it was resumed — or null for any other message. Worded
/// here, off the text the log holds, so a reload and a resend read the same;
/// the skill's body is the user's note and never reaches a model.
String? _goalText(String text) {
  final wired = wiredSkillFromText(text);
  if (wired == null || wired.skill != WiredSkill.goal) return null;
  return switch (goalCommandOf(wired.arguments)) {
    GoalSet(:final objective) => goalKickoff(objective),
    GoalResume() => goalResumedText,
    _ => null,
  };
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
/// followed by the results answering its calls. What a running turn puts in
/// front of the model, and what a reload rebuilds — the same function, so there
/// is nothing to keep level. See "One accumulation" in `packages/entoli_core/lib/model/AGENTS.md`.
///
/// [files] are the bytes of the reply's [FilePart]s by resource, which a live
/// turn holds already and a reload reads first.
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
  PromptLibrary? library,
) sync* {
  // Over the whole message rather than per response: a result is paired to its
  // call by id, and one that landed in a later response than the call it
  // answers must not be read as missing.
  final results = message.toolResults;

  // The directory the shell is standing in, as the parts of this message
  // report it, walked in the order the commands ran. It starts nowhere, which
  // is what keeps the turn's opening move un-noted — the model ran the `cd`
  // itself — and it is the whole of the tracking, since the note is derived
  // from the fact the part carries rather than held on the session. A reload
  // walks the same parts in the same order, so it words the same notes.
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

  for (final response in _responses(message.parts)) {
    final reasoning = StringBuffer();
    final text = StringBuffer();
    String? signature;
    final calls = <LlmToolCall>[];
    // A tool's images go back on its result, the way an attachment rides the
    // message it came with. Recorded between the call that made them and its
    // result; an image outside that is the model's own answer, which it has.
    // A FilePart names no response, so one the model answered with alone is
    // grouped after the previous response's results — the reset is what keeps
    // it off them.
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
          // The user's own command, worded as what the app did for them. It is
          // the whole of its turn, so there is nothing else in this response
          // for it to run into.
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
          // Results are read off `results` by the call they answer. An error is
          // what the turn reported to the user; the model never saw it, so
          // putting it back would be inventing an exchange. An artifact is
          // view-only output; the model sees the call that produced it, not the
          // page. A permission banner is the gate's question, not the model's —
          // the model saw the command it triggered and the result it produced,
          // and nothing of the banner between them. An instructions record is
          // the read's receipt, not a message: the files ride the second system
          // message, rewritten every turn, and a nested find's content already
          // rides the read result it was appended to.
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
/// A turn reports its results and nothing else: the model is answered with this,
/// off the part that was reported, whether the turn is running now or being read
/// back out of the log.
///
/// An `ask_user` that was answered reads as the answers themselves — it is the
/// user talking, not a command reporting. One that failed does not: the reason
/// is in `exceptionInfo` and the answers are empty, so it reads as any other
/// failure would.
String _toolResultText(String tool, ToolResult result) {
  final text = tool == askToolName && result.returnCode == 0
      ? result.output
      : _observed(tool, result);
  return result.notes.isEmpty ? text : "${result.notes.join("\n")}\n\n$text";
}

/// [observation] of a result, memoised on the result itself. A running turn
/// re-words its whole reply after every step — see "One accumulation" — and
/// encoding a ten-kilobyte command output as JSON forty times over is the bulk
/// of what that costs. The result is an immutable value in an immutable part,
/// so the same instance always words the same way; every instance a reload
/// builds is fresh and simply misses.
///
/// Only this branch is memoised, and that is deliberate: it is the expensive
/// one. A result is one call's, so it alone is the whole of the key.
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
/// and writing the answer down. One wording for every tool: which one it was is
/// in the call the model can already see, and refining "it may not have run"
/// per tool is second-guessing an interruption nothing here witnessed. Split
/// only where [_toolResultText] splits — an `ask_user` is answered in prose either
/// way, never as a command's outcome.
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
