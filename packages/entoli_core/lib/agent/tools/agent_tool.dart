import "../../model/agent_backend.dart";
import "../../model/agent_definition.dart";
import "../../model/agent_browser.dart" show BrowserUploadPolicy;
import "../../model/builtin_project.dart";
import "../../model/l10n/translation.dart";
import "../../model/models.dart";
import "../../model/prompt_library.dart";
import "../integrations/integration_kind.dart";
import "../llm/llm_client.dart";
import "../templates.dart" show defaultInlineLimit;
import "turn.dart";

/// What a turn may be offered: the platform's facts minus what the turn is
/// not offered — a headless turn's takes and a built-in project's. The input
/// to [ToolOffer], resolved by whoever starts the turn, before the agent
/// narrows it by what it was actually handed.
class AgentCapabilities {
  const AgentCapabilities({
    required this.commands,
    required this.webSearch,
    required this.ask,
    required this.task,
    required this.artifact,
    required this.createSkill,
    this.trigger = false,
    this.browser = false,
    this.integrations = false,
    this.mcp = false,
  });

  /// The full set, before the platform's facts or a project's takes away any
  /// of it: what a top-level turn in a user's project is offered.
  static const AgentCapabilities full = AgentCapabilities(
    commands: true,
    webSearch: true,
    ask: true,
    task: true,
    artifact: true,
    createSkill: true,
    trigger: true,
    integrations: true,
    mcp: true,
  );

  /// Whether a command can run at all: the platform's fact, which a project
  /// does not widen or narrow.
  final bool commands;
  final bool webSearch;
  final bool ask;
  final bool task;
  final bool artifact;
  final bool createSkill;
  final bool trigger;

  /// Whether the browser tools are offered: a browser picked in Settings >
  /// Agent Browser, on a platform that can drive one. Off in [full], since
  /// it is a pick rather than something every device has.
  final bool browser;

  /// Whether the device's integrations are offered — one switched on and
  /// granted, or one the agent could ask to switch on — where the project
  /// does not take them away.
  final bool integrations;

  /// Whether the MCP servers switched on for the turn's project are offered,
  /// where the project does not take them away.
  final bool mcp;

  /// What this device can offer, minus what [disabled] takes away — the
  /// project's takes, and a headless turn's.
  AgentCapabilities.forTurn({
    required bool commands,
    required Set<AgentCapability> disabled,
    bool browser = false,
  }) : this(
         commands: commands,
         webSearch: !disabled.contains(AgentCapability.webSearch),
         ask: !disabled.contains(AgentCapability.ask),
         task: !disabled.contains(AgentCapability.task),
         artifact: !disabled.contains(AgentCapability.artifact),
         createSkill: !disabled.contains(AgentCapability.createSkill),
         trigger: !disabled.contains(AgentCapability.trigger),
         browser: browser,
         integrations: !disabled.contains(AgentCapability.integrations),
         mcp: !disabled.contains(AgentCapability.mcp),
       );

  /// What a sub-agent runs under: unattended, so it asks nothing and
  /// publishes nothing — there is no viewer to open what it made — and
  /// starts sub-agents of its own only where it [delegates].
  AgentCapabilities unattended({bool delegates = false}) => AgentCapabilities(
    commands: commands,
    webSearch: webSearch,
    ask: false,
    task: task && delegates,
    artifact: false,
    createSkill: false,
    trigger: false,
    integrations: integrations,
    mcp: mcp,
  );
}

/// Everything that decides which tools a turn is offered and how each is
/// worded, and nothing else. One value because the tool list and the system
/// prompt are both built from it: a prompt that advertises a tool the list
/// does not carry is a call the model makes into silence. The live turn's is
/// `BuiltinAgent.offer`; the prefill builds the default one, and a turn that
/// differs from it misses the warmed prefix rather than the two disagreeing.
class ToolOffer {
  const ToolOffer({
    this.caps = AgentCapabilities.full,
    this.skills = const [],
    this.memory = false,
    this.images = false,
    this.screenshots = false,
    this.uploads = BrowserUploadPolicy.classifier,
    this.trustedInput = true,
    this.oneShot = false,
    this.sandboxed = false,
    this.background = false,
    this.sessions = false,
    this.parent = false,
    this.participants,
    this.mayDecline = false,
    this.editsSettings = false,
    this.editsMcp = false,
    this.loadedSkills = const {},
    this.attachments = false,
    this.connectors = const [],
    this.switchable = const [],
    this.agent = AgentDefinition.blank,
  });

  /// What the turn may have, already narrowed by what the agent was handed.
  final AgentCapabilities caps;

  /// Who the turn runs as, which picks among the tools [caps] leaves.
  final AgentDefinition agent;

  /// The whole skill library, both invocation halves: the `skill` tool reads
  /// the model-invocable half, and so does its section of the prompt.
  final List<PromptDocument> skills;

  /// A memory store is there to save to and search.
  final bool memory;

  /// An image model is set, and there is somewhere to keep what it makes.
  final bool images;

  /// The model reads images, and there is somewhere to keep a screenshot.
  final bool screenshots;

  /// Who picks what `browser_upload` sends.
  final BrowserUploadPolicy uploads;

  /// The browser's clicks reach a page as a person's: what a drag and a file
  /// chooser need. Not iOS's, whose clicks are a script's.
  final bool trustedInput;

  /// A sub-agent's turn: commands one-shot, no plan, no triggers, no browser.
  final bool oneShot;

  /// The terminal environment enforces a sandbox, so leaving it means
  /// something and `bash` offers it.
  final bool sandboxed;

  /// The shell can leave a run going, and this turn hears how it ended.
  final bool background;

  /// The turn can start sub-sessions: chats of their own, under this one.
  final bool sessions;

  /// The turn is a sub-agent's, with whoever started it to message.
  final bool parent;

  /// Its sub-agents may work in the background: only a chat's, since a
  /// sub-agent's report would reach nobody once that sub-agent had finished.
  bool get delegatesInBackground => !oneShot;

  /// The room's members, on an Omada turn; null on any other.
  final List<PromptDocument>? participants;

  /// The turn may decline its say with `end_turn` — see
  /// `BuiltinAgent.mayDecline`.
  final bool mayDecline;

  /// The turn can change Entoli's own settings.
  final bool editsSettings;

  /// The turn can add and remove MCP servers.
  final bool editsMcp;

  /// The skills the session has loaded, which open their [ToolScope]s.
  final Set<String> loadedSkills;

  /// The chat has a `resources/` to copy attachments out of.
  final bool attachments;

  /// What beyond the app's own tools the turn may reach: the device's
  /// integrations switched on and granted, and the project's MCP servers
  /// switched on. Each adds its own tools after the registry's where [caps]
  /// offers them, most in a [ToolScope].
  final List<ToolSource> connectors;

  /// The device's integrations the user could switch on for this turn:
  /// implemented here, not yet switched on and granted.
  final List<IntegrationKind> switchable;
}

/// What adds tools to a turn beyond the registry's own: a [ToolScope], or a
/// connector, which the offer knows only as this so the tools stay below
/// what they reach.
abstract interface class ToolSource {
  List<AgentTool> tools(ToolOffer offer);
}

/// Tools the model is shown only once the session has loaded [skill], whose
/// words say what they are for. The scope alone says which they are: a tool
/// knows nothing of being in one. Each is declared beside its tools and listed
/// in `tool_scopes.dart`.
abstract class ToolScope implements ToolSource {
  const ToolScope();

  /// The name of the skill that opens it.
  String get skill;

  bool isOpen(ToolOffer offer) => offer.loadedSkills.contains(skill);

  /// The tools this turn gets by opening it: none where the turn may have none
  /// of them.
  Iterable<AgentTool> opened(ToolOffer offer) =>
      tools(offer).where((tool) => tool.handed);

  /// Whether loading its skill would give the turn nothing.
  bool isEmpty(ToolOffer offer) => opened(offer).isEmpty;

  /// Readies its tools as its skill is loaded, and again at the head of a turn
  /// that finds it open, answering what the model should hear of it: an MCP
  /// server connecting. Null for nothing to say.
  Future<String?> prepare(Turn turn, ToolOffer offer) async => null;
}

/// The headings the agent editor groups the grantable tools under, in its
/// order.
enum ToolGroup {
  files,
  shell,
  web,
  browser,
  skills,
  plan,
  memory,
  triggers,
  artifacts,
  images,
  directories,
  settings,

  /// Gates the integrations' tools; the editor draws them by integration,
  /// under a heading of its own, rather than under this.
  integrations,

  /// Gates the MCP servers' tools, drawn by server like the integrations.
  mcp;

  Phrase get label => Phrase(
    (tr) => switch (this) {
      files => tr.view.files,
      shell => tr.catalog.shell,
      web => tr.catalog.web,
      browser => tr.catalog.browser,
      skills => tr.model.skills,
      plan => tr.transcript.plan,
      memory => tr.catalog.memory,
      triggers => tr.catalog.triggers,
      artifacts => tr.model.artifacts,
      images => tr.catalog.images,
      directories => tr.catalog.directories,
      settings => tr.common.settings,
      integrations => tr.catalog.integrations,
      mcp => tr.catalog.mcpServers,
    },
  );
}

/// One tool the model can call: everything about it in one place — what the
/// model is told, when it is offered, what it adds to the system prompt, and
/// what it does. The tool list, the dispatch and the prompt are all read off
/// the registry (`registry.dart`), so adding a tool is a class and a line
/// there.
///
/// Built per turn over the turn's [offer], so every member is a getter a
/// tool answers from it: a constant for most, worked out for the few whose
/// wording depends on the turn.
abstract class AgentTool {
  AgentTool(this.offer);

  final ToolOffer offer;

  /// What the model calls it by, and what the log records.
  String get name;

  /// What an agent's `tools:` names it by: [name], except where two tools
  /// answer to one name and an agent picks between them.
  String get id => name;

  /// Where the agent editor lists it, or null for a tool that is not an
  /// agent's to be granted — the turn's own machinery, which an agent's list
  /// neither adds nor takes away.
  ToolGroup? get group;

  /// Whether an agent with no `tools:` list has it. False is a tool only the
  /// agents that name it see, so nobody else's prompt carries it.
  bool get onByDefault => true;

  /// Whether its description and schema are the app's own, read through
  /// `handedProse`. A server's are passed as they are: a `{{#tool}}` in them
  /// is the server's text, not the app's markup.
  bool get appWorded => true;

  String get description;

  /// The JSON schema of the arguments.
  Map<String, dynamic> get schema;

  /// Whether this turn is offered it. A call to a tool the turn was not
  /// offered is answered as an unknown tool.
  bool get offered => true;

  /// Whether this turn is handed it: [offered], and among the agent's tools
  /// where it is one an agent's list grants. What the tool list is built from,
  /// and what a tool naming another to the model checks first. One in a
  /// [ToolScope] also waits for that to open, so there ask the scope.
  bool get handed =>
      offered &&
      (group == null || offer.agent.offers(id, byDefault: onByDefault));

  /// What the spinner says while it runs, or null for the ones that finish
  /// too fast to be worth naming: a label that flashes is worse than none.
  Phrase? get runningLabel => null;

  /// What the system prompt's "you call a tool when you need to" says this
  /// tool is for. A group that shares one (the files', the plan's) says it
  /// once, on one of its members.
  String? get fragment => null;

  /// Its own section of the system prompt, where the description is not room
  /// enough. Shared by a group the way [fragment] is.
  String? get section => null;

  /// What the model is told when it replies with no tool call while this
  /// tool's work is unfinished, or null where a stop is an answer. The loop
  /// asks the tools it offered this turn, steers with the first answer, and
  /// keeps the budget of how often; the tool knows only what is unfinished.
  /// The plan's: tasks left in a plan under way; the task list's: tasks
  /// left on it.
  Future<String?> beforeStop(Turn turn) async => null;

  /// How many times in a turn [beforeStop] may send the turn back, within
  /// the loop's own budget.
  int get stopNudges => 2;

  /// Run [call], reporting it and answering it: every call is reported with
  /// a [ToolCallEvent] and answered with a [ToolResultEvent], whatever else
  /// happens between — a provider that sees a call with no result rejects
  /// the next turn.
  Stream<AgentEvent> run(LlmToolCall call, Turn turn);

  /// Above how many characters a result of this tool is saved to a file in
  /// the chat's workspace and worded for the model as a preview and the
  /// path, the whole of it staying on the log for the chat to show. Null for
  /// a tool that bounds its own result. See "Tools" in `AGENTS.md`.
  int? get inlineLimit => defaultInlineLimit;

  /// Whether a message's calls to this tool run as one batch, after its other
  /// calls, rather than in order among them: a fan-out that runs them at once.
  bool get batched => false;

  /// A message's calls to a [batched] tool, all of them answered.
  Stream<AgentEvent> runAll(List<LlmToolCall> calls, Turn turn) async* {
    for (final call in calls) {
      yield* run(call, turn);
    }
  }
}

/// The names of [tools] the turn is handed, in order.
List<String> handedNames(List<AgentTool> tools) => {
  for (final tool in tools)
    if (tool.handed) tool.name,
}.toList();

/// Words several tools share, said once, by the first of [group] handed,
/// with the handed ones' names in backticks joined by "/": null from any
/// other member, so an agent's list that leaves some out never has them named.
String? sharedFragment(AgentTool tool, List<AgentTool> group, String what) {
  final names = handedNames(group);
  if (names.firstOrNull != tool.name) return null;
  return "${names.map((n) => "`$n`").join("/")} $what";
}

/// [call] as reported, with [text] as what the label shows of it.
ToolCallEvent toolCalled(LlmToolCall call, [String? text]) => ToolCallEvent(
  ToolCall(
    id: call.id,
    name: call.name,
    argumentsJson: call.argumentsJson,
    argumentsText: text,
    signature: call.signature,
  ),
);

ToolResultEvent toolOk(LlmToolCall call, String output) =>
    ToolResultEvent(ToolResult(callId: call.id, returnCode: 0, output: output));

ToolResultEvent toolFailed(LlmToolCall call, String problem) => ToolResultEvent(
  ToolResult(
    callId: call.id,
    returnCode: -1,
    output: "",
    exceptionInfo: problem,
  ),
);

/// A call that could not be run at all: the UI still sees the pair, and the
/// model still gets told why.
Stream<AgentEvent> toolRejected(LlmToolCall call, String problem) async* {
  yield toolCalled(call);
  yield toolFailed(call, problem);
}
