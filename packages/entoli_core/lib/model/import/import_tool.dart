import "../provider_logo.dart";

/// A tool Entoli can import chats and settings from. The order is the order
/// the pickers list them: T3Code last, since its threads may be sessions it
/// imported from Claude or Codex.
enum ImportTool {
  claude,
  codex,
  t3code,
  antigravity;

  /// What its own users call it, so not translated.
  String get label => switch (this) {
    claude => "Claude",
    codex => "Codex",
    t3code => "T3Code",
    antigravity => "Antigravity",
  };

  /// The mark the card shows beside the name.
  ProviderLogo get logo => switch (this) {
    claude => ProviderLogo.claude,
    codex => ProviderLogo.codex,
    t3code => ProviderLogo.t3code,
    antigravity => ProviderLogo.antigravity,
  };
}
