import "../../model/prompt_library.dart" show PromptDocument;
import "../tools/agent_tool.dart";
import "../tools/turn.dart";

import "connector_kind.dart";

export "connector_kind.dart";
export "tool_answer.dart";
export "tool_args.dart";

/// Something beyond the app's own tools that the user switches on for the
/// agent to reach: an integration of the device, or an MCP server. Each adds
/// its tools to a turn behind its kind's skill, and each is granted to an
/// agent by its kind's id.
abstract class Connector implements ToolSource {
  ConnectorKind get kind;

  /// Where the agent editor lists its switch.
  ToolGroup get group;

  /// Whether all it holds is the user's own or the device's, as their
  /// location is. What is not reaches the model marked untrusted.
  bool get trusted => false;

  /// What its tools' failures start with.
  String get errorSource => kind.label.english;

  Future<ConnectorAccess> access();

  /// Asks where asking still can, and answers what came of it.
  Future<ConnectorAccess> requestAccess();

  /// Whether a turn under [caps] may have it.
  bool offeredUnder(AgentCapabilities caps);

  /// Readies its tools as the skill that shows them is loaded, answering
  /// what the model should hear of it, or null for nothing.
  Future<String?> prepare(Turn turn) async => null;

  /// Whether loading its skill may give [offer]'s turn a tool: one it has
  /// is handed, or what it has is not known until it is readied.
  bool mayOpen(ToolOffer offer) => tools(offer).any((tool) => tool.handed);

  /// The skill that shows its tools, where it brings one of its own rather
  /// than one the app ships: built in memory, never written to disk.
  PromptDocument? get skillDocument => null;
}

/// The tools of the turn's connectors whose kinds name [skill], which for
/// null are those shown from the start.
List<AgentTool> connectorTools(ToolOffer offer, {required String? skill}) => [
  for (final connector in offer.connectors.cast<Connector>())
    if (connector.kind.skill == skill) ...connector.tools(offer),
];

/// The tools that [skill] opens: those of every connector whose kind names it.
class ConnectorScope extends ToolScope {
  const ConnectorScope(this.skill);

  @override
  final String skill;

  @override
  List<AgentTool> tools(ToolOffer offer) => connectorTools(offer, skill: skill);

  @override
  bool isEmpty(ToolOffer offer) => !offer.connectors.cast<Connector>().any(
    (connector) => connector.kind.skill == skill && connector.mayOpen(offer),
  );

  @override
  Future<String?> prepare(Turn turn, ToolOffer offer) async {
    final notes = [
      for (final connector in offer.connectors.cast<Connector>())
        if (connector.kind.skill == skill) ?await connector.prepare(turn),
    ];
    return notes.isEmpty ? null : notes.join("\n\n");
  }
}
