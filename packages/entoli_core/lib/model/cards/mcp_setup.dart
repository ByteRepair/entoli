import "../models.dart" show ToolCard;
import "card_data.dart";

/// What an MCP server the agent added still needs of the user: the values
/// of its secrets, by name, and a sign-in where it asks for one. Names only:
/// the values go from the card to the secret store of the device the chat
/// runs on, and are never in the log.
class McpSetup extends CardData {
  const McpSetup({
    required this.server,
    required this.name,
    this.fields = const [],
    this.url,
    this.clientId,
    this.signIn = false,
  }) : super(kindName, schema);

  static const kindName = "entoli.mcpSetup";

  static const schema = 1;

  /// The server's id, which its secrets are kept under.
  final String server;
  final String name;

  /// The names of the headers or variables to fill in.
  final List<String> fields;

  /// A remote server's address, which a sign-in from another device starts
  /// from.
  final Uri? url;

  /// A client the user registered with the server's sign-in themselves.
  final String? clientId;

  /// Whether the server asked for a sign-in when it was added.
  final bool signIn;

  @override
  Map<String, Object?> toJson() => {
    "server": server,
    "name": name,
    if (fields.isNotEmpty) "fields": fields,
    if (url != null) "url": "$url",
    "client_id": ?clientId,
    if (signIn) "sign_in": true,
  };

  static McpSetup? from(ToolCard card) => readCard(
    card,
    kindName,
    schema,
    (json) => McpSetup(
      server: json["server"] as String,
      name: json["name"] as String,
      fields: [...?(json["fields"] as List?)?.cast<String>()],
      url: switch (json["url"]) {
        final String url => Uri.parse(url),
        _ => null,
      },
      clientId: json["client_id"] as String?,
      signIn: json["sign_in"] == true,
    ),
  );
}

/// What a setup card can do, as its chat stands.
sealed class McpSetupState {
  const McpSetupState();
}

/// The chat runs here: what its server still needs.
class McpSetupHere extends McpSetupState {
  const McpSetupHere({required this.unset, required this.signIn});

  final List<String> unset;
  final bool signIn;

  bool get done => unset.isEmpty && !signIn;
}

/// The chat runs on a paired device that answers: what is typed goes there.
class McpSetupThere extends McpSetupState {
  const McpSetupThere();
}

/// Nothing can be set up from here: the chat's device is away, or this is
/// a shared copy of the chat.
class McpSetupAway extends McpSetupState {
  const McpSetupAway();
}

/// The server was removed since.
class McpSetupGone extends McpSetupState {
  const McpSetupGone();
}

/// Why a setup card's save or sign-in did not go through, which the card
/// words.
enum McpSetupFailure { notKept, gone }

class McpSetupError implements Exception {
  const McpSetupError(this.failure);

  final McpSetupFailure failure;
}
