/// One copy: [plain] for a target that reads text, [html] — a whole document —
/// for one that keeps formatting. A paste takes whichever it reads.
class ClipboardContent {
  const ClipboardContent({required this.plain, this.html});

  final String plain;
  final String? html;
}
