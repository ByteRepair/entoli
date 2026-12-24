import "package:markdown/markdown.dart" as md;

import "math_syntax.dart";

/// The grammar a reply is read with: GitHub's extensions with maths ahead of
/// them, so nothing inside a formula is read as markdown first. One instance
/// for the renderer and the copy alike.
final class ReplyMarkdown {
  const ReplyMarkdown();

  static const shared = ReplyMarkdown();

  static final md.ExtensionSet _extensions = md.ExtensionSet(
    [...mathBlockSyntaxes, ...md.ExtensionSet.gitHubFlavored.blockSyntaxes],
    [...mathInlineSyntaxes, ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes],
  );

  md.ExtensionSet get extensionSet => _extensions;

  /// Parsed with `encodeHtml: false`, the way flutter_markdown_plus has it;
  /// encoding on would rewrite quotes and ampersands as entities that were
  /// never drawn.
  List<md.Node> parse(String markdown) => md.Document(
    extensionSet: extensionSet,
    encodeHtml: false,
  ).parseLines(markdown.split("\n"));
}
