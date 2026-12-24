import "package:markdown/markdown.dart" as md;

import "html_writer.dart";
import "math_syntax.dart";
import "reply_markdown.dart";

/// A message's markdown as HTML, the rich half of the copy button beside
/// `ReplyPlainText`; not `markdownToHtml`, which passes the model's HTML
/// through, so every text node is escaped here. Styles are inline, and a
/// formula is [formula]'s picture of its TeX or the escaped TeX itself.
final class ReplyHtml {
  const ReplyHtml({this.formula});

  /// What a formula pastes as; null escapes its TeX.
  final String Function(String written)? formula;

  String of(String source) => ofNodes(const ReplyMarkdown().parse(source));

  String ofNodes(Iterable<md.Node> nodes) {
    final writer = HtmlWriter();
    final visitor = _ReplyHtmlVisitor(writer, formula ?? HtmlWriter.escape);
    for (final node in nodes) {
      node.accept(visitor);
    }
    return writer.toString();
  }
}

class _ReplyHtmlVisitor implements md.NodeVisitor {
  _ReplyHtmlVisitor(this.writer, this.formula);

  final HtmlWriter writer;
  final String Function(String written) formula;

  @override
  bool visitElementBefore(md.Element element) {
    if (mathTags.contains(element.tag)) {
      writer.raw(formula(element.textContent));
      return false;
    }
    writer.openTag(element.tag, attributes: element.attributes);
    // A void element has no children and no end tag.
    return element.children != null;
  }

  @override
  void visitText(md.Text text) => writer.text(text.text);

  @override
  void visitElementAfter(md.Element element) => writer.closeTag(element.tag);
}
