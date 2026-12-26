import "../connectors/connector.dart";
import "../integrations/catalog.dart";
import "agent_tool.dart";
import "browser_tools.dart";
import "customization_tools.dart";
import "mcp_customization_tools.dart";
import "media_tool.dart";
import "pdf_tool.dart";
import "skill_create_tool.dart";
import "trigger_tool.dart";

/// The scopes every build has, in the order the model is handed their tools:
/// the app's own, then each integration's, from the catalog rather than the
/// device so a skill naming one is known for what it opens.
final toolScopes = <ToolScope>[
  const SkillAuthoringScope(),
  const TriggerScope(),
  const CustomizationScope(),
  const McpCustomizationScope(),
  const BrowserScope(),
  const DocumentsScope(),
  const MediaScope(),
  for (final skill in {for (final kind in integrationKinds) ?kind.skill})
    ConnectorScope(skill),
];

/// The scopes a turn under [offer] may open: [toolScopes], then one for each
/// of its connectors whose skill none of those names, an MCP server's.
List<ToolScope> toolScopesOf(ToolOffer offer) {
  final known = {for (final scope in toolScopes) scope.skill};
  return [
    ...toolScopes,
    for (final skill in {
      for (final connector in offer.connectors.cast<Connector>())
        ?connector.kind.skill,
    })
      if (!known.contains(skill)) ConnectorScope(skill),
  ];
}

Set<String> emptyScopes(ToolOffer offer) => {
  for (final scope in toolScopesOf(offer))
    if (scope.isEmpty(offer)) scope.skill,
};
