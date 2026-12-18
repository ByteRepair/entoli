import "package:entoli_core/agent/mcp/mcp_connection.dart";
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/project.dart" show projectName;
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/drawer_route.dart";
import "package:entoli_core/view/widgets/page_bar.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";

import "../../app/settings/mcp_servers.dart";
import "../../app/settings/scope.dart";
import "../../core/l10n/translation.dart";
import "../settings/scope_of.dart";
import "../widgets/add_button_row.dart";
import "../widgets/section_header.dart";
import "mcp_server_page.dart";

/// The MCP servers of one level: the app's on Settings > MCP, or a
/// project's own on its page, where the app's follow with a switch each for
/// the project alone.
class McpServersSection extends ConsumerWidget {
  const McpServersSection({super.key, required this.at});

  final ScopeAddress at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    // Watched for the rebuild: the lists read the same keys.
    final scope = scopeOf(ref, at)..own(SettingKeys.mcpServers);
    if (at is ProjectAddress) {
      scope.own(SettingKeys.mcpServersOff);
      scopeOf(ref, const AppAddress()).own(SettingKeys.mcpServers);
    }
    final lists = ref.read(mcpServerListsProvider);
    final own = lists.own(at);
    final inherited = lists.inherited(at);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionHeader(
          tr.catalog.mcpServers,
          description: at is ProjectAddress
              ? tr.mcp.projectServers
              : tr.mcp.whatServersDo,
        ),
        for (final server in own)
          _ServerTile(
            server: server,
            on: server.enabled,
            onOpen: () => openMcpServer(context, at, server),
            onSwitch: (on) => lists.setEnabled(at, server, on),
          ),
        AddButtonRow(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.add),
            label: Text(tr.mcp.addServer),
            onPressed: () => openMcpServer(context, at, null),
          ),
        ),
        if (at case final ProjectAddress project when inherited.isNotEmpty) ...[
          SectionHeader(
            tr.mcp.fromSettings,
            description: tr.mcp.fromSettingsDescription,
          ),
          for (final row in inherited)
            _ServerTile(
              server: row.server,
              on: row.on,
              onSwitch: row.server.enabled
                  ? (on) => lists.setInheritedOn(project, row.server, on)
                  : null,
            ),
        ],
      ],
    );
  }
}

/// One server: what it is and where its connection stands, the pencil that
/// opens its page, and its switch.
class _ServerTile extends ConsumerWidget {
  const _ServerTile({
    required this.server,
    required this.on,
    required this.onSwitch,
    this.onOpen,
  });

  final McpServerConfig server;
  final bool on;
  final Future<void> Function(bool on)? onSwitch;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tr = context.tr;
    final status = on ? ref.watch(mcpStatusProvider(server)).value : null;
    final where = switch (server) {
      RemoteMcpServer(:final url) => url.host,
      LocalMcpServer(:final command) => command,
    };
    final onSwitch = this.onSwitch;
    final onOpen = this.onOpen;
    return ListTile(
      leading: Icon(switch (server) {
        RemoteMcpServer() => Icons.cloud_outlined,
        LocalMcpServer() => Icons.terminal,
      }),
      title: Text(server.name),
      subtitle: Text(
        [
          ?server.note,
          where,
          if (status != null) mcpStatusWords(tr, status),
        ].join(" · "),
      ),
      onTap: onOpen,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onOpen != null)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: server.name,
              onPressed: onOpen,
            ),
          Switch(
            value: on,
            onChanged: onSwitch == null
                ? null
                : (on) => guarded(context, () => onSwitch(on)),
          ),
        ],
      ),
    );
  }
}

/// [status] in a few words, for a server's row and its page.
String mcpStatusWords(Translations tr, McpStatus status) => switch (status) {
  McpIdle() => tr.mcp.notConnected,
  McpConnecting() => tr.mcp.connecting,
  McpConnected(:final discovery) => switch (discovery.server?.title ??
      discovery.server?.name) {
    final String name when name.isNotEmpty => tr.mcp.connectedTo(server: name),
    _ => tr.mcp.connected,
  },
  McpNeedsSignIn() => tr.mcp.needsSignIn,
  McpFailed(:final message) => tr.mcp.failed(reason: message),
};

/// A project's own MCP servers, as a page its settings open.
class ProjectMcpPage extends StatelessWidget {
  const ProjectMcpPage({super.key, required this.at});

  final ProjectAddress at;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PageBar(
      title: context.tr.catalog.mcpServers,
      subtitle: projectName(context.tr, at.project),
    ),
    body: SafeArea(
      child: ListView(children: [McpServersSection(at: at)]),
    ),
  );
}

Future<void> openProjectMcp(BuildContext context, ProjectAddress at) =>
    openDrawer(context, (_) => ProjectMcpPage(at: at));
