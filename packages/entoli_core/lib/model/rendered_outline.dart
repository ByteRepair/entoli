import "package:markdown/markdown.dart" as md;

import "math_syntax.dart";
import "reply_markdown.dart";

/// What kind of block a rendered paragraph is, read back from the markdown,
/// since the selection's copy has only the text on screen.
enum BlockKind { paragraph, heading, listItem, code, cell, headerCell }

class RenderedBlock {
  const RenderedBlock(
    this.kind, {
    this.level = 0,
    this.ordered = false,
    this.number = 1,
    this.quoted = false,
  });

  final BlockKind kind;

  final int level;

  final bool ordered;
  final int number;

  final bool quoted;
}

/// A message's blocks and links by the text each renders as, whitespace
/// collapsed, since that is all a rendered paragraph shares with the markdown;
/// two with the same words answer as the first.
class RenderedOutline {
  RenderedOutline.of(String markdown) {
    for (final node in const ReplyMarkdown().parse(markdown)) {
      _walk(node, quoted: false);
    }
  }

  final _blocks = <String, RenderedBlock>{};
  final _links = <String, String>{};

  RenderedBlock? blockOf(String text) => _blocks[_key(text)];

  /// What [node] reads as once drawn, a formula reading as nothing: a soft
  /// line break is the space the markdown renderer puts there, a hard break a
  /// newline, and code keeps its lines as written.
  static String drawn(md.Node node) => _drawn(node, code: false);

  static String _drawn(md.Node node, {required bool code}) {
    if (node is md.Element) {
      if (mathTags.contains(node.tag)) return "";
      if (node.tag == "br") return "\n";
      final lines = code || node.tag == "pre";
      return (node.children ?? const <md.Node>[])
          .map((child) => _drawn(child, code: lines))
          .join();
    }
    final text = node.textContent;
    return code ? text : text.replaceAll(_softBreak, " ");
  }

  /// What `flutter_markdown_plus` collapses a soft line break to.
  static final _softBreak = RegExp(r" ?\n *");

  /// The target of the link whose words include [text]: a link with bold
  /// inside it renders as more than one span.
  String? hrefOf(String text) {
    final key = _key(text);
    if (key.isEmpty) return null;
    return _links[key] ??
        _links.entries
            .where((link) => link.key.contains(key))
            .firstOrNull
            ?.value;
  }

  static String _key(String text) =>
      text.replaceAll(RegExp(r"\s+"), " ").trim();

  void _add(md.Node node, RenderedBlock block) =>
      _blocks.putIfAbsent(_key(drawn(node)), () => block);

  void _walk(md.Node node, {required bool quoted, RenderedBlock? item}) {
    if (node is! md.Element) return;
    switch (node.tag) {
      case "h1" || "h2" || "h3" || "h4" || "h5" || "h6":
        _add(
          node,
          RenderedBlock(
            BlockKind.heading,
            level: int.parse(node.tag.substring(1)),
            quoted: quoted,
          ),
        );
      case "p":
        _add(node, item ?? RenderedBlock(BlockKind.paragraph, quoted: quoted));
      case "pre":
        _add(node, RenderedBlock(BlockKind.code, quoted: quoted));
        return;
      case "th":
        _add(node, RenderedBlock(BlockKind.headerCell, quoted: quoted));
      case "td":
        _add(node, RenderedBlock(BlockKind.cell, quoted: quoted));
      case "a":
        if (node.attributes["href"] case final href?) {
          _links.putIfAbsent(_key(drawn(node)), () => href);
        }
      case "blockquote":
        for (final child in node.children ?? const <md.Node>[]) {
          _walk(child, quoted: true);
        }
        return;
      case "ul" || "ol":
        final ordered = node.tag == "ol";
        var number = int.tryParse(node.attributes["start"] ?? "") ?? 1;
        for (final li in node.children ?? const <md.Node>[]) {
          if (li is! md.Element) continue;
          final block = RenderedBlock(
            BlockKind.listItem,
            ordered: ordered,
            number: number++,
            quoted: quoted,
          );
          // A tight item's words are its own children; a loose one's are its
          // paragraphs, which the `p` case files with this item's kind.
          final inline = [
            for (final child in li.children ?? const <md.Node>[])
              if (child is md.Text ||
                  (child is md.Element && !_blockTags.contains(child.tag)))
                child,
          ];
          if (inline.isNotEmpty) {
            _blocks.putIfAbsent(_key(inline.map(drawn).join()), () => block);
          }
          for (final child in li.children ?? const <md.Node>[]) {
            _walk(child, quoted: quoted, item: block);
          }
        }
        return;
    }
    for (final child in node.children ?? const <md.Node>[]) {
      _walk(child, quoted: quoted, item: node.tag == "p" ? null : item);
    }
  }

  static const _blockTags = {
    "p",
    "ul",
    "ol",
    "pre",
    "blockquote",
    "table",
    "hr",
    "h1",
    "h2",
    "h3",
    "h4",
    "h5",
    "h6",
  };
}
