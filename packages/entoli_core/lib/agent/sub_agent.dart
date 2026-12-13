import "dart:async";

import "package:file/file.dart";
import "package:flutter/foundation.dart" show ValueNotifier;
import "package:uuid/uuid.dart";

import "../model/agent_backend.dart";
import "../model/agent_definition.dart";
import "../model/background_report.dart";
import "../model/chat_log.dart";
import "../model/models.dart";
import "../model/permission.dart";
import "../model/project_folder.dart" show ProjectFolder;
import "../model/prompt_library.dart";
import "../model/shell.dart";
import "../model/sub_agent_log.dart";
import "../model/sub_agents.dart";
import "../model/tone.dart";
import "../model/turn_recorder.dart";
import "../model/web_search.dart";
import "builtin_agent.dart";
import "llm/llm_client.dart";
import "llm/rate_limit_gate.dart";
import "projection.dart";
import "tools/agent_tool.dart" show AgentCapabilities, ToolSource;
import "tools/turn.dart" show SubAgents;
import "builtin_options.dart";

/// One chat's sub-agents at work, held by the backend rather than by the
/// turn that started them, since one run in the background outlives it.
/// What it holds is the running ones, so a stop reaches them and the chat
/// can list them, and each sub-agent's queue: a sub-agent answers one
/// message at a time, in the order they were sent.
class LiveSubAgents implements ChatSubAgents {
  LiveSubAgents(this._inbox);

  final ChatInbox _inbox;

  @override
  final ValueNotifier<List<RunningSubAgent>> running = ValueNotifier(const []);

  final _agents = <String, BuiltinAgent>{};
  final _stopped = <String>{};
  final _queues = <String, Future<void>>{};
  final _names = <String, String>{};
  bool _closed = false;

  /// The `@agent` sub-agent [id] runs as, from the moment its first exchange
  /// is queued: a message can follow a background start before the
  /// transcript has a line in it.
  String? nameOf(String id) => _names[id];

  /// [exchange] once every exchange already queued for sub-agent [id], which
  /// runs as [agent], is over, so a message sent while it works is answered
  /// after, with what it said before in front of it.
  Future<ShellResult> queued(
    String id,
    String agent,
    Future<ShellResult> Function() exchange,
  ) {
    _names[id] = agent;
    final ahead = _queues[id] ?? Future<void>.value();
    final mine = ahead.then((_) => exchange());
    final tail = mine.then<void>((_) {}, onError: (_) {});
    _queues[id] = tail;
    unawaited(
      tail.whenComplete(() {
        if (identical(_queues[id], tail)) _queues.remove(id);
      }),
    );
    return mine;
  }

  /// [agent] works as [info] until [work] is over.
  Future<ShellResult> working(
    RunningSubAgent info,
    BuiltinAgent agent,
    Future<ShellResult> Function() work,
  ) async {
    _stopped.remove(info.id);
    _agents[info.id] = agent;
    running.value = [...running.value, info];
    try {
      return await work();
    } finally {
      _agents.remove(info.id);
      if (!_closed) {
        running.value = [
          for (final r in running.value)
            if (r.id != info.id) r,
        ];
      }
    }
  }

  /// Post what [work] answers to the chat's inbox once it does: a sub-agent
  /// in the background, whose call was answered when it started.
  void reportWhenDone(RunningSubAgent info, Future<ShellResult> work) =>
      unawaited(
        work.then((result) {
          if (_closed) return;
          _inbox.post(
            SubAgentReport(
              agentId: info.id,
              agent: info.agent,
              callId: info.callId,
              output: result.returnCode == 0
                  ? result.output
                  : [
                      result.output,
                      ?result.exceptionInfo,
                    ].where((s) => s.trim().isNotEmpty).join("\n"),
              failed: result.returnCode != 0,
              stopped: _stopped.remove(info.id),
            ),
          );
        }),
      );

  @override
  Future<void> stop(String id) async {
    final agent = _agents[id];
    if (agent == null) return;
    _stopped.add(id);
    await agent.cancel();
  }

  /// Stop every one: the chat is going, or the app is.
  Future<void> close() async {
    _closed = true;
    final agents = [..._agents.values];
    _agents.clear();
    await Future.wait(agents.map((a) => a.cancel()));
    running.dispose();
  }
}

/// Every chat's [LiveSubAgents], held for as long as the app runs.
class SubAgentRegistry {
  SubAgentRegistry(this._inboxes);

  final ChatInboxes _inboxes;
  final _chats = <String, LiveSubAgents>{};

  LiveSubAgents forChat(String chatId) =>
      _chats.putIfAbsent(chatId, () => LiveSubAgents(_inboxes.forChat(chatId)));

  Future<void> closeChat(String chatId) async => _chats.remove(chatId)?.close();

  Future<void> close() => Future.wait([..._chats.keys].map(closeChat));
}

/// One message a sub-agent is to answer: a `task`'s task, or a
/// `send_message`'s message carrying one on. The answer is written into the
/// sub-agent's transcript as a message named after [callId], under the
/// message that asked for it.
class _Exchange {
  _Exchange({
    required this.id,
    required this.callId,
    required this.agent,
    required this.text,
    this.forkedFrom = const [],
    this.background = false,
  }) : asked = Message(
         id: const Uuid().v4(),
         role: MessageRole.user,
         createdAt: DateTime.now(),
         parts: [MessagePart.text(text: text)],
         addressees: ["@$agent"],
       );

  /// The sub-agent's: its first `task` call's id, which names its transcript.
  final String id;
  final String callId;

  /// The `@agent` it runs as, sigil off.
  final String agent;
  final String text;

  /// The conversation a fork opens on: what its transcript is begun with.
  /// Empty for a fresh sub-agent and for one being carried on.
  final List<Message> forkedFrom;
  final bool background;
  final Message asked;

  RunningSubAgent get info => RunningSubAgent(
    id: id,
    callId: callId,
    agent: agent,
    prompt: text,
    background: background,
  );
}

/// What sub-agent [id] answers to a call it got in the background: the
/// call's own result, said at once.
String startedInBackground(String id, String agent) =>
    "Sub-agent $id (@$agent) is working in the background. Its report "
    "reaches you when it finishes; `$sendMessageToolName` to $id tells it "
    "more.";

/// Runs sub-agents for one turn: a participant scheduling delegated turns,
/// each sub-agent with a session and a transcript of its own under
/// `subagents/`. What makes a sub-agent sub is the reply route: it never
/// addresses the room, and what it says goes to the main agent alone, as
/// the call's result or, in the background, as a report. See "Sub-agents" in
/// `AGENTS.md` for the rest.
///
/// Built per turn, since a sub-agent runs on the turn's model, shell and
/// permissions; the chat's [live] set is what outlives it.
class SubAgentRunner implements SubAgents {
  SubAgentRunner({
    required this.client,
    required this.shell,
    required this.fs,
    required this.workspace,
    required this.projectWorkspace,
    this.environment = const {},
    this.projectFolder,
    required this.model,
    required this.library,
    this.options = const BuiltinOptions(),
    this.temperature,
    this.reasoningEffort,
    this.outputLimit = const LlmOutputLimit(),
    this.webSearch,
    this.integrations = const [],
    this.rateLimitGate,
    this.log = const NoSubAgentLog(),
    LiveSubAgents? live,
    this.conversation = const [],
    this.caps = AgentCapabilities.full,
    this.sharedWorkspace = true,
    this.project,
    this.tone = Tone.none,
    this.citations = false,
    this.policy = noPolicy,
    this.readOnlyDirs = const [],
  }) : live = live ?? LiveSubAgents(ChatInbox());

  final LlmClient client;
  final Shell shell;
  final FileSystem fs;
  final String workspace;
  final String projectWorkspace;
  final Map<String, String> environment;
  final ProjectFolder? projectFolder;
  final String model;
  final PromptLibrary? library;
  final BuiltinOptions options;
  final double? temperature;
  final String? reasoningEffort;
  final LlmOutputLimit outputLimit;
  final WebSearch? webSearch;

  /// The parent turn's, so an agent granted one reaches it as a worker too.
  final List<ToolSource> integrations;

  /// What the parent turn is offered. A sub-agent runs unattended, so it takes
  /// [AgentCapabilities.unattended] of this: no asking, no fanning out, no
  /// publishing — whatever the parent was offered.
  final AgentCapabilities caps;

  /// Whether the project's workspace is shared, so a sub-agent's prompt says
  /// nothing of one where it is not — the parent's [projectWorkspace] is the
  /// chat's own there, and claiming it is shared would be a lie.
  final bool sharedWorkspace;

  /// The turn's permissions, read live like the parent's, so a sub-agent's
  /// commands gate and confine the same way. A sub-agent has no banner —
  /// nobody is there to answer one — so only rule-allow and rule-deny reach
  /// its commands; an ask-shaped call is refused.
  final PolicyReader policy;

  /// The parent's, so a worker's commands are kept from the same places.
  final List<String> readOnlyDirs;

  /// The project this sub-agent's turn is in, inherited from the parent so the
  /// shell driver resolves the same rootfs instance.
  final String? project;

  /// How the parent's replies are worded, inherited so a worker's part reads
  /// as the same voice the chat is set to.
  final Tone tone;

  /// Whether the parent's turn numbers the web pages it used, inherited the
  /// same way.
  final bool citations;

  /// Shared with the parent agent and every sibling sub-agent, so the fan-out
  /// bounds in-flight requests and coordinates 429 backoff as one. Null where
  /// the runner is built directly against a raw client (tests).
  final RateLimitGate? rateLimitGate;

  /// Where each sub-agent's own transcript goes, by its id. Written as it
  /// runs, so a sub-agent killed mid-flight leaves the same half-log a killed
  /// conversation does — and the parent can carry it on rather than lose the
  /// work. See [SubAgentLog].
  final SubAgentLog log;

  /// The chat's sub-agents at work, this turn's and those still running from
  /// an earlier one.
  final LiveSubAgents live;

  /// The parent's conversation, which a fork opens on: see [forkOf].
  final List<Message> conversation;

  /// The ones this turn is waiting on, which its stop stops. One in the
  /// background is the chat's, not the turn's, and runs on.
  final Set<BuiltinAgent> _waitedOn = {};

  @override
  Future<ShellResult> start({
    required String id,
    required String agent,
    required String prompt,
    bool fork = false,
    bool background = false,
  }) => _ask(
    _Exchange(
      id: id,
      callId: id,
      agent: _definitionOf(agent).$1,
      text: prompt,
      forkedFrom: fork ? forkOf(conversation) : const [],
      background: background,
    ),
  );

  @override
  Future<ShellResult> message(
    String id,
    String message, {
    required String callId,
    bool background = false,
  }) async {
    final agent = await _nameOf(id);
    if (agent == null) return ShellResult.failed(await _unknown(id));
    return _ask(
      _Exchange(
        id: id,
        callId: callId,
        agent: agent,
        text: message,
        background: background,
      ),
    );
  }

  @override
  Future<bool> has(String id) async => await _nameOf(id) != null;

  @override
  Future<List<String>> ids() => log.ids();

  Future<String> _unknown(String id) async {
    final known = await ids();
    return "No sub-agent is called $id."
        "${known.isEmpty ? "" : " This chat's are: ${known.join(", ")}."}";
  }

  /// [exchange] in its turn after the sub-agent's earlier ones, and its
  /// answer as the call's result — or, in the background, word that it
  /// started, the answer posted to the chat's inbox when it lands.
  Future<ShellResult> _ask(_Exchange exchange) {
    final work = live.queued(
      exchange.id,
      exchange.agent,
      () => _answer(exchange),
    );
    if (!exchange.background) return work;
    live.reportWhenDone(exchange.info, work);
    return Future.value(
      ShellResult(
        returnCode: 0,
        output: startedInBackground(exchange.id, exchange.agent),
      ),
    );
  }

  /// [exchange] answered: the transcript begun or carried on, the session
  /// projected from it, and the asking message run.
  Future<ShellResult> _answer(_Exchange exchange) async {
    final before = [...exchange.forkedFrom, ...await log.read(exchange.id)];
    final session = BuiltinSession()
      ..replaceWith(
        await projectionOf(before, viewer: exchange.agent, load: noResources),
      );
    final recorder = await _recorderFor(
      exchange.id,
      exchange.callId,
      opening: [...exchange.forkedFrom, exchange.asked],
      agent: exchange.agent,
    );
    return _drive(
      session,
      exchange.info,
      recorder,
      waitedOn: !exchange.background,
      task: exchange.text,
      // A sub-agent's first task is dressed — a fresh session's first own
      // mail, what the instance template frames it as; a message carrying one
      // on is the next thing said.
      (agent) => agent.run(exchange.asked, mayDress: before.isEmpty),
    );
  }

  /// Carry on sub-agent [id] where it was cut off, over a session rebuilt
  /// from its own transcript. The same thing the user's Continue does one
  /// level up, and the same three steps: project the log back, nudge, run the
  /// loop. Answers the call its last message is named after.
  Future<ShellResult> resume(String id) async {
    final said = await log.read(id);
    final last = said.lastOrNull;
    if (last == null) return ShellResult.failed(await _unknown(id));
    final asked = said.length < 2 ? null : said[said.length - 2];
    final info = RunningSubAgent(
      id: id,
      callId: last.id,
      agent: _agentOf(said),
      prompt: asked?.role == MessageRole.user ? asked!.plainText : "",
    );
    return live.queued(id, info.agent, () async {
      final session = BuiltinSession()
        ..replaceWith(
          await projectionOf(said, viewer: info.agent, load: noResources),
        );
      final recorder = TurnRecorder(
        append: (records) => log.append(id, records),
      )..open(last.id, existing: last.parts);
      return _drive(
        session,
        info,
        recorder,
        waitedOn: true,
        (agent) => agent.resume(),
      );
    });
  }

  /// The definition [name] runs under, and the name it answers to: a name
  /// the [library] does not hold falls back to `general`, and a missing
  /// `general` runs under no file at all.
  (String, AgentDefinition) _definitionOf(String name) {
    final own = library?.find(CompletionKind.agent, name);
    if (own != null) return (name, AgentDefinition.of(own));
    return (
      "general",
      AgentDefinition.of(library?.find(CompletionKind.agent, "general")),
    );
  }

  /// The `@agent` sub-agent [id] runs as; null where this chat has none.
  Future<String?> _nameOf(String id) async {
    if (live.nameOf(id) case final name?) return name;
    final transcript = await log.read(id);
    return transcript.isEmpty ? null : _agentOf(transcript);
  }

  /// Who wrote [transcript]'s replies, sigil off.
  static String _agentOf(List<Message> transcript) {
    final author = transcript
        .lastWhere(
          (m) => m.role == MessageRole.assistant && m.author != null,
          orElse: () => transcript.last,
        )
        .author;
    return nameOf(author) ?? "general";
  }

  /// The agent [info] names working until [start]'s events are over, each
  /// one recorded, and what it said read off the record.
  Future<ShellResult> _drive(
    BuiltinSession session,
    RunningSubAgent info,
    TurnRecorder recorder,
    Stream<AgentEvent> Function(BuiltinAgent) start, {
    required bool waitedOn,
    String? task,
  }) async {
    String? error;

    final agent = BuiltinAgent(
      session: session,
      agent: _definitionOf(info.agent).$2,
      // Its transcript names it: its replies are its own, and a fork's are
      // the parent's, read as the parent's.
      viewer: info.agent,
      client: client,
      shell: shell,
      fs: fs,
      // One-shot over the same shell: a fresh subshell per command, so the
      // fan-out's commands never share a directory or an environment.
      oneShot: true,
      workspace: workspace,
      projectWorkspace: projectWorkspace,
      environment: environment,
      projectFolder: projectFolder,
      model: model,
      options: options,
      // The same skills the parent sees: a skill's workflow can be a worker's
      // job too, and the skill that drove the fan-out may need reading there.
      library: library,
      approveMode: ApproveMode.never,
      temperature: temperature,
      reasoningEffort: reasoningEffort,
      outputLimit: outputLimit,
      approve: (_) async => ApprovalResponse.allow,
      answer: (_) async => const [],
      caps: caps.unattended,
      sharedWorkspace: sharedWorkspace,
      project: project,
      tone: tone,
      citations: citations,
      policy: policy,
      readOnlyDirs: readOnlyDirs,
      webSearch: webSearch,
      integrations: integrations,
      rateLimitGate: rateLimitGate,
      asked: Asked(said: task),
    );

    if (waitedOn) _waitedOn.add(agent);
    try {
      return await live.working(info, agent, () async {
        try {
          await for (final event in start(agent)) {
            recorder.handle(event);
            if (event is ErrorEvent) error = event.message;
          }
        } catch (e, trace) {
          recorder.handle(ErrorEvent("$e", trace: "$trace"));
          return ShellResult.failed("$e");
        } finally {
          // Closes the transcript with why it ended, so the absence of that
          // record stays the one thing that means the process died mid-turn.
          await recorder.close();
          recorder.dispose();
        }
        return _answerOf(recorder.parts, error);
      });
    } finally {
      _waitedOn.remove(agent);
    }
  }

  /// **What it said, off the record rather than off the deltas it streamed.**
  /// The recorder holds this exchange's whole message — see "One
  /// accumulation" — so one that was interrupted and carried on answers with
  /// both halves, which is what the one call that asked for it is owed.
  static ShellResult _answerOf(List<MessagePart> parts, String? error) {
    final said = Message(
      id: "",
      role: MessageRole.assistant,
      createdAt: DateTime.now(),
      parts: parts,
    ).plainText;
    if (error != null) return ShellResult.failed(error, output: said);
    final output = said.trim();
    if (output.isEmpty) {
      return const ShellResult.failed("The sub-agent produced no output.");
    }
    return ShellResult(returnCode: 0, output: output);
  }

  /// Sub-agent [id]'s transcript with [opening] written to it — the
  /// conversation a fork copies and the message asking — and the reply to
  /// [callId] opened under them, ready to be recorded into.
  ///
  /// The opening records are written here because nothing else will: the
  /// recorder writes a message's parts, and one level up it is `send` that
  /// lays the message itself down first.
  Future<TurnRecorder> _recorderFor(
    String id,
    String callId, {
    required List<Message> opening,
    required String agent,
  }) async {
    final recorder = TurnRecorder(append: (records) => log.append(id, records));
    await recorder.write(
      recordsOf([
        ...opening,
        Message(
          id: callId,
          role: MessageRole.assistant,
          createdAt: DateTime.now(),
          author: "@$agent",
        ),
      ]),
    );
    recorder.open(callId);
    return recorder;
  }

  /// Stop every sub-agent this turn is waiting on. Called by the parent's
  /// [BuiltinAgent.cancel].
  @override
  Future<void> cancel() async {
    final waited = [..._waitedOn];
    _waitedOn.clear();
    await Future.wait(waited.map((a) => a.cancel()));
  }
}
