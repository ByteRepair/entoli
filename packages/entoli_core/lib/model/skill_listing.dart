/// How much of a skill the system prompt carries. `skill_search` answers with
/// the whole description whichever it is.
enum SkillListing {
  full("full"),

  /// The name and the description's first sentence.
  short("short"),
  nameOnly("name-only"),

  /// Not listed: found by searching.
  hidden("hidden");

  const SkillListing(this.key);

  /// What `metadata.listing` calls it.
  final String key;

  /// A skill the app does not ship gets this whatever its file says, so an
  /// installed one cannot claim more of every prompt.
  static const installed = short;

  /// The one a bundled skill's `metadata.listing` names, [full] by default.
  static SkillListing bundled(String? key) =>
      values.firstWhere((listing) => listing.key == key, orElse: () => full);

  /// The prompt's line for a skill, or null where it has none.
  String? line(String name, String description) => switch (this) {
    full => "- $name: $description",
    short => "- $name: ${_firstSentence(description)}",
    nameOnly => "- $name",
    hidden => null,
  };

  /// A stop before a lowercase letter is an abbreviation's, as in "e.g. this".
  static final _sentenceEnd = RegExp(r"[.!?](?=\s+\P{Ll})", unicode: true);

  static String _firstSentence(String text) {
    final end = _sentenceEnd.firstMatch(text)?.end;
    return end == null ? text : text.substring(0, end);
  }
}
