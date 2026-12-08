import "dart:convert";

import "../models.dart" show ToolCard;
import "layout.dart";
import "skill_card.dart";

/// One of a skill's cards as its page shows it: drawn with the data the
/// SKILL.md's `metadata:` gives it under `card-<name>`, a JSON object, or
/// with placeholder text in every field where it gives none. A dynamic card
/// still moves, in memory.
final class CardPreview {
  CardPreview._(
    this.name,
    this.card,
    this.data, {
    this.sample = false,
    this.problem,
  });

  /// Every card in [cards], by name, with its data from [metadata].
  static List<CardPreview> of(
    Map<String, SkillCard> cards,
    Map<String, String> metadata,
  ) => [
    for (final MapEntry(key: name, value: card) in cards.entries)
      CardPreview._from(name, card, metadata[metadataKey(name)]),
  ]..sort((a, b) => a.name.compareTo(b.name));

  factory CardPreview._from(String name, SkillCard card, String? given) {
    if (given != null) {
      try {
        if (jsonDecode(given) case final Map<String, dynamic> data) {
          return CardPreview._(name, card, data);
        }
      } on FormatException {
        // Said below, beside the placeholders drawn instead.
      }
    }
    return CardPreview._(
      name,
      card,
      _sampleOf(card.layout),
      sample: true,
      problem: given == null
          ? null
          : "${metadataKey(name)} in metadata is not a JSON object",
    );
  }

  /// The `metadata:` key a skill gives [card]'s preview data under.
  static String metadataKey(String card) => "card-$card";

  final String name;
  final SkillCard card;
  final Map<String, dynamic> data;

  /// Why the metadata's data was not used, where it was given and was not.
  final String? problem;

  /// Whether [data] is placeholder text rather than the skill's own.
  final bool sample;

  /// As a tool result would carry it, to be drawn the same way; one object,
  /// so a rebuild finds its parse cached.
  late final toolCard = ToolCard(
    kind: "preview.$name",
    data: data,
    layout: card.layout,
    script: card.script,
  );

  static Map<String, dynamic> _sampleOf(String layout) {
    try {
      return CardLayout.parse(layout).sampleData();
    } on LayoutError {
      // A layout that does not parse draws nothing, whatever it is given.
      return const {};
    }
  }
}
