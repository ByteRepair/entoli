import "package:entoli_core/agent/mcp/mcp_prompts.dart" show mcpPromptCommand;
import "package:entoli_core/view/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/mcp_servers.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart" show mcpServersProvider;
import "../widgets/section_header.dart";

/// The prompts [project]'s MCP servers offer, beside its skills and as
/// read-only as the servers make them: one goes only with its server.
class McpPromptsSection extends ConsumerWidget {
  const McpPromptsSection({super.key, required this.project});

  final String? project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final servers = ref.read(mcpServersProvider).reachableFrom(project);
    final prompts = [
      for (final server in servers)
        for (final prompt
            in ref.watch(mcpPromptsProvider(server)).value ?? const [])
          (
            name: mcpPromptCommand(server.name, prompt.name),
            about: prompt.description ?? prompt.title ?? "",
          ),
    ];
    if (prompts.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          tr.mcp.fromServers,
          description: tr.mcp.fromServersDescription,
        ),
        for (final prompt in prompts)
          ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: Text(prompt.name),
            subtitle: prompt.about.isEmpty
                ? null
                : Text(
                    prompt.about,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
          ),
      ],
    );
  }
}
