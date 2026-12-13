import "../integrations/integration_enable_tool.dart";
import "../llm/llm_client.dart";
import "../templates.dart" show whereHanded;
import "agent_tool.dart";
import "artifact_tool.dart";
import "ask_tool.dart";
import "bash_tool.dart";
import "browser_tools.dart";
import "customization_tools.dart";
import "directory_tools.dart";
import "file_tools.dart";
import "image_tool.dart";
import "memory_tools.dart";
import "participants_tool.dart";
import "plan_tools.dart";
import "skill_create_tool.dart";
import "show_card_tool.dart";
import "skill_tool.dart";
import "delegation_tools.dart";
import "todo_tool.dart";
import "trigger_tool.dart";
import "weather_tool.dart";
import "websearch_tool.dart";

/// Every tool there is, built over [offer]. The order is the order the model
/// is handed them and the order the prompt names them in — and so part of
/// the prefix the warm-up caches, which is why there is one list.
List<AgentTool> agentTools(ToolOffer offer) => [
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
  ShowCardTool(offer),
  ListParticipantsTool(offer),
  EndTurnTool(offer),
  ArtifactTool(offer),
  PlanAddTool(offer),
  PlanNextTool(offer),
  PlanDoneTool(offer),
  PresentPlanTool(offer),
  TodoTool(offer),
  CreateSkillTool(offer),
  TriggerSetTool(offer),
  TriggerRemoveTool(offer),
  TriggerListTool(offer),
  SetProfileTool(offer),
  SetToneTool(offer),
  IntegrationEnableTool(offer),
  MemorySaveTool(offer),
  MemorySearchTool(offer),
  MemoryUpdateTool(offer),
  MemoryDeleteTool(offer),
  AddDirectoryTool(offer),
  WritableDirectoriesTool(offer),
  ImageGenerationTool(offer),
  BrowserGotoTool(offer),
  BrowserSearchTool(offer),
  BrowserClickTool(offer),
  BrowserTypeTool(offer),
  BrowserPressTool(offer),
  BrowserDragTool(offer),
  BrowserScrollTool(offer),
  BrowserBackTool(offer),
  BrowserPageTextTool(offer),
  BrowserScreenshotTool(offer),
  BrowserCredentialsPromptTool(offer),
  BrowserCredentialsHideTool(offer),
  BrowserUploadTool(offer),
  AttachmentSaveTool(offer),
  for (final integration in offer.integrations) ...integration.tools(offer),
];

/// The tools [offer] holds: what the model is handed, what the prompt
/// names, and the only ones a call reaches. The agent picks among the ones
/// it may be granted; where it picked two of one name, the first wins.
List<AgentTool> offeredTools(ToolOffer offer) {
  final names = <String>{};
  return [
    for (final tool in agentTools(offer))
      if (tool.handed && names.add(tool.name)) tool,
  ];
}

/// Resolves prose's `{{#tool}}` blocks for [offer], whose offered tools are
/// [tools]: what the system prompt and every definition are read through,
/// so prose names only the tools the turn is handed.
String Function(String) handedProse(ToolOffer offer, List<AgentTool> tools) {
  final known = {for (final tool in agentTools(offer)) tool.name};
  final handed = {for (final tool in tools) tool.name};
  return (text) => whereHanded(text, known: known, handed: handed);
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
      LlmTool(
        name: tool.name,
        description: prose(tool.description),
        schema: resolve(tool.schema) as Map<String, dynamic>,
      ),
  ];
}
