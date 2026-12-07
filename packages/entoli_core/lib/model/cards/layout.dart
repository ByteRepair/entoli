import "package:xml/xml.dart";

import "template.dart";

export "template.dart";

/// The tool a skill's card is shown through.
const showCardToolName = "show_card";

/// A card a skill ships, parsed from its `ui/<name>.xml`: a tree of the
/// elements `docs/cards/elements.md` lists, with `{field}` bindings into the
/// data the card is shown with. Parsing is strict, so a mistake is found
/// when the skill loads rather than when a card draws wrong.
class CardLayout {
  CardLayout._(this.root);

  final LayoutCard root;

  /// [xml] parsed, or a [LayoutError] saying everything wrong with it.
  factory CardLayout.parse(String xml) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(xml);
    } on XmlException catch (e) {
      throw LayoutError(["not well-formed XML: ${e.message}"]);
    }
    final reader = _Reader();
    final root = reader.root(document.rootElement);
    if (reader.problems.isNotEmpty) throw LayoutError(reader.problems);
    return CardLayout._(root!);
  }

  /// What is wrong with [xml], one problem per entry; empty where it parses.
  static List<String> problemsOf(String xml) {
    try {
      CardLayout.parse(xml);
      return const [];
    } on LayoutError catch (e) {
      return e.problems;
    }
  }

  /// The fields the layout reads at the top of its data that [data] does not
  /// have, so the model can be told before a card draws half empty. Fields
  /// read only under an `if` are allowed to be missing.
  List<String> missingFrom(Map<String, dynamic> data) {
    final needed = <String>{};
    void walk(LayoutElement element, Set<String> local) {
      if (element.when != null) return;
      for (final binding in element.bindings) {
        if (!local.contains(binding.path.first)) needed.add(binding.path.first);
      }
      final inner = element is LayoutList ? {...local, element.as} : local;
      for (final child in element.children) {
        walk(child, inner);
      }
    }

    walk(root, const {});
    return [
      for (final field in needed)
        if (!data.containsKey(field)) field,
    ];
  }
}

/// Why a layout was refused.
class LayoutError implements Exception {
  const LayoutError(this.problems);

  final List<String> problems;

  @override
  String toString() => problems.join("; ");
}

/// The icons a card may name, each drawn by the app.
enum CardIcon {
  sun,
  cloud,
  rain,
  snow,
  storm,
  fog,
  wind,
  calendar,
  clock,
  location,
  person,
  mail,
  link,
  search,
  star,
  check,
  warning,
  info,
}

enum TextRole { title, body, caption }

/// One element of a card. [when] is its `if`: drawn only where that field
/// holds something.
sealed class LayoutElement {
  const LayoutElement({this.when, this.children = const []});

  final Binding? when;
  final List<LayoutElement> children;

  /// The bindings in its own attributes and text, not its children's.
  List<Binding> get bindings => const [];
}

final class LayoutCard extends LayoutElement {
  const LayoutCard({required super.children});
}

final class LayoutRow extends LayoutElement {
  const LayoutRow({super.when, required super.children});
}

final class LayoutColumn extends LayoutElement {
  const LayoutColumn({super.when, required super.children});
}

final class LayoutText extends LayoutElement {
  const LayoutText(this.text, {this.role = TextRole.body, super.when});

  final Template text;
  final TextRole role;

  @override
  List<Binding> get bindings => text.bindings;
}

final class LayoutIcon extends LayoutElement {
  const LayoutIcon(this.name, {super.when});

  /// A [CardIcon]'s name once filled in; one the app does not have draws
  /// nothing.
  final Template name;

  @override
  List<Binding> get bindings => name.bindings;
}

final class LayoutRule extends LayoutElement {
  const LayoutRule({super.when});
}

final class LayoutProgress extends LayoutElement {
  const LayoutProgress(this.value, {super.when});

  /// From 0 to 1 once filled in.
  final Template value;

  @override
  List<Binding> get bindings => value.bindings;
}

final class LayoutLink extends LayoutElement {
  const LayoutLink(this.href, this.text, {super.when});

  final Template href;
  final Template text;

  @override
  List<Binding> get bindings => [...href.bindings, ...text.bindings];
}

/// Its children once per item of the list at [each], with the item named
/// [as] inside them.
final class LayoutList extends LayoutElement {
  const LayoutList(this.each, this.as, {super.when, required super.children});

  final Binding each;
  final String as;

  @override
  List<Binding> get bindings => [each];
}

/// Its first [after] children, and the rest behind "Show N more".
final class LayoutFold extends LayoutElement {
  const LayoutFold(this.after, {super.when, required super.children});

  final int after;
}

/// What an element may hold: nothing, words alone, or other elements.
enum _Content { nothing, words, elements }

/// The grammar of the elements: what each takes as attributes and holds.
/// The rest of `docs/cards/elements.md` is the meaning of each.
typedef _Shape = ({Set<String> attributes, _Content holds});

const Map<String, _Shape> _shapes = {
  "card": (attributes: {}, holds: _Content.elements),
  "row": (attributes: {"if"}, holds: _Content.elements),
  "column": (attributes: {"if"}, holds: _Content.elements),
  "text": (attributes: {"if", "style"}, holds: _Content.words),
  "icon": (attributes: {"if", "name"}, holds: _Content.nothing),
  "rule": (attributes: {"if"}, holds: _Content.nothing),
  "progress": (attributes: {"if", "value"}, holds: _Content.nothing),
  "link": (attributes: {"if", "href"}, holds: _Content.words),
  "list": (attributes: {"if", "each", "as"}, holds: _Content.elements),
  "fold": (attributes: {"if", "after"}, holds: _Content.elements),
};

/// Builds the tree against [_shapes] and the template grammar, collecting
/// every problem rather than stopping at the first, so a skill author sees
/// them all at once. Each problem says where it is, as the elements above it.
class _Reader {
  final problems = <String>[];

  /// The elements from the root down to the one being read.
  final _at = <String>[];

  void _problem(String problem) =>
      problems.add(_at.isEmpty ? problem : "$problem (in ${_at.join(" > ")})");

  LayoutCard? root(XmlElement element) {
    if (element.localName != "card") {
      _problem("the root element is <${element.localName}>, not <card>");
      return null;
    }
    return _within(element, () => LayoutCard(children: _children(element)));
  }

  /// [read] with [element] as where problems are, its attributes and
  /// content checked against its shape first.
  T _within<T>(XmlElement element, T Function() read) {
    _at.add(element.localName);
    try {
      final shape = _shapes[element.localName]!;
      _checkAttributes(element, shape.attributes);
      _checkContent(element, shape.holds);
      return read();
    } finally {
      _at.removeLast();
    }
  }

  void _checkAttributes(XmlElement element, Set<String> allowed) {
    for (final attribute in element.attributes) {
      if (!allowed.contains(attribute.localName)) {
        _problem("unknown attribute \"${attribute.localName}\"");
      }
    }
  }

  void _checkContent(XmlElement element, _Content holds) {
    final name = element.localName;
    final words = element.children.whereType<XmlText>().map((t) => t.value);
    final hasWords = words.any((w) => w.trim().isNotEmpty);
    final hasElements = element.childElements.isNotEmpty;
    switch (holds) {
      case _Content.nothing when hasWords || hasElements:
        _problem("<$name> holds nothing");
      case _Content.words when hasElements:
        _problem("<$name> holds words, not elements");
      case _Content.elements when hasWords:
        _problem(
          "words \"${words.join().trim()}\" in <$name>; put words in a <text>",
        );
      case _:
    }
  }

  List<LayoutElement> _children(XmlElement parent) => [
    for (final child in parent.childElements) ?_element(child),
  ];

  LayoutElement? _element(XmlElement element) {
    final name = element.localName;
    if (name == "card") {
      _problem("<card> is the root alone");
      return null;
    }
    if (!_shapes.containsKey(name)) {
      _problem("unknown element <$name>");
      return null;
    }
    return _within(element, () {
      final when = _field(element.getAttribute("if"));
      return switch (name) {
        "row" => LayoutRow(when: when, children: _children(element)),
        "column" => LayoutColumn(when: when, children: _children(element)),
        "text" => LayoutText(
          _template(_words(element)),
          role: _role(element),
          when: when,
        ),
        "icon" => LayoutIcon(_icon(element), when: when),
        "rule" => LayoutRule(when: when),
        "progress" => LayoutProgress(
          _template(_required(element, "value")),
          when: when,
        ),
        "link" => LayoutLink(
          _template(_required(element, "href")),
          _template(_words(element)),
          when: when,
        ),
        "list" => _list(element, when),
        "fold" => _fold(element, when),
        _ => throw StateError("<$name> has a shape but no reader"),
      };
    });
  }

  String _required(XmlElement element, String attribute) {
    final value = element.getAttribute(attribute);
    if (value == null) _problem("<${element.localName}> needs \"$attribute\"");
    return value ?? "";
  }

  /// A `<text>` or `<link>`'s words, their runs of space made one.
  String _words(XmlElement element) =>
      element.innerText.trim().replaceAll(RegExp(r"\s+"), " ");

  TextRole _role(XmlElement element) {
    final style = element.getAttribute("style");
    if (style == null) return TextRole.body;
    final role = TextRole.values.asNameMap()[style];
    if (role == null) {
      _problem(
        "style \"$style\" is not one of "
        "${TextRole.values.map((r) => r.name).join(", ")}",
      );
    }
    return role ?? TextRole.body;
  }

  Template _icon(XmlElement element) {
    final name = _template(_required(element, "name"));
    final literal = element.getAttribute("name");
    if (literal != null &&
        name.bindings.isEmpty &&
        CardIcon.values.asNameMap()[literal] == null) {
      _problem("there is no icon \"$literal\"");
    }
    return name;
  }

  LayoutElement _list(XmlElement element, Binding? when) {
    final each = _field(_required(element, "each"));
    final as = _required(element, "as");
    final item = _field(as);
    if (item != null && item.path.length > 1) {
      _problem("as=\"$as\" is one name, with no dots");
    }
    return LayoutList(
      each ?? const Binding([""]),
      as,
      when: when,
      children: _children(element),
    );
  }

  LayoutElement _fold(XmlElement element, Binding? when) {
    final after = int.tryParse(_required(element, "after"));
    if (after == null || after < 1) {
      _problem("after=\"…\" is a whole number from 1");
    }
    return LayoutFold(after ?? 1, when: when, children: _children(element));
  }

  /// A field named outright, as `if`, `each` and `as` name one; null where
  /// there is none or it is wrong.
  Binding? _field(String? path) {
    if (path == null || path.isEmpty) return null;
    try {
      return fieldNamed(path);
    } on TemplateError catch (e) {
      _problem(e.problem);
      return null;
    }
  }

  Template _template(String text) {
    try {
      return Template.parse(text);
    } on TemplateError catch (e) {
      _problem(e.problem);
      return const Template([]);
    }
  }
}
