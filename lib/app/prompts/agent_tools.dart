import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/agent/integrations/catalog.dart";
import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";
import "package:entoli_core/agent/tools/registry.dart";

/// What an agent may be granted, listed whatever this device can run: the
/// file means the same on every device it reaches.
final grantableAgentTools = [
  for (final tool in agentTools(const ToolOffer()))
    if (tool.group != null) tool,
];

/// The tools an agent is granted as they are being picked. Two tools of one
/// name are one tool worded two ways (`bash` and its read-only form), so at
/// most one of them is on.
class AgentToolPicks {
  AgentToolPicks(AgentDefinition agent)
    : _listed = agent.tools != null,
      initial = agent.tools ?? defaults,
      _on = {...agent.tools ?? defaults};

  /// The ids on by default: every integration among them, since switching
  /// one on for the device is the consent.
  static Set<String> get defaults => {
    for (final tool in grantableAgentTools)
      if (tool.onByDefault) tool.id,
    ..._integrations,
  };

  static final _integrations = {for (final kind in integrationKinds) kind.id};

  static final _known = {
    for (final tool in grantableAgentTools) tool.id,
    ..._integrations,
  };

  final bool _listed;

  /// What the agent was granted to begin with. Ids this build does not know
  /// stay, so a save keeps what a newer build's list named.
  final Set<String> initial;
  final Set<String> _on;

  bool isOn(AgentTool tool) => _on.contains(tool.id);

  bool get changed => _on.length != initial.length || !_on.containsAll(initial);

  void set(AgentTool tool, bool on) {
    if (on) {
      _on.removeAll([
        for (final other in grantableAgentTools)
          if (other.name == tool.name) other.id,
      ]);
      _on.add(tool.id);
    } else {
      _on.remove(tool.id);
    }
  }

  /// An integration is granted by its id, all its tools at once; a
  /// sub-integration only with every integration above it.
  bool grants(IntegrationKind kind) =>
      kind.lineage.every((k) => _on.contains(k.id));

  void grant(IntegrationKind kind, bool on) =>
      on ? _on.add(kind.id) : _on.remove(kind.id);

  /// On is every name in [group] on in one of its forms.
  bool groupOn(ToolGroup group) {
    final tools = _of(group);
    return tools.every(
      (tool) => tools.any(
        (other) => other.name == tool.name && _on.contains(other.id),
      ),
    );
  }

  /// Switching a group on picks each name's first form.
  void setGroup(ToolGroup group, bool on) {
    final tools = _of(group);
    _on.removeAll(tools.map((tool) => tool.id));
    if (!on) return;
    final names = <String>{};
    for (final tool in tools) {
      if (names.add(tool.name)) _on.add(tool.id);
    }
  }

  static List<AgentTool> _of(ToolGroup group) => [
    for (final tool in grantableAgentTools)
      if (tool.group == group) tool,
  ];

  /// What the file's list becomes. An agent left at the defaults writes no
  /// list, so a default added later reaches it.
  Set<String>? get written => !_listed && !changed
      ? null
      : {
          for (final tool in grantableAgentTools)
            if (_on.contains(tool.id)) tool.id,
          ..._integrations.intersection(_on),
          ..._on.difference(_known),
        };
}
