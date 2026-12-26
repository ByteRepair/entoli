// The frontmatter a skill or agent file carries, parsed. Its own file so the
// build-time generators can read it before build_runner, where the generated
// parts do not exist yet. Strict YAML first, with the regex subset kept as the
// fallback for legacy content already shipped that is not valid YAML.
import "dart:convert";

import "package:yaml/yaml.dart";

/// One file's frontmatter and body: the top-level scalars (an agent's `tools`
/// list comma-joined into one), the nested `metadata:` and `cards:` maps, and
/// the text after the closing fence.
class Frontmatter {
  const Frontmatter({
    this.scalars = const {},
    this.metadata = const {},
    this.cards = const {},
    this.body = "",
  });

  final Map<String, String> scalars;

  /// The `metadata:` map, the spec's extension point and where Entoli's own
  /// per-client keys live.
  final Map<String, String> metadata;

  /// `metadata:`'s `cards:` map: a skill's card name to the JSON its page
  /// previews it with.
  final Map<String, String> cards;

  final String body;

  String? get name => scalars["name"];

  String? get description => scalars["description"];

  /// The keys whose value is a list, read as one comma-joined scalar; a list
  /// under any other key stays dropped.
  static const listKeys = {"tools"};

  factory Frontmatter.parse(String source) {
    final text = source.replaceAll("\r\n", "\n");
    final split = _splitBlock(text);
    if (split == null) return Frontmatter(body: text.trim());
    final (block, body) = split;

    // Strict YAML first; then a tab-indent prepass, tabs being legal YAML
    // content but not indentation; then the legacy regex parser.
    final yamlParsed = _fromYaml(block, body);
    if (yamlParsed != null) return yamlParsed;
    if (block.contains("\t")) {
      final tabbed = _fromYaml(block.replaceAll(_tabIndent, "  "), body);
      if (tabbed != null) return tabbed;
    }
    return _fromScalars(body: body, block: block);
  }

  /// Splits normalized [text] at the fences: (block, body); null where there is
  /// no block, which the caller reads as all body.
  static (String, String)? _splitBlock(String text) {
    final firstLineEnd = text.indexOf("\n");
    if (firstLineEnd < 0) {
      return _fence.hasMatch(text) ? null : null;
    }
    final opener = text.substring(0, firstLineEnd);
    if (!_fence.hasMatch(opener)) return null;
    // The empty block's closer rides the opener's newline ("---\n---"), so it
    // is checked first.
    if (text.startsWith("---", firstLineEnd + 1)) {
      return ("", _afterFence(text, firstLineEnd + 3));
    }
    final close = text.indexOf("\n---", firstLineEnd + 1);
    if (close < 0) return null;
    return (
      text.substring(firstLineEnd + 1, close),
      _afterFence(text, close + 3),
    );
  }

  static String _afterFence(String text, int fenceStart) {
    final lineEnd = text.indexOf("\n", fenceStart);
    return lineEnd < 0 ? "" : text.substring(lineEnd + 1).trim();
  }

  static final RegExp _fence = RegExp(r"^---[ \t]*$");
  static final RegExp _tabIndent = RegExp(r"^\t+", multiLine: true);

  /// A scalar node's value as a reader would see it: quotes resolved, booleans
  /// and numbers at their YAML spelling.
  static String _scalarString(YamlNode node) => node.value?.toString() ?? "";

  static Frontmatter? _fromYaml(String block, String body) {
    final Object? document;
    try {
      document = loadYamlNode(block);
    } on YamlException {
      return null;
    }
    if (document is! YamlMap) return null;

    final scalars = <String, String>{};
    final metadata = <String, String>{};
    final cards = <String, String>{};
    document.nodes.forEach((keyNode, valueNode) {
      final key = keyNode.value;
      if (key is! String) return;
      final value = valueNode.value;
      if (key == "metadata") {
        if (valueNode is! YamlMap) return;
        valueNode.nodes.forEach((k, v) {
          if (k.value == "cards" && v is YamlMap) {
            v.nodes.forEach((name, data) {
              if (name.value is String && data is YamlScalar) {
                cards[name.value as String] = _scalarString(data);
              }
            });
            return;
          }
          // A list value is stringified ("[a, b]") rather than dropped, as the
          // legacy parser did; a nested map stays dropped.
          if (k.value is String && v.value is! YamlMap) {
            metadata[k.value as String] = _scalarString(v);
          }
        });
        return;
      }
      if (valueNode is YamlList) {
        if (listKeys.contains(key) &&
            valueNode.nodes.every((n) => n is YamlScalar)) {
          scalars[key] = valueNode.nodes.map(_scalarString).join(", ");
        }
        return;
      }
      if (value == null || value is YamlMap) return;
      scalars[key] = _scalarString(valueNode);
    });
    return Frontmatter(
      scalars: scalars,
      metadata: metadata,
      cards: cards,
      body: body,
    );
  }

  /// The legacy regex parse of a block the strict path refused.
  static Frontmatter _fromScalars({
    required String body,
    required String block,
  }) {
    final scalars = <String, String>{};
    final metadata = <String, String>{};
    final cards = <String, String>{};
    var inMetadata = false;
    int? metadataIndent;
    var inCards = false;
    int? cardsIndent;
    for (final line in block.split("\n")) {
      final match = _scalar.firstMatch(line);
      if (match == null) {
        // An indented line belongs to the block the last empty-value key
        // opened; entries sit at the first entry's indentation, a deeper line
        // being a nested value it drops.
        final nested = _indentedScalar.firstMatch(line);
        if (inMetadata && nested != null) {
          final indent = line.length - line.trimLeft().length;
          metadataIndent ??= indent;
          final key = nested.group(1)!;
          final value = nested.group(2)!.trim();
          if (indent == metadataIndent) {
            inCards = key == "cards" && value.isEmpty;
            cardsIndent = null;
            if (value.isNotEmpty) metadata[key] = _unquote(value);
          } else if (inCards && indent > metadataIndent) {
            cardsIndent ??= indent;
            if (indent == cardsIndent && value.isNotEmpty) {
              cards[key] = _unquote(value);
            }
          }
        }
        continue;
      }
      final key = match.group(1)!;
      final value = match.group(2)!;
      if (value.isEmpty) {
        // An empty value opens a nested block; only `metadata:` is read out
        // of one.
        inMetadata = key == "metadata";
        continue;
      }
      inMetadata = false;
      inCards = false;
      if (key == "metadata") continue;
      final scalar = _unquote(value.trim());
      // A flow list the strict parse refused, as the strict path joins it.
      scalars[key] =
          listKeys.contains(key) &&
              scalar.startsWith("[") &&
              scalar.endsWith("]")
          ? scalar.substring(1, scalar.length - 1).trim()
          : scalar;
    }
    return Frontmatter(
      scalars: scalars,
      metadata: metadata,
      cards: cards,
      body: body,
    );
  }

  static final RegExp _scalar = RegExp(r"^([A-Za-z0-9_.-]+):[ \t]*(.*)$");

  /// An indented scalar under a block opener, one entry of the `metadata:` map.
  static final RegExp _indentedScalar = RegExp(
    r"^[ \t]+([A-Za-z0-9_.-]+):[ \t]*(.*)$",
  );

  static String _unquote(String value) {
    if (value.length < 2) return value;
    final first = value[0];
    if ((first == '"' || first == "'") && value.endsWith(first)) {
      // A double-quoted scalar escapes like JSON, so a JSON object written as
      // a string reads back unescaped.
      if (first == '"' && value.contains(r"\")) {
        try {
          final decoded = jsonDecode(value);
          if (decoded is String) return decoded;
        } on FormatException {
          // Not JSON escapes: fall back to stripping the quotes.
        }
      }
      return value.substring(1, value.length - 1);
    }
    return value;
  }
}
