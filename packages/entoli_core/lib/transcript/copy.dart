import "dart:convert";
import "dart:typed_data";

import "clipboard_content.dart";
import "../model/html_writer.dart" show HtmlWriter;
import "../model/reply_html.dart" show ReplyHtml;
import "../model/reply_markdown.dart";
import "../model/reply_plain_text.dart";

/// A formula as it pastes: a picture, at the size it is drawn.
typedef PastedFormula = ({Uint8List png, double width, double height});

/// A formula as HTML: its [picture], or its TeX where it could not be drawn.
String formulaHtml(String written, PastedFormula? picture) {
  if (picture == null) return HtmlWriter.escape(written);
  final writer = HtmlWriter()
    ..openTag(
      "img",
      attributes: {
        "src": "data:image/png;base64,${base64Encode(picture.png)}",
        "alt": written,
        "width": "${picture.width.round()}",
        "height": "${picture.height.round()}",
      },
      style: "vertical-align: middle",
    );
  return writer.toString();
}

/// What Copy puts on the clipboard for a reply's [markdown], each formula
/// pasting as [pictures] has it by its TeX as written, or as that TeX where
/// there is none.
ClipboardContent replyClipboard(
  String markdown,
  Map<String, PastedFormula> pictures,
) {
  final nodes = const ReplyMarkdown().parse(markdown);
  return ClipboardContent(
    plain: const ReplyPlainText().ofNodes(nodes),
    html: htmlClipboardDocument(
      ReplyHtml(
        formula: (written) => formulaHtml(written, pictures[written]),
      ).ofNodes(nodes),
    ),
  );
}
