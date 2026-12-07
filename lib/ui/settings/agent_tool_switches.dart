import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/agent/integrations/catalog.dart";
import "package:entoli_core/agent/tools/agent_tool.dart";

import "../../app/prompts/agent_tools.dart";
import "../../app/settings/integrations.dart";
import "../widgets/section_header.dart";
import "../widgets/unfolding_switch_tile.dart";

/// An agent's Tools and Integrations sections. [picks] is changed in place as
/// the switches flip, the way a field changes its controller; not [editable]
/// draws every switch disabled with its value.
class AgentToolSwitches extends ConsumerStatefulWidget {
  const AgentToolSwitches({
    super.key,
    required this.picks,
    this.editable = true,
  });

  final AgentToolPicks picks;
  final bool editable;

  @override
  ConsumerState<AgentToolSwitches> createState() => _AgentToolSwitchesState();
}

class _AgentToolSwitchesState extends ConsumerState<AgentToolSwitches> {
  AgentToolPicks get _picks => widget.picks;

  ValueChanged<bool>? _when(void Function(bool on) change) =>
      widget.editable ? (on) => setState(() => change(on)) : null;

  Widget? _group(ToolGroup group) {
    final tools = [
      for (final tool in grantableAgentTools)
        if (tool.group == group) tool,
    ];
    if (tools.isEmpty) return null;
    return UnfoldingSwitchTile(
      title: group.label,
      value: _picks.groupOn(group),
      onChanged: _when((on) => _picks.setGroup(group, on)),
      children: [
        for (final tool in tools)
          SwitchListTile(
            dense: true,
            contentPadding: const EdgeInsets.only(left: 16),
            title: Text(tool.id),
            subtitle: Text(
              tool.description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            value: _picks.isOn(tool),
            onChanged: _when((on) => _picks.set(tool, on)),
          ),
      ],
    );
  }

  /// One switch per integration this build knows, whichever this device
  /// runs: the agent's file reaches the user's other devices too. A
  /// sub-integration sits indented under its parent and is granted only
  /// with it.
  List<Widget> _integrations() {
    final here = {
      for (final state
          in ref.watch(integrationStatesProvider).value ?? const [])
        if (state.live) state.integration.kind.id,
    };
    return [
      for (final kind in integrationKinds)
        SwitchListTile(
          contentPadding: EdgeInsetsDirectional.only(
            start: 32.0 * (kind.lineage.length - 1),
          ),
          title: Text(kind.label),
          subtitle: Text(
            here.contains(kind.id)
                ? kind.description
                : "${kind.description} Not switched on on this device.",
          ),
          value: _picks.grants(kind),
          onChanged: kind.parent == null || _picks.grants(kind.parent!)
              ? _when((on) => _picks.grant(kind, on))
              : null,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SectionHeader(
        "Tools",
        description:
            "What this agent can use when it runs as a sub-agent or a "
            "team member. A tool this device cannot run stays off "
            "whatever is set here.",
        padding: EdgeInsets.only(top: 16),
      ),
      for (final group in ToolGroup.values) ?_group(group),
      const SectionHeader(
        "Integrations",
        description:
            "What of the device this agent may reach. An integration "
            "reaches nothing on a device where it is not switched on "
            "under Settings > Integrations.",
        padding: EdgeInsets.only(top: 16),
      ),
      ..._integrations(),
    ],
  );
}
