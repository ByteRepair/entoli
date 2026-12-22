import "models.dart";

/// A passage the user is answering. It travels as a markdown blockquote, so its
/// handle is an ordinary `@mention` and routes the answer to them.
class Quote {
  const Quote(this.text, {this.handle});

  /// [message] answered under its author's handle, quoting [passage] or all of
  /// it.
  Quote.of(Message message, {String? passage})
    : this(passage ?? message.plainText, handle: message.author);

  final String text;

  /// `@name` with the sigil on; null where the passage is the user's own.
  final String? handle;

  /// The blockquote this sends as, the handle a paragraph of its own.
  String get markdown =>
      blockquoted([if (handle != null) "${handle!}\n", text.trim()].join("\n"));

  /// The quote [block] spells, or null where it is not one; the inverse of
  /// [markdown].
  static Quote? tryParse(String block) {
    final lines = block.split("\n");
    if (lines.isEmpty || !lines.every((l) => l.startsWith(">"))) return null;
    final body = [
      for (final line in lines)
        line.startsWith("> ") ? line.substring(2) : line.substring(1),
    ];
    final handle =
        body.length > 2 && _handle.hasMatch(body.first) && body[1].isEmpty
        ? body.first
        : null;
    final text = body.skip(handle == null ? 0 : 2).join("\n").trim();
    return text.isEmpty ? null : Quote(text, handle: handle);
  }

  static final _handle = RegExp(r"^@[\w.-]+$");

  @override
  bool operator ==(Object other) =>
      other is Quote && other.text == text && other.handle == handle;

  @override
  int get hashCode => Object.hash(text, handle);
}

/// [text] as a markdown blockquote, every line `> ` and a blank one a bare `>`;
/// the one rule for both a reply's quote and a copied quote.
String blockquoted(String text) =>
    text.split("\n").map((line) => line.isEmpty ? ">" : "> $line").join("\n");
