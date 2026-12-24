import "dart:convert";
import "dart:typed_data";

import "package:markdown/markdown.dart" as md;

import "html_writer.dart";
import "math_syntax.dart";
import "reply_markdown.dart";

/// A formula as it pastes: a picture, at the size it is drawn.
typedef PastedFormula = ({Uint8List png, double width, double height});

/// A formula as HTML: its [picture], or its TeX where it could not be drawn.
String formulaHtml(String written, PastedFormula? picture) => picture == null
    ? HtmlWriter.escape(written)
    : '<img src="data:image/png;base64,${base64Encode(picture.png)}" '
          'alt="${HtmlWriter.escapeAttribute(written)}" '
          'width="${picture.width.round()}" height="${picture.height.round()}" '
          'style="vertical-align: middle">';

/// A message's markdown as HTML, the rich half of the copy button beside
/// [ReplyPlainText]; not `markdownToHtml`, which passes the model's HTML
/// through, so every text node is escaped here. Styles are inline, and a
/// formula is [formula]'s picture of its TeX or the escaped TeX itself.
final class ReplyHtml {
  const ReplyHtml({this.markdown = ReplyMarkdown.shared, this.formula});

  final ReplyMarkdown markdown;

  /// What a formula pastes as; null escapes its TeX.
  final String Function(String written)? formula;

  String of(String source) {
    final writer = HtmlWriter();
    final visitor = _ReplyHtmlVisitor(writer, formula ?? HtmlWriter.escape);
    for (final node in markdown.parse(source)) {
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
