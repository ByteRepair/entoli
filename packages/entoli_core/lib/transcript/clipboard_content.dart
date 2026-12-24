/// One copy: [plain] for a target that reads text, [html] — a whole document —
/// for one that keeps formatting. A paste takes whichever it reads.
class ClipboardContent {
  const ClipboardContent({required this.plain, this.html});

  final String plain;
  final String? html;
}

/// [fragment] as the document a clipboard's HTML entry holds; the charset is
/// stated and the fragment markers are what Windows' `HTML Format` header
/// counts its offsets to.
String htmlClipboardDocument(String fragment) =>
    '<html><head><meta charset="utf-8"></head><body>'
    "<!--StartFragment-->$fragment<!--EndFragment--></body></html>";
