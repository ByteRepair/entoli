/// How the user reads and types in the document editor. Theirs rather than a
/// file's, so every file opens the same way.
class EditorPreferences {
  const EditorPreferences({
    this.wrap = true,
    this.textScale = 1,
    this.autocorrect = false,
  });

  factory EditorPreferences.fromJson(Map<String, Object?> json) {
    const fallback = EditorPreferences();
    return EditorPreferences(
      wrap: switch (json["wrap"]) {
        final bool wrap => wrap,
        _ => fallback.wrap,
      },
      textScale: switch (json["textScale"]) {
        final num scale => _clamped(scale.toDouble()),
        _ => fallback.textScale,
      },
      autocorrect: switch (json["autocorrect"]) {
        final bool autocorrect => autocorrect,
        _ => fallback.autocorrect,
      },
    );
  }

  static const minScale = 0.6;
  static const maxScale = 2.4;

  /// Whether a line too long for the page continues on the next.
  final bool wrap;

  final double textScale;

  /// Whether a phone's keyboard corrects what is typed. Off suits code.
  final bool autocorrect;

  EditorPreferences copyWith({
    bool? wrap,
    double? textScale,
    bool? autocorrect,
  }) => EditorPreferences(
    wrap: wrap ?? this.wrap,
    textScale: textScale == null ? this.textScale : _clamped(textScale),
    autocorrect: autocorrect ?? this.autocorrect,
  );

  static double _clamped(double scale) => scale.clamp(minScale, maxScale);

  Map<String, Object?> toJson() => {
    "wrap": wrap,
    "textScale": textScale,
    "autocorrect": autocorrect,
  };

  @override
  bool operator ==(Object other) =>
      other is EditorPreferences &&
      other.wrap == wrap &&
      other.textScale == textScale &&
      other.autocorrect == autocorrect;

  @override
  int get hashCode => Object.hash(wrap, textScale, autocorrect);
}
