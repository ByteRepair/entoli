/// The mark a provider wears in the UI. A name rather than a picture: the
/// provider classes are in the core's `agent/` layer, which reaches no Flutter,
/// and the artwork is `ProviderLogoMark`'s.
enum ProviderLogo {
  claude,
  codex,
  copilot,
  antigravity,
  grok,
  t3code,
  anthropic,
  openai,
  openrouter,
  groq,
  google,
  mistral,
  zai,
  ollama,
  lmStudio,
  onDevice,

  /// An endpoint typed in by hand, which is nobody's mark in particular: what
  /// a provider naming no mark gets, drawn as a cloud.
  generic,
}
