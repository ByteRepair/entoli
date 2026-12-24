import "package:markdown/markdown.dart" as md;

import "reply_markdown.dart";

/// A message's markdown as plain words, as the copy button's plain half takes
/// it: inline styles fall away, links by their words, blocks as lines, a
/// formula as its TeX delimiters and all.
final class ReplyPlainText {
  const ReplyPlainText();

  String of(String source) => ofNodes(const ReplyMarkdown().parse(source));

  String ofNodes(Iterable<md.Node> nodes) {
    final buffer = StringBuffer();
    final visitor = _PlainTextVisitor(buffer);
    for (final node in nodes) {
      node.accept(visitor);
    }
    return buffer.toString().trimRight();
  }
}

class _PlainTextVisitor implements md.NodeVisitor {
  _PlainTextVisitor(this.buffer);

  final StringBuffer buffer;

  /// A paragraph or heading ends a line, so the next one starts below it.
  bool _needsBreak = false;

  void _break() {
    if (buffer.isEmpty) return;
    if (_needsBreak) buffer.write("\n");
    _needsBreak = false;
  }

  @override
  bool visitElementBefore(md.Element element) {
    switch (element.tag) {
      case "h1" || "h2" || "h3" || "h4" || "h5" || "h6" || "p" || "li":
        _break();
    }
    // The children carry the content, so there is nothing to stand in for.
    return true;
  }

  @override
  void visitText(md.Text text) {
    _break();
    buffer.write(text.text);
  }

  @override
  void visitElementAfter(md.Element element) {
    switch (element.tag) {
      case "h1" || "h2" || "h3" || "h4" || "h5" || "h6" || "p" || "li":
        _needsBreak = true;
    }
  }
}
