import "clipboard_content.dart";
import "../model/html_writer.dart" show HtmlWriter;
import "../model/reply_html.dart" show PastedFormula, ReplyHtml, formulaHtml;
import "../model/reply_plain_text.dart";

/// What Copy puts on the clipboard for a reply's [markdown], each formula
/// pasting as [pictures] has it by its TeX as written, or as that TeX where
/// there is none.
ClipboardContent replyClipboard(
  String markdown,
  Map<String, PastedFormula> pictures,
) => ClipboardContent(
  plain: const ReplyPlainText().of(markdown),
  html: HtmlWriter.document(
    ReplyHtml(
      formula: (written) => formulaHtml(written, pictures[written]),
    ).of(markdown),
  ),
);
