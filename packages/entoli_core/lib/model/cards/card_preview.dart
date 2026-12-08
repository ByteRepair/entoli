import "dart:convert";

import "../models.dart" show ToolCard;
import "layout.dart";
import "skill_card.dart";

/// One of a skill's cards as its page shows it: drawn with the JSON object
/// the SKILL.md's `metadata.cards` map gives under its name, or with
/// placeholder text in every field where it gives none. A dynamic card still
/// moves, in memory.
final class CardPreview {
  CardPreview._(
    this.name,
    this.card,
    this.data, {
    this.sample = false,
    this.problem,
  });

  /// Every card in [cards], by name, with its data from [given], the
  /// frontmatter's `metadata.cards` map.
  static List<CardPreview> of(
    Map<String, SkillCard> cards,
    Map<String, String> given,
  ) => [
    for (final MapEntry(key: name, value: card) in cards.entries)
      CardPreview._from(name, card, given[name]),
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
          : "metadata.cards.$name is not a JSON object",
    );
  }

  final String name;
  final SkillCard card;
  final Map<String, dynamic> data;

  /// Why the frontmatter's data was not used, where it was given and was not.
  final String? problem;

  /// Whether [data] is placeholder text rather than the skill's own.
  final bool sample;

  /// As a tool result would carry it, to be drawn the same way; one object,
  /// so a rebuild finds its parse cached, the page holding the preview.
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
