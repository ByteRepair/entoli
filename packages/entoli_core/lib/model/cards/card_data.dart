import "../models.dart" show ToolCard;

/// A card's data as Dart: what a tool builds its result's card from, and
/// what a renderer reads back out of one. One class per kind, each owning
/// its JSON both ways, so the tool and the drawing cannot disagree on it.
/// Each kind reads itself back with a static `from(ToolCard)` over
/// [readCard].
abstract class CardData {
  const CardData(this.kind, this.version);

  /// Namespaced by who ships it: `entoli.*` for the app's own.
  final String kind;

  /// Raised when a change to the JSON would break an older reader.
  final int version;

  Map<String, Object?> toJson();

  ToolCard get card => ToolCard(kind: kind, version: version, data: toJson());
}

/// [card] read by [read], where it is [kind] at no newer a [version] than
/// the reader knows. Null for another kind, a newer version, or JSON that is
/// not the shape [read] expects, which makes the card fall back to the
/// call's label: the log is written by other builds and read years later.
T? readCard<T>(
  ToolCard card,
  String kind,
  int version,
  T Function(Map<String, dynamic> json) read,
) {
  if (card.kind != kind || card.version > version) return null;
  try {
    return read(card.data);
  } on TypeError {
    return null;
  } on ArgumentError {
    // An enum name this build does not have.
    return null;
  } on FormatException {
    return null;
  }
}
