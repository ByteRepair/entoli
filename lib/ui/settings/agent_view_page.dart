import "package:flutter/material.dart";
import "package:entoli_core/model/agent_definition.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/view/widgets/agent_picture.dart";
import "package:entoli_core/view/widgets/page_bar.dart";

import "../../app/prompts/agent_tools.dart";
import "agent_tool_switches.dart";

/// An agent the list cannot edit — bundled, inherited or a built-in
/// project's — shown as it resolves: the tools a turn would offer it.
class AgentViewPage extends StatefulWidget {
  const AgentViewPage({
    super.key,
    required this.agent,
    this.project,
    this.origin,
  });

  final PromptDocument agent;
  final String? project;

  /// Where it comes from, as its row's badge says it.
  final String? origin;

  @override
  State<AgentViewPage> createState() => _AgentViewPageState();
}

class _AgentViewPageState extends State<AgentViewPage> {
  // Held across rebuilds: the switches below are drawn from it.
  late final _picks = AgentToolPicks(AgentDefinition.of(widget.agent));

  @override
  Widget build(BuildContext context) {
    final agent = widget.agent;
    final small = Theme.of(context).textTheme.bodySmall;
    return Scaffold(
      appBar: PageBar(title: agent.name, subtitle: widget.origin),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          children: [
            Row(
              children: [
                AgentPicture(
                  name: agent.name,
                  project: widget.project,
                  size: 64,
                  animate: true,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(switch (agent.description) {
                    final words? when words.isNotEmpty => words,
                    _ => "No description.",
                  }, style: small),
                ),
              ],
            ),
            AgentToolSwitches(picks: _picks, editable: false),
          ],
        ),
      ),
    );
  }
}
