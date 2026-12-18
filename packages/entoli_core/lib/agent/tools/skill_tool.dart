import "../../model/prompt_library.dart";
import "../../model/agent_backend.dart";
import "../../model/tool_arg.dart";
import "../llm/llm_client.dart";
import "../text_search.dart";
import "agent_tool.dart";
import "tool_scopes.dart";
import "turn.dart";

/// The one tool that answers from the library rather than the machine: the
/// model names a skill and is handed its instructions, base directory
/// included. Offered wherever a model-invocable skill exists — reading text
/// needs no shell, so it is offered with or without one, like `ask_user`.
/// Read-only and instant, so no approval and no running label.
///
/// The refusal for a `disable-model-invocation` skill is deliberate wording
/// rather than a plain no: the skill is *available*, just not to the model,
/// and one that is told only "no" will try the workflow by other means.
class SkillTool extends AgentTool {
  SkillTool(super.offer);

  @override
  ToolGroup get group => ToolGroup.skills;

  @override
  String get name => skillToolName;

  /// The skill [call] loads, or null for a call to another tool.
  static String? loadedBy(LlmToolCall call) => call.name == skillToolName
      ? stringArg(call.argumentsJson, "skill")
      : null;

  /// The skills worth loading: not one whose tools this turn cannot have.
  late final List<PromptDocument> loadable = () {
    final empty = emptyScopes(offer);
    return [
      for (final skill in offer.skills)
        if (skill.modelLoadable && !empty.contains(skill.name)) skill,
    ];
  }();

  @override
  bool get offered => loadable.isNotEmpty;

  /// Whether the model has tools of [scope], or can load the skill that opens
  /// it.
  bool reaches(ToolScope scope) => scope.isOpen(offer)
      ? scope.opened(offer).isNotEmpty
      : handed && loadable.any((skill) => skill.name == scope.skill);

  @override
  String get section {
    final listed = [
      for (final skill in loadable)
        ?skill.listing.line(skill.name, _descriptionOf(skill)),
    ];
    return """## Skills

Skills are named procedures, packaged as instructions with whatever files they
need. Available to you:

${listed.join("\n")}

A line may say only part of what its skill is for. Where one might suit the
task, look with `$skillSearchToolName`, which answers with full descriptions
and finds any skill missing above.

Load one with the `$skillToolName` tool when the task suits it. The result
carries its instructions and the base directory its files are in.""";
  }

  @override
  String get description =>
      "Load a skill's instructions. The skills "
      "available to you are listed under Skills in the system prompt; call "
      "this with one's name to read what it says before doing what it "
      "describes. Its files, where it has any, are under the base directory "
      "the result names.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "skill": {
        "type": "string",
        "description": "The name of the skill to load.",
      },
      "args": {
        "type": "string",
        "description":
            "Optional arguments for the skill: the subject it "
            "is being applied to.",
      },
    },
    "required": ["skill"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final name = stringArg(call.argumentsJson, "skill");
    if (name == null) {
      yield* toolRejected(call, skillFormatError);
      return;
    }
    final arguments = stringArg(call.argumentsJson, "args") ?? "";
    yield toolCalled(call, arguments.isEmpty ? name : "$name $arguments");

    final document = loadable.where((s) => s.name == name).firstOrNull;
    if (document == null) {
      final reserved = offer.skills.any(
        (s) => s.name == name && !s.modelLoadable,
      );
      yield toolFailed(
        call,
        reserved
            ? skillReserved(name)
            : skillUnknown(name, loadable.map((s) => s.name)),
      );
      return;
    }
    // The base directory translated to the guest's paths, where the shell
    // runs inside one, so the model can `cd` to it and run its scripts.
    var body = skillPrompt(document, arguments);
    for (final MapEntry(:key, :value) in turn.shell.hostToGuestPaths.entries) {
      body = body.replaceAll(key, value);
    }
    // What the skill's scope says as it readies its tools: an MCP server
    // that could not be reached, say.
    for (final scope in toolScopesOf(offer)) {
      if (scope.skill != name) continue;
      if (await scope.prepare(turn, offer) case final note?) {
        body = "$body\n\n$note";
      }
    }
    yield toolOk(call, body);
  }
}

/// Finds skills by what they are for, since the prompt lists most in part.
class SkillSearchTool extends AgentTool {
  SkillSearchTool(super.offer);

  static const _limit = 10;

  /// Not granted on its own: it goes with [SkillTool], whose loading is what
  /// finding one is for.
  @override
  ToolGroup? get group => null;

  @override
  String get name => skillSearchToolName;

  @override
  bool get offered => offer.agent.offers(skillToolName, byDefault: true);

  @override
  String get description =>
      "Search the skills you can load, by what they are for. Returns up to "
      "$_limit, the closest first, each with its full description. It matches "
      "words rather than meanings, so give several keywords, and try others "
      "where nothing fits.";

  @override
  Map<String, dynamic> get schema => const {
    "type": "object",
    "properties": {
      "query": {
        "type": "string",
        "description": "What the skill should be for, as a few keywords.",
      },
    },
    "required": ["query"],
  };

  @override
  Stream<AgentEvent> run(LlmToolCall call, Turn turn) async* {
    final query = stringArg(call.argumentsJson, "query");
    if (query == null) {
      yield* toolRejected(
        call,
        'The $skillSearchToolName tool takes {"query": "..."}; '
        "that argument was missing.",
      );
      return;
    }
    yield toolCalled(call, query);
    final found = _matching(query);
    yield toolOk(
      call,
      found.isEmpty
          ? "No skill matches. Try other keywords."
          : [
              for (final skill in found)
                "- ${skill.name}: ${_descriptionOf(skill)}",
            ].join("\n"),
    );
  }

  List<PromptDocument> _matching(String query) => TextSearch(
    SkillTool(offer).loadable,
    (skill) => [
      (text: skill.name, weight: 2),
      (text: skill.tags ?? "", weight: 1.5),
      (text: skill.description ?? "", weight: 1),
    ],
  ).closest(query, limit: _limit);
}

String _descriptionOf(PromptDocument skill) =>
    skill.description ?? "(no description)";

const skillToolName = "skill";
const skillSearchToolName = "skill_search";

/// What the model is told when it called the tool with no skill named.
const skillFormatError =
    'The $skillToolName tool takes {"skill": "...", "args": "..."}; the '
    '"skill" argument was missing.';

/// What a name the library does not know is answered with. Listing the rest
/// is what turns a refusal into a correction; the tool is offered only where
/// there is something to list.
String skillUnknown(String name, Iterable<String> available) =>
    "There is no skill called '$name'. The skills you can load are "
    "${available.map((s) => "'$s'").join(", ")}.";

/// What a skill reserved for the user is answered with. The refusal says not
/// to work around it, because a model told only "no" will try the same thing
/// by other means.
String skillReserved(String name) =>
    "The skill '$name' is reserved for explicit user invocation: it runs only "
    "when the user sends it as /$name. Do not replicate this skill's workflow "
    "by other means.";

/// The skill as the tool hands it over — [withArguments] over the document's
/// body, which is the same string a `/name` message records, so both routes
/// put the same words in front of the model.
String skillPrompt(PromptDocument document, String arguments) =>
    withArguments(document.body, arguments);
