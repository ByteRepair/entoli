import "../../app/settings/scope.dart";
import "../mcp/mcp_servers_section.dart";
import "settings_category.dart";
import "settings_part_page.dart";

/// Settings > MCP servers: the servers every project's chats reach, which a
/// project's own page adds to and switches off for itself.
class McpSettings extends SettingsCategoryPage {
  const McpSettings({super.key});

  @override
  SettingsCategory get category => SettingsCategory.mcp;

  @override
  List<SettingsSection> get sections => const [
    SettingsSection("mcp.servers", McpServersSection(at: AppAddress())),
  ];
}
