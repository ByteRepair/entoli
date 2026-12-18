import "../../model/l10n/translation.dart";

/// What a [Connector] is, whether or not it is reachable now: the id an
/// agent's `tools:` list grants it by, how it is named to the user, and the
/// skill whose loading shows the model its tools.
abstract interface class ConnectorKind {
  String get id;
  Phrase get label;
  Phrase get description;

  /// Null where its tools are shown from the start.
  String? get skill;

  /// Whether a tool list that [grants] ids grants this kind.
  bool grantedBy(bool Function(String id) grants);
}

/// Whether a connector can be reached: the system's permission for an
/// integration, a sign-in for an MCP server.
enum ConnectorAccess {
  granted,

  /// Never asked, or asked and dismissed: switching it on asks, with the
  /// system's prompt or the server's sign-in.
  notAsked,

  /// Refused in a way only the system's settings can undo.
  denied,

  /// Given only in the system's settings, which no prompt asks for: macOS's
  /// Full Disk Access, Android's notification access.
  inSettings,

  /// Out of the user's hands: parental controls or device management.
  restricted,

  /// Its settings are not filled in, under the pencil beside its switch.
  unset,
}
