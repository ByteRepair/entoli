/// What a chat may put in one request: the window its model reads, and the
/// share of it auto-compact replaces the conversation at. See "Total Context is
/// a ceiling, not only a guess" in `compaction.md`.
final class ContextBudget {
  const ContextBudget({required this.window, this.compactAt});

  /// The model's window, held to Total Context; see `AppSettings.contextWindow`.
  final int window;

  /// Where the conversation is compacted, null when auto-compact is off.
  final int? compactAt;

  /// The most the conversation itself may reach: the threshold where there is
  /// one, the whole window where it does not.
  int get limit => compactAt ?? window;

  /// Whether [tokens] of conversation, with [reserve] tokens of reply left for
  /// the model, reach the auto-compact threshold or the whole window; false
  /// where auto-compact is off, the request then going out whatever it holds.
  /// The window matters as well as the threshold: a request under it can still
  /// be refused for `input + max_tokens > window`. A reply ceiling past half
  /// the window fits beside no conversation at all, so what is asked then is
  /// only that the conversation stay under the other half.
  bool crosses(int tokens, {required int reserve}) {
    final at = compactAt;
    if (at == null) return false;
    if (tokens >= at) return true;
    final ceiling = reserve > window ~/ 2 ? window ~/ 2 : reserve;
    return tokens + ceiling >= window;
  }
}
