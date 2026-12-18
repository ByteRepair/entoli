import "models.dart" show McpPromptPart;

/// The prompts MCP servers offer the user as `/server:prompt`, fetched where
/// a message is composed, since a server's prompt is the server's to make
/// and may want arguments: the app binds it over its servers, and a front
/// end with none binds [NoServerPrompts].
abstract interface class ServerPrompts {
  /// The prompt [text] sends in [project], or null where it names none of a
  /// server's. Throws [UnsentPrompt] where it names one that could not be
  /// had.
  Future<McpPromptPart?> sentBy(String text, {String? project});
}

/// No server to fetch a prompt from: every `/` is the library's.
class NoServerPrompts implements ServerPrompts {
  const NoServerPrompts();

  @override
  Future<McpPromptPart?> sentBy(String text, {String? project}) async => null;
}

/// A `/server:prompt` whose server did not give it, said to the user rather
/// than sent as the words they typed.
class UnsentPrompt implements Exception {
  const UnsentPrompt(this.message);

  final String message;

  @override
  String toString() => message;
}
