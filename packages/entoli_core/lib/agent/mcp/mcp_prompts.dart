import "../../model/mcp_server_config.dart" show isMcpServerName;
import "../../model/models.dart" show McpPromptPart;
import "../../model/server_prompts.dart";
import "mcp_servers.dart";
import "protocol/mcp_session.dart";

/// `/server:prompt` and what follows it.
/// What the user types to send [prompt] of [server].
String mcpPromptCommand(String server, String prompt) => "/$server:$prompt";

final _sent = RegExp(r"^/([a-z][a-z0-9-]*):(\S+)(?:\s+([\s\S]*))?$");

/// The user's `/server:prompt`s, fetched from the server it names among the
/// servers [servers] reaches from the project the message is sent in.
class McpServerPrompts implements ServerPrompts {
  const McpServerPrompts(this.servers);

  final McpServers servers;

  @override
  Future<McpPromptPart?> sentBy(String text, {String? project}) async {
    final match = _sent.firstMatch(text.trim());
    if (match == null) return null;
    final [name!, prompt!, typed] = match.groups([1, 2, 3]);
    if (!isMcpServerName(name)) return null;
    final server = servers
        .reachableFrom(project)
        .where((server) => server.name == name)
        .firstOrNull;
    // Not a server here, so the words are the user's own: a path, say.
    if (server == null) return null;
    try {
      final result = await servers.connectionTo(server).use((session) async {
        final offered = await session.prompts();
        final info = offered.where((p) => p.name == prompt).firstOrNull;
        if (info == null) throw UnsentPrompt("$name has no prompt $prompt.");
        return session.prompt(prompt, mcpPromptArguments(info, typed ?? ""));
      });
      return McpPromptPart(server: name, prompt: prompt, text: result.asText);
    } on McpException catch (e) {
      throw UnsentPrompt("$name could not give $prompt: ${e.message}");
    }
  }
}

/// What the user typed after `/server:prompt`, bound to [prompt]'s arguments
/// in the order it declares them, a word each, the last taking the rest.
/// One left out goes unsent, for the server to refuse where it needed it.
Map<String, String> mcpPromptArguments(McpPromptInfo prompt, String typed) {
  final names = [for (final argument in prompt.arguments) argument.name];
  final words = typed.trim().split(RegExp(r"\s+"))
    ..removeWhere((word) => word.isEmpty);
  if (names.isEmpty || words.isEmpty) return const {};
  final last = names.length - 1;
  return {
    for (var i = 0; i < names.length && i < words.length; i++)
      names[i]: i == last ? words.sublist(i).join(" ") : words[i],
  };
}
