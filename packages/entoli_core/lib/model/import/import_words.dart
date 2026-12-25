/// The first non-empty line of [text] with markdown markers trimmed off, for a
/// chat's title and a skill's description alike.
String firstLineOf(String text) => text
    .split("\n")
    .map((line) => line.replaceAll(RegExp(r"^[#>*\-\s]+"), "").trim())
    .firstWhere((line) => line.isNotEmpty, orElse: () => "");

/// [firstLineOf] cut to [max] characters, for a chat's title.
String titleOfText(String text, {int max = 80}) {
  final line = firstLineOf(text);
  return line.length > max ? line.substring(0, max) : line;
}

/// [raw] as a slug: lowercase letters and digits, runs of anything else one
/// dash, no dash at either end, at most [max] characters. What skill, agent
/// and MCP server names are made of.
String slugOf(String raw, {int max = 64}) {
  var slug = raw
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r"[^a-z0-9]+"), "-")
      .replaceAll(RegExp(r"^-+|-+$"), "");
  if (slug.length > max) {
    slug = slug.substring(0, max).replaceAll(RegExp(r"-+$"), "");
  }
  return slug;
}
