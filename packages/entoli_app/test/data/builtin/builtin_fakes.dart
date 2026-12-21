import "dart:async";
import "dart:convert";

import "package:entoli_core/agent/integrations/calendar/calendar_integration.dart";
import "package:entoli_core/agent/integrations/calendar/tasks_integration.dart";
import "package:entoli_core/agent/integrations/clock/clock_integration.dart";
import "package:entoli_core/agent/integrations/email/email_integration.dart";
import "package:entoli_core/agent/integrations/files/external_files_integration.dart";
import "package:entoli_core/agent/integrations/messages/message_history_integration.dart";
import "package:entoli_core/agent/integrations/messages/messages_integration.dart";
import "package:entoli_core/agent/integrations/music/music_integration.dart";
import "package:entoli_core/model/delegation.dart";
import "package:entoli_core/model/models.dart" show ChatState, CompletionKind;
import "package:entoli_core/agent/builtin_agent.dart" show BuiltinSession;
import "package:entoli_core/agent/goal_reviewer.dart";
import "package:entoli_core/agent/llm/llm_client.dart";
import "package:entoli_core/model/server_model.dart";
import "package:entoli_core/agent/llm/providers/provider.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/registry.dart" show offeredTools;
import "package:entoli_core/agent/tools/turn.dart";
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_shell/sandbox_grants.dart" show MachineSandboxFolders;
import "package:entoli_core/model/artifact.dart";
import "package:entoli_core/model/ask.dart";
import "package:entoli_core/model/goal.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/sandbox_exit.dart";
import "package:entoli_core/model/project_folder.dart" show ProjectFolders;
import "package:entoli_core/model/prompt_library.dart" show PromptDocument;
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/web_search.dart";
import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;
import "package:http/http.dart" as http;

import "../../fakes.dart";

/// A provider whose client is whatever the test builds.
class FakeProvider extends LlmProvider {
  FakeProvider(super.config, this.build);

  final LlmClient Function(LlmProviderConfig config, String? apiKey) build;

  @override
  LlmClient client(String? apiKey) => build(config, apiKey);

  @override
  Future<List<ServerModel>> describeModels(
    String? apiKey, {
    http.Client? httpClient,
  }) async => const [ServerModel("fake-model")];

  @override
  Future<bool> checkKey(String apiKey, {http.Client? httpClient}) async => true;
}

/// The names of the tools [offer] hands.
Set<String> offered(ToolOffer offer) => {
  for (final tool in offeredTools(offer)) tool.name,
};

/// An agent whose file grants it [tools].
AgentDefinition agentGranted(String tools) => AgentDefinition.of(
  PromptDocument.parse(
    CompletionKind.agent,
    "someone",
    "---\ntools: $tools\n---\nB",
  ),
);

/// For a tool that needs nothing of its turn.
class NoTurn implements Turn {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// A skill as the library holds one: a body the model is handed whole.
PromptDocument skillDoc(
  String name, {
  String description = "a description",
  bool modelInvocable = true,
  String body = r"Do $ARGUMENTS.",
}) => PromptDocument(
  kind: CompletionKind.skill,
  name: name,
  frontmatter: {"description": description},
  metadata: {if (!modelInvocable) "disable-model-invocation": "true"},
  body: body,
);

// Only their tools are built here, so nothing else of them is ever called.
mixin _Unbuilt {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Calendar extends CalendarIntegration
    with _Unbuilt
    implements AnswersInvitations, ShowsInvitations {}

class _Tasks extends TasksIntegration with _Unbuilt {}

class _Clock extends ClockIntegration with _Unbuilt {}

class _Music extends MusicIntegration with _Unbuilt {}

class _Email extends EmailIntegration with _Unbuilt {}

class _Messages extends MessagesIntegration with _Unbuilt {}

class _MessageHistory extends MessageHistoryIntegration with _Unbuilt {}

class _Files extends ExternalFilesIntegration with _Unbuilt {}

/// One of each integration, for what its tools say and when they are handed.
final everyIntegration = <ToolSource>[
  FakeLocation(),
  _Calendar(),
  _Tasks(),
  _Clock(),
  _Music(),
  _Email(),
  _Messages(),
  _MessageHistory(),
  _Files(),
];

/// A session whose user already sent the skill that opens [scope].
BuiltinSession sessionOpening(ToolScope scope) => BuiltinSession()
  ..messages.add(
    LlmMessage(role: LlmRole.user, text: "Body", skill: scope.skill),
  );

/// A model that says whatever the test scripted, one list of chunks per call.
class FakeLlmClient implements LlmClient {
  FakeLlmClient(this.turns);

  /// One entry per model call, in order. A turn that throws is how a failing
  /// request is scripted.
  final List<List<LlmChunk>> turns;

  /// What each call was sent, so a test can assert the observation the model
  /// was shown rather than only the event the UI saw.
  final List<List<LlmMessage>> sent = [];
  final List<
    ({
      String model,
      List<LlmTool> tools,
      double? temperature,
      String? reasoningEffort,
      LlmOutputLimit outputLimit,
    })
  >
  calls = [];

  int _at = 0;
  bool closed = false;

  /// Thrown instead of streaming, for whichever calls name themselves here.
  final Map<int, Object> failures = {};

  /// Calls that send nothing, the way a model thinking in silence does,
  /// until the caller stops listening; [dropped] counts those that did.
  final Set<int> silences = {};
  int dropped = 0;

  /// Calls that wait on their completer before answering, for a test to
  /// hold a run mid-turn; complete any left in tearDown.
  final Map<int, Completer<void>> holds = {};

  /// Each call's index, as it is made: what a test awaits to know a held
  /// call is the one a run is waiting in.
  Stream<int> get started => _started.stream;
  final _started = StreamController<int>.broadcast();

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) async* {
    final at = _at++;
    sent.add(List.of(messages));
    calls.add((
      model: model,
      tools: tools,
      temperature: temperature,
      reasoningEffort: reasoningEffort,
      outputLimit: outputLimit,
    ));
    _started.add(at);
    await holds[at]?.future;
    final failure = failures[at];
    if (failure != null) throw failure;
    if (silences.contains(at)) {
      yield* StreamController<LlmChunk>(onCancel: () => dropped++).stream;
      return;
    }
    if (at >= turns.length) throw StateError("no scripted turn $at");
    yield* Stream.fromIterable(turns[at]);
  }

  @override
  void close() => closed = true;
}

/// Wraps a [FakeLlmClient] to track how many [stream] calls were in flight at
/// once, for asserting the [RateLimitGate]'s concurrency cap. Each call
/// increments a counter on entry and decrements it on stream close (normal,
/// thrown, or cancelled), recording the high-water mark in [maxConcurrent].
class ConcurrentFakeLlmClient implements LlmClient {
  ConcurrentFakeLlmClient(this.inner);

  final FakeLlmClient inner;

  int _inFlight = 0;
  int maxConcurrent = 0;

  @override
  Stream<LlmChunk> stream(
    List<LlmMessage> messages, {
    required String model,
    List<LlmTool> tools = const [],
    double? temperature,
    String? reasoningEffort,
    LlmOutputLimit outputLimit = const LlmOutputLimit(),
  }) async* {
    _inFlight++;
    if (_inFlight > maxConcurrent) maxConcurrent = _inFlight;
    try {
      yield* inner.stream(
        messages,
        model: model,
        tools: tools,
        temperature: temperature,
        reasoningEffort: reasoningEffort,
        outputLimit: outputLimit,
      );
    } finally {
      _inFlight--;
    }
  }

  @override
  void close() => inner.close();
}

/// A shell that answers from a table instead of running anything.
class FakeShell extends Shell {
  FakeShell(
    this.respond, {
    this.canRunCommands = true,
    this.home,
    this.canRunInBackground = false,
    this.folders = const ProjectFolders.none(),
    this.guestRoot,
  });

  final ShellResult Function(String command) respond;

  /// The machine user's home, where a test needs a `~` to land somewhere.
  final String? home;

  @override
  String? get machineHome => home;

  /// Set for a phone's shell, whose commands run in the app's Linux.
  @override
  final String? guestRoot;

  /// What every project's commands can do with its folder.
  final ProjectFolders folders;

  @override
  ProjectFolders projectFolders({String? project}) => folders;

  /// This machine's, so the gate's grants are the ones a real run gets.
  @override
  late final SandboxFolders sandboxFolders = MachineSandboxFolders(home);

  final List<String> ran = [];

  /// Where each of [ran] was started, in step with it.
  final List<String> cwds = [];

  /// The `HOME` each of [ran] was given, in step with it.
  final List<String> homes = [];

  /// The directories each command was told it must not write.
  final List<List<String>> readOnlys = [];

  /// The timeout each of [ran] was given, in step with it.
  final List<Duration> timeouts = [];

  /// The project environment each of [ran] was handed, in step with it.
  final List<Map<String, String>?> environments = [];

  /// Whether each of [ran] was a one-shot, in step with it.
  final List<bool> oneShots = [];

  /// Whether each of [ran] asked for a restart, in step with it.
  final List<bool> restarts = [];

  /// The sandbox each of [ran] was handed, in step with it.
  final List<CommandSandbox?> sandboxes = [];

  final List<String> killed = [];

  /// The sessions [closeSession] ended, in the order they ended.
  final List<String> closedSessions = [];

  /// Commands that never finish on their own, so a test can drive an abort.
  final Set<String> hang = {};

  /// What a hung command had printed by the time it was killed.
  String killedOutput = "";

  /// Every run's live output, set by a test as a command would print.
  final printed = ValueNotifier<String?>(null);

  final List<_FakeRun> _hung = [];

  /// Ends every hung command with [result].
  void finishHung(ShellResult result) {
    for (final run in _hung) {
      if (!run._done.isCompleted) run._done.complete(result);
    }
  }

  @override
  void closeSession(String cwd) => closedSessions.add(cwd);

  @override
  final bool canRunCommands;

  @override
  final bool canRunInBackground;

  /// The pid every run reports, counting up from here.
  int nextPid = 4000;

  @override
  String get platformDescription => "TestOS 1.0 test";

  @override
  ShellRun start(
    String command, {
    required String cwd,
    required String home,
    required Duration timeout,
    Map<String, String>? environment,
    bool oneShot = false,
    bool restart = false,
    String? project,
    CommandSandbox? sandbox,
    List<String> readOnly = const [],
  }) {
    ran.add(command);
    readOnlys.add(readOnly);
    cwds.add(cwd);
    homes.add(home);
    timeouts.add(timeout);
    environments.add(environment);
    oneShots.add(oneShot);
    restarts.add(restart);
    sandboxes.add(sandbox);
    return _FakeRun(this, command, nextPid++);
  }
}

class _FakeRun implements ShellRun {
  _FakeRun(this.shell, this.command, this._pid) {
    if (shell.hang.contains(command)) {
      shell._hung.add(this);
    } else {
      _done.complete(shell.respond(command));
    }
  }

  final FakeShell shell;
  final String command;
  final int _pid;
  final Completer<ShellResult> _done = Completer();

  @override
  Future<ShellResult> get result => _done.future;

  @override
  ValueListenable<String?>? get output => shell.printed;

  @override
  Future<int?> get pid async => _pid;

  @override
  Future<void> kill() async {
    shell.killed.add(command);
    if (!_done.isCompleted) {
      _done.complete(
        ShellResult.failed(
          "The command was interrupted and killed.",
          output: shell.killedOutput,
        ),
      );
    }
  }
}

/// One assistant turn that calls `bash` with [command].
LlmCompletion bashCall(
  String command, {
  String id = "call-1",
  String text = "",
  Map<String, Object?> extra = const {},
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    text: text,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: "bash",
        argumentsJson: jsonEncode({"command": command, ...extra}),
      ),
    ],
  ),
);

/// One assistant turn that calls a tool by name with a map of arguments —
/// the shape any structured tool call takes in a test. Named for the file
/// tools because that is what most tests call, but not limited to them.
LlmCompletion fileCall(
  String tool,
  Map<String, Object?> arguments, {
  String id = "file-1",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    toolCalls: [
      LlmToolCall(id: id, name: tool, argumentsJson: jsonEncode(arguments)),
    ],
  ),
);

/// One assistant turn that asks the user something. [arguments] is passed as
/// the model wrote it, so a test can hand over a shape nobody designed for.
LlmCompletion askCall(Object arguments, {String id = "ask-1"}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: askToolName,
        argumentsJson: arguments is String ? arguments : jsonEncode(arguments),
      ),
    ],
  ),
);

/// One assistant turn that says something and calls nothing.
LlmCompletion saidOnly(String text, {LlmStop stop = LlmStop.answered}) =>
    LlmCompletion(
      stop: stop,
      message: LlmMessage(role: LlmRole.assistant, text: text),
    );

/// One assistant turn that spawns several sub-agents at once, the fan-out a
/// `task` batch is for. [tasks] is agent-name to prompt, and the call ids are
/// `t1`, `t2`, ... in the order given — which is the order the model made them.
LlmCompletion taskCalls(List<(String, String)> tasks) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    toolCalls: [
      for (final (i, (agent, prompt)) in tasks.indexed)
        LlmToolCall(
          id: "t${i + 1}",
          name: "task",
          argumentsJson: jsonEncode({"agent": agent, "prompt": prompt}),
        ),
    ],
  ),
);

/// One assistant turn that spawns a sub-agent via the `task` tool.
LlmCompletion taskCall(
  String agent,
  String prompt, {
  String id = "task-1",
  String text = "",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    text: text,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: "task",
        argumentsJson: jsonEncode({"agent": agent, "prompt": prompt}),
      ),
    ],
  ),
);

/// One assistant turn that calls `send_message`: to a sub-agent's id, or to
/// "parent" from a sub-agent.
LlmCompletion sendMessageCall(
  String to,
  String message, {
  String id = "message-1",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: "send_message",
        argumentsJson: jsonEncode({"to": to, "message": message}),
      ),
    ],
  ),
);

/// One assistant turn that calls `websearch`.
LlmCompletion searchCall(
  String query, {
  String id = "search-1",
  String text = "",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    text: text,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: "websearch",
        argumentsJson: jsonEncode({"query": query}),
      ),
    ],
  ),
);

/// One assistant turn that calls `webfetch`.
LlmCompletion fetchCall(
  String url, {
  String id = "fetch-1",
  String text = "",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    text: text,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: "webfetch",
        argumentsJson: jsonEncode({"url": url}),
      ),
    ],
  ),
);

/// One assistant turn that calls `artifact`.
LlmCompletion artifactCall(
  String path, {
  String? title,
  String? artifactId,
  String id = "art-1",
  String text = "",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    text: text,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: artifactToolName,
        argumentsJson: jsonEncode({
          "path": path,
          "title": ?title,
          "artifact_id": ?artifactId,
        }),
      ),
    ],
  ),
);

/// One assistant turn that calls `read`.
LlmCompletion readCall(
  String path, {
  int? offset,
  int? limit,
  String id = "read-1",
  String text = "",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    text: text,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: "read",
        argumentsJson: jsonEncode({
          "path": path,
          "offset": ?offset,
          "limit": ?limit,
        }),
      ),
    ],
  ),
);

/// One assistant turn that calls `write`.
LlmCompletion writeCall(
  String path,
  String content, {
  String id = "write-1",
  String text = "",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    text: text,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: "write",
        argumentsJson: jsonEncode({"path": path, "content": content}),
      ),
    ],
  ),
);

/// One assistant turn that calls `edit`.
LlmCompletion editCall(
  String path,
  String oldString,
  String newString, {
  bool replaceAll = false,
  String id = "edit-1",
  String text = "",
}) => LlmCompletion(
  message: LlmMessage(
    role: LlmRole.assistant,
    text: text,
    toolCalls: [
      LlmToolCall(
        id: id,
        name: "edit",
        argumentsJson: jsonEncode({
          "path": path,
          "old_string": oldString,
          "new_string": newString,
          if (replaceAll) "replace_all": true,
        }),
      ),
    ],
  ),
);

/// A web search that answers from a table instead of reaching the network.
class FakeWebSearch extends WebSearch {
  FakeWebSearch({this.searchResult, this.fetchResult});

  /// What `search` returns. Defaults to no hits.
  WebSearchResult Function(String query)? searchResult;

  /// What `fetch` returns. Defaults to a generic success.
  ShellResult Function(String url)? fetchResult;

  final List<String> searched = [];
  final List<String> fetched = [];

  @override
  Future<WebSearchResult> search(String query) async {
    searched.add(query);
    return searchResult?.call(query) ?? const WebSearchResult([]);
  }

  @override
  Uri? searchPageUrl(String query) =>
      Uri.https("search.test", "/", {"q": query});

  @override
  Future<ShellResult> fetch(String url) async {
    fetched.add(url);
    return fetchResult?.call(url) ??
        const ShellResult(returnCode: 0, output: "Page content.");
  }
}

ShellResult ok(String output, {String? cwd}) =>
    ShellResult(returnCode: 0, output: output, cwd: cwd);

/// A classifier that answers from a table instead of reaching a model.
class FakeClassifier implements PermissionClassifier {
  FakeClassifier({this.decision = ClassifierVerdict.allow});

  /// What every call returns. Tests that need per-command decisions swap this
  /// out between turns.
  ClassifierVerdict Function(String toolName, String arguments)? decide;

  /// The default decision when [decide] is not set.
  ClassifierVerdict decision;

  final List<({String tool, String args})> classified = [];

  /// The writable set each call was told, beside the workspace.
  final List<List<String>> alsoWritable = [];

  /// What each call was told it asks for past its sandbox.
  final List<SandboxExit?> exits = [];

  /// What the user asked for, as each call was told it.
  final List<ClassifierRequest?> requests = [];

  @override
  Future<ClassifierVerdict> classify(
    String toolName,
    String argumentsJson, {
    required String workspace,
    List<String> alsoWritable = const [],
    SandboxExit? exit,
    ClassifierRequest? request,
  }) async {
    classified.add((tool: toolName, args: argumentsJson));
    this.alsoWritable.add(alsoWritable);
    exits.add(exit);
    requests.add(request);
    return decide?.call(toolName, argumentsJson) ?? decision;
  }
}

/// A chat's goal held where a test can move it, as the room's log would:
/// [read] is the reader a turn is handed.
class FakeGoal {
  FakeGoal(this.goal);

  ChatGoal? goal;

  ChatGoal? read() => goal;
}

/// A reviewer that answers [verdicts] in order — null being one that gave no
/// usable answer — and keeps what it was shown. [whileReading] runs inside
/// the review, the moment a user's pause would land in.
class FakeGoalReviewer implements GoalReviewer {
  FakeGoalReviewer(List<GoalVerdict?> verdicts, {this.whileReading})
    : _verdicts = [...verdicts];

  final List<GoalVerdict?> _verdicts;
  final void Function()? whileReading;

  /// The conversation each review read.
  final List<List<LlmMessage>> read = [];

  @override
  Future<GoalVerdict?> review(
    String objective,
    List<LlmMessage> transcript,
  ) async {
    read.add(List.of(transcript));
    whileReading?.call();
    return _verdicts.removeAt(0);
  }
}

/// Makes `task` offered; never run by the tests that pass it.
class UnusedDelegation implements Delegation {
  @override
  bool get startsSessions => false;

  @override
  bool get hasParent => false;

  @override
  Future<ShellResult> start({
    required String id,
    required String agent,
    required String prompt,
    bool fork = false,
    bool background = false,
  }) => throw UnimplementedError();

  @override
  Future<ShellResult> message(
    String to,
    String text, {
    required String callId,
    bool background = false,
  }) => throw UnimplementedError();

  @override
  Future<ChatState> startSession({
    required String title,
    required String prompt,
    bool fork = false,
  }) => throw UnimplementedError();

  @override
  Future<ShellResult?> resume(String id, {required String callId}) async =>
      null;

  @override
  Future<ShellResult> stop(String id) => throw UnimplementedError();

  @override
  Future<void> cancel() async {}
}
