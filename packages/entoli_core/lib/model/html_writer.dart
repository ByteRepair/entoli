import "dart:convert";

/// Builds the HTML clipboard half. Escaping, attributes and inline styles live
/// here so every writer emits the same HTML and escaping cannot drift.
final class HtmlWriter {
  final _out = StringBuffer();

  static const _tagStyles = {
    "pre":
        "font-family: Consolas, Menlo, 'Courier New', monospace; "
        "background: #f6f8fa; padding: 8px; white-space: pre-wrap",
    "code":
        "font-family: Consolas, Menlo, 'Courier New', monospace; "
        "background: #f6f8fa",
    "table": "border-collapse: collapse",
    "th": "border: 1px solid #d0d7de; padding: 4px 8px",
    "td": "border: 1px solid #d0d7de; padding: 4px 8px",
    "blockquote":
        "border-left: 3px solid #d0d7de; margin-left: 0; padding-left: 12px",
  };

  static String escape(String text) =>
      const HtmlEscape(HtmlEscapeMode.element).convert(text);

  static String escapeAttribute(String text) =>
      const HtmlEscape(HtmlEscapeMode.attribute).convert(text);

  /// Opens [tag] with its inline style (the tag's own, then [style]) and
  /// [attributes]; a `style` attribute is folded into the inline style.
  void openTag(
    String tag, {
    Map<String, String> attributes = const {},
    String? style,
  }) {
    _out.write("<$tag");
    for (final MapEntry(:key, :value) in attributes.entries) {
      if (key == "style") continue;
      _out.write(' $key="${escapeAttribute(value)}"');
    }
    final own = _tagStyles[tag];
    final attribute = attributes["style"];
    if (own != null || style != null || attribute != null) {
      final inline = [?own, ?style, ?attribute].join("; ");
      _out.write(' style="${escapeAttribute(inline)}"');
    }
    _out.write(">");
  }

  void closeTag(String tag) => _out.write("</$tag>");

  /// [text] escaped, with its line breaks as `<br>` where [breaks] is set.
  void text(String text, {bool breaks = false}) {
    final escaped = escape(text);
    _out.write(breaks ? escaped.replaceAll("\n", "<br>") : escaped);
  }

  void raw(String html) => _out.write(html);

  @override
  String toString() => _out.toString();
}
