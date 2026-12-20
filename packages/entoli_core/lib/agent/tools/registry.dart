import "package:collection/collection.dart";

import "../../model/prompt_library.dart" show resolveBlocks;
import "../connectors/connector.dart" show connectorTools;
import "../llm/llm_client.dart";
import "../templates.dart" show hiddenTool, unknownTool;
import "agent_tool.dart";
import "artifact_tool.dart";
import "ask_tool.dart";
import "bash_tool.dart";
import "directory_tools.dart";
import "file_tools.dart";
import "image_tool.dart";
import "memory_tools.dart";
import "participants_tool.dart";
import "plan_tools.dart";
import "show_card_tool.dart";
import "skill_tool.dart";
import "delegation_tools.dart";
import "todo_tool.dart";
import "tool_scopes.dart";
import "weather_tool.dart";
import "websearch_tool.dart";

/// Every tool there is, built over [offer].
List<AgentTool> agentTools(ToolOffer offer) =>
    _tools(offer, toolScopesOf(offer));

/// The tools shown from the start, then those of [scopes]. The order is the
/// order the model is handed them and the order the prompt names them in — and
/// so part of the prefix the warm-up caches, which is why there is one list.
/// The scopes are last, so opening one leaves the tools before it where they
/// were.
List<AgentTool> _tools(ToolOffer offer, Iterable<ToolScope> scopes) => [
  ReadTool(offer),
  WriteTool(offer),
  EditTool(offer),
  BashTool(offer),
  ReadOnlyBashTool(offer),
  AskTool(offer),
  TaskTool(offer),
  SendMessageTool(offer),
  StartSessionTool(offer),
  StopTool(offer),
  WebSearchTool(offer),
  WebFetchTool(offer),
  WeatherTool(offer),
  SkillTool(offer),
  SkillSearchTool(offer),
  ShowCardTool(offer),
  ListParticipantsTool(offer),
  EndTurnTool(offer),
  ArtifactTool(offer),
  PlanAddTool(offer),
  PlanNextTool(offer),
  PlanDoneTool(offer),
  PresentPlanTool(offer),
  TodoTool(offer),
  MemorySaveTool(offer),
  MemorySearchTool(offer),
  MemoryUpdateTool(offer),
  MemoryDeleteTool(offer),
  AddDirectoryTool(offer),
  WritableDirectoriesTool(offer),
  ImageGenerationTool(offer),
  AttachmentSaveTool(offer),
  ...connectorTools(offer, skill: null),
  for (final scope in scopes) ...scope.tools(offer),
];

/// The tools [offer] holds: what the model is handed, what the prompt
/// names, and the only ones a call reaches. The agent picks among the ones
/// it may be granted; where it picked two of one name, the first wins.
List<AgentTool> offeredTools(ToolOffer offer) {
  final open = toolScopesOf(offer).where((scope) => scope.isOpen(offer));
  final names = <String>{};
  return [
    for (final tool in _tools(offer, open))
      if (tool.handed && names.add(tool.name)) tool,
  ];
}

/// Why a call to [name], which [offer] does not hand, was not run: the skill
/// to load where that would open it, since an earlier turn may have had it, and
/// that there is no such tool otherwise.
String notHanded(String name, ToolOffer offer) {
  final skills = SkillTool(offer);
  final scope = toolScopesOf(offer).firstWhereOrNull(
    (scope) =>
        scope.opened(offer).any((tool) => tool.name == name) &&
        skills.reaches(scope),
  );
  return scope == null
      ? unknownTool(name, offeredTools(offer).map((tool) => tool.name))
      : hiddenTool(name, scope.skill);
}

/// Resolves prose's `{{#tool}}` blocks for [offer], whose offered tools are
/// [tools]: what the system prompt and every definition are read through,
/// so prose names only the tools the turn is handed.
String Function(String) handedProse(ToolOffer offer, List<AgentTool> tools) {
  final known = {for (final tool in agentTools(offer)) tool.name};
  final handed = {for (final tool in tools) tool.name};
  return (text) => resolveBlocks(text, known: known, kept: handed);
}

/// [tools], offered under [offer], as the request carries them.
List<LlmTool> toolDefinitions(ToolOffer offer, List<AgentTool> tools) {
  final prose = handedProse(offer, tools);
  Object? resolve(Object? value) => switch (value) {
    Map() => <String, dynamic>{
      for (final MapEntry(:key, :value) in value.entries)
        key as String: key == "description" && value is String
            ? prose(value)
            : resolve(value),
    },
    List() => [for (final item in value) resolve(item)],
    _ => value,
  };
  return [
    for (final tool in tools)
      tool.appWorded
          ? LlmTool(
              name: tool.name,
              description: prose(tool.description),
              schema: resolve(tool.schema) as Map<String, dynamic>,
            )
          : LlmTool(
              name: tool.name,
              description: tool.description,
              schema: tool.schema,
            ),
  ];
}
