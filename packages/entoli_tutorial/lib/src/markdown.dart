import "package:entoli_core/view/chat/widgets/markdown_link.dart"
    show openMarkdownLink;
import "package:entoli_core/view/chat/widgets/markdown_text.dart"
    show MarkdownText;
import "package:flutter/widgets.dart";

/// Markdown in a guide window, drawn the way a reply sets it.
class TutorialMarkdown extends StatelessWidget {
  const TutorialMarkdown(this.data, {super.key});

  final String data;

  @override
  Widget build(BuildContext context) =>
      MarkdownText(data, onTapLink: (href) => openMarkdownLink(context, href));
}
