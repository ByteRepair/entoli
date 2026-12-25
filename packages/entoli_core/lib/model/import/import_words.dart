/// The first non-empty line of [text] with markdown markers trimmed off, for a
/// chat's title and a skill's description alike.
String firstLineOf(String text) => text
    .split("\n")
    .map((line) => line.replaceAll(RegExp(r"^[#>*\-\s]+"), "").trim())
    .firstWhere((line) => line.isNotEmpty, orElse: () => "");
