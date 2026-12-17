import "../integrations/catalog.dart";
import "../integrations/integration.dart";
import "agent_tool.dart";
import "browser_tools.dart";
import "customization_tools.dart";
import "skill_create_tool.dart";
import "trigger_tool.dart";

/// Every scope there is, in the order the model is handed their tools.
final toolScopes = <ToolScope>[
  const SkillAuthoringScope(),
  const TriggerScope(),
  const CustomizationScope(),
  const BrowserScope(),
  for (final skill in {for (final kind in integrationKinds) ?kind.skill})
    IntegrationScope(skill),
];

/// The skills that would open nothing for [offer]'s turn.
Set<String> emptyScopes(ToolOffer offer) => {
  for (final scope in toolScopes)
    if (scope.opened(offer).isEmpty) scope.skill,
};
