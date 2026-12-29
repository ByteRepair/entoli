import "dart:math";

/// What a chat may put in one request: the window it is held to, the model's
/// own window, and the share of the first auto-compact replaces the
/// conversation at. See "Total Context is a ceiling, not only a guess" in
/// `compaction.md`.
final class ContextBudget {
  const ContextBudget({required this.window, this.modelWindow, this.compactAt});

  /// The model's window, held to Total Context; see `AppSettings.contextWindow`.
  final int window;

  /// The model's own window where the catalog names it, null where it does
  /// not. Only this one the provider refuses a request over: Total Context is
  /// a ceiling the app sets itself, and no request is too big for a provider
  /// because of it.
  final int? modelWindow;

  /// Where the conversation is compacted, null when auto-compact is off.
  final int? compactAt;

  /// The most the conversation itself may reach: the threshold where there is
  /// one, the whole window where it does not.
  int get limit => compactAt ?? window;

  /// Whether [tokens] of conversation, with [reserve] tokens of reply left for
  /// the model, reach the auto-compact threshold or leave the model no room
  /// for the reply; false where auto-compact is off, the request then going
  /// out whatever it holds.
  /// The model's window matters as well as the threshold: a request under it
  /// can still be refused for `input + max_tokens > window`, and that window
  /// is the provider's rather than Total Context, which is only the app's own
  /// ceiling. A reply ceiling past half the window fits beside no conversation
  /// at all, so what is asked then is only that the conversation stay under
  /// the other half.
  bool crosses(int tokens, {required int reserve}) {
    final at = compactAt;
    if (at == null) return false;
    if (tokens >= at) return true;
    // A count the catalog gives as nothing or less is no window to measure
    // against, so Total Context stands in as it does for an unknown model.
    final fits = max(window, modelWindow ?? 0);
    final half = fits ~/ 2;
    final ceiling = reserve > half ? half : reserve;
    return tokens + ceiling >= fits;
  }
}
