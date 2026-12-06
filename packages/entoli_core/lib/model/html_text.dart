import "package:html/parser.dart" show parse;

/// [html]'s readable text: scripts, styles and page chrome dropped, each
/// line trimmed, blank lines and runs of spaces collapsed.
String htmlToText(String html) {
  final doc = parse(html);
  for (final tag in const [
    "script",
    "style",
    "nav",
    "header",
    "footer",
    "noscript",
  ]) {
    doc.querySelectorAll(tag).forEach((e) => e.remove());
  }
  return (doc.body?.text ?? "")
      .split("\n")
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .join("\n")
      .replaceAll(RegExp(r"[ \t]+"), " ");
}
