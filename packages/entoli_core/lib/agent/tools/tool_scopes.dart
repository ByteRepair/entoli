import "agent_tool.dart";
import "browser_tools.dart";
import "customization_tools.dart";
import "skill_create_tool.dart";
import "trigger_tool.dart";

/// Every scope there is, in the order the model is handed their tools.
const toolScopes = <ToolScope>[
  SkillAuthoringScope(),
  TriggerScope(),
  CustomizationScope(),
  BrowserScope(),
];

/// The skills that would open nothing for [offer]'s turn.
Set<String> emptyScopes(ToolOffer offer) => {
  for (final scope in toolScopes)
    if (!scope.opensAny(offer)) scope.skill,
};
