import "package:xml/xml.dart";

import "template.dart";

export "template.dart";

/// The most an `<svg>` in a card may be, its markup counted.
const maxSvgLength = 32 * 1024;

/// [xml], a card's layout, with each `<svg src="…">` replaced by the file it
/// names, so the card carries its drawings wherever it goes. [read] answers
/// for a path relative to the card's own file, or null where there is none.
/// A file that is missing or not SVG is left as a `src`, which parsing then
/// refuses.
String inlineSvgFiles(String xml, String? Function(String src) read) {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(xml);
  } on XmlException {
    return xml;
  }
  final references = [
    for (final element in document.descendantElements)
      if (element.localName == "svg" && element.getAttribute("src") != null)
        element,
  ];
  for (final reference in references) {
    final text = read(reference.getAttribute("src")!);
    if (text == null) continue;
    final XmlElement drawing;
    try {
      drawing = XmlDocument.parse(text).rootElement.copy();
    } on XmlException {
      continue;
    }
    if (drawing.localName != "svg") continue;
    if (reference.getAttribute("if") case final test?) {
      drawing.setAttribute("if", test);
    }
    reference.replace(drawing);
  }
  return document.toXmlString();
}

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

  /// Data that gives every field the layout reads [filler], and every list
  /// two items, so the card draws whole with no data of its own: a skill's
  /// page showing a card nobody has shown yet.
  Map<String, dynamic> sampleData({String filler = "AAAAA"}) {
    final data = <String, dynamic>{};
    void walk(LayoutElement element, Map<String, Map<String, dynamic>> items) {
      // A path starting at a list's item is filled in that item.
      Map<String, dynamic> home(List<String> path) => items[path.first] ?? data;
      List<String> rest(List<String> path) =>
          items.containsKey(path.first) ? path.sublist(1) : path;
      for (final binding in [?element.when, ...element.bindings]) {
        if (element is LayoutList && identical(binding, element.each)) continue;
        _put(home(binding.path), rest(binding.path), filler);
      }
      if (element is LayoutList) {
        final item = <String, dynamic>{};
        for (final child in element.children) {
          walk(child, {...items, element.as: item});
        }
        final path = element.each.path;
        _put(
          home(path),
          rest(path),
          item.isEmpty ? [filler, filler] : [item, item],
        );
        return;
      }
      for (final child in element.children) {
        walk(child, items);
      }
    }

    walk(root, const {});
    return data;
  }

  /// [value] at [path] under [into], the maps on the way made where missing.
  /// A field already given keeps what it has, so a list stays a list.
  static void _put(Map<String, dynamic> into, List<String> path, Object value) {
    if (path.isEmpty) return;
    var map = into;
    for (final key in path.take(path.length - 1)) {
      map = switch (map[key]) {
        final Map<String, dynamic> inner => inner,
        _ => map[key] = <String, dynamic>{},
      };
    }
    if (value is List || map[path.last] == null) map[path.last] = value;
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

/// Words the user presses, sending the card's script the event [on] with
/// [value] filled in. Only a card with a script has one.
final class LayoutButton extends LayoutElement {
  const LayoutButton(this.on, this.text, {this.value, super.when});

  final String on;
  final Template text;
  final Template? value;

  @override
  List<Binding> get bindings => [...text.bindings, ...?value?.bindings];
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

/// An SVG drawing: written in the card, or read in from a file in the skill
/// when the skill loaded (see [inlineSvgFiles]). Its attribute values and
/// the words of its `<text>` may hold `{field}`s, filled in by [fill].
final class LayoutSvg extends LayoutElement {
  LayoutSvg(this._drawing, this._templates, {super.when});

  /// One that draws nothing, for a drawing that was refused.
  LayoutSvg.empty({super.when})
    : _drawing = XmlElement(XmlName("svg")),
      _templates = Map.identity();

  final XmlElement _drawing;

  /// The attributes and words of [_drawing] that hold fields, by node.
  final Map<XmlNode, Template> _templates;

  @override
  List<Binding> get bindings => [
    for (final template in _templates.values) ...template.bindings,
  ];

  /// The drawing's markup with its fields filled in from [scope]. Values go
  /// in as attribute values and words, which the XML library escapes, so
  /// data cannot add markup.
  String fill(Scope scope) => _filled(_drawing, scope).toXmlString();

  XmlElement _filled(XmlElement element, Scope scope) => XmlElement(
    XmlName.fromString(element.name.qualified),
    [
      for (final attribute in element.attributes)
        XmlAttribute(
          XmlName.fromString(attribute.name.qualified),
          _templates[attribute]?.fill(scope) ?? attribute.value,
        ),
    ],
    [
      for (final child in element.children)
        switch (child) {
          XmlElement() => _filled(child, scope),
          XmlText() when _templates[child] != null => XmlText(
            _templates[child]!.fill(scope),
          ),
          _ => child.copy(),
        },
    ],
  );
}

/// What an element may hold: nothing, words alone, other elements, or an
/// SVG drawing.
enum _Content { nothing, words, elements, drawing }

/// The grammar of the elements: what each takes as attributes and holds.
/// The rest of `docs/cards/elements.md` is the meaning of each.
/// Null attributes are any: an `<svg>`'s are SVG's own.
typedef _Shape = ({Set<String>? attributes, _Content holds});

const Map<String, _Shape> _shapes = {
  "card": (attributes: {}, holds: _Content.elements),
  "row": (attributes: {"if"}, holds: _Content.elements),
  "column": (attributes: {"if"}, holds: _Content.elements),
  "text": (attributes: {"if", "style"}, holds: _Content.words),
  "icon": (attributes: {"if", "name"}, holds: _Content.nothing),
  "rule": (attributes: {"if"}, holds: _Content.nothing),
  "progress": (attributes: {"if", "value"}, holds: _Content.nothing),
  "link": (attributes: {"if", "href"}, holds: _Content.words),
  "button": (attributes: {"if", "on", "value"}, holds: _Content.words),
  "list": (attributes: {"if", "each", "as"}, holds: _Content.elements),
  "fold": (attributes: {"if", "after"}, holds: _Content.elements),
  "svg": (attributes: null, holds: _Content.drawing),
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

  void _checkAttributes(XmlElement element, Set<String>? allowed) {
    if (allowed == null) return;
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
        "button" => _button(element, when),
        "list" => _list(element, when),
        "fold" => _fold(element, when),
        "svg" => _svg(element, when),
        _ => throw StateError("<$name> has a shape but no reader"),
      };
    });
  }

  LayoutButton _button(XmlElement element, Binding? when) {
    final on = _required(element, "on");
    if (on.isNotEmpty && !isFieldName(on)) {
      _problem("\"$on\" is not an event name; use letters, digits, _ and -");
    }
    return LayoutButton(
      on,
      _template(_words(element)),
      value: switch (element.getAttribute("value")) {
        final value? => _template(value),
        null => null,
      },
      when: when,
    );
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

  /// An `<svg>`, checked to draw from itself alone: nothing that runs, and
  /// nothing it links to outside itself, since a card that reached out would
  /// do so wherever the chat is opened. `{field}`s are read in its attribute
  /// values and its `<text>`'s words, but never in `href` or `style`, where a
  /// value could name something outside it.
  LayoutElement _svg(XmlElement element, Binding? when) {
    if (element.getAttribute("src") case final src?) {
      _problem("src=\"$src\" is not an SVG file in the skill");
      return LayoutSvg.empty(when: when);
    }
    final drawing = element.copy()..removeAttribute("if");
    if (drawing.getAttribute("xmlns") == null) {
      drawing.setAttribute("xmlns", "http://www.w3.org/2000/svg");
    }
    final templates = Map<XmlNode, Template>.identity();
    for (final node in [drawing, ...drawing.descendantElements]) {
      final name = node.localName;
      if (const {"script", "foreignObject"}.contains(name)) {
        _problem("an <svg> holds no <$name>");
      }
      if (name == "style") _checkStyle(node.innerText);
      for (final attribute in node.attributes) {
        final key = attribute.localName;
        final value = attribute.value.trim();
        if (key == "href") _checkHref(value);
        if (key == "style") _checkStyle(value);
        if (!_holdsField(value)) continue;
        if (key == "href" || key == "style") {
          _problem("an <svg>'s $key holds no {field}");
        } else {
          templates[attribute] = _template(attribute.value);
        }
      }
      if (name == "text" || name == "tspan") {
        for (final words in node.children.whereType<XmlText>()) {
          if (_holdsField(words.value)) {
            templates[words] = _template(words.value);
          }
        }
      }
    }
    final length = drawing.toXmlString().length;
    if (length > maxSvgLength) {
      _problem(
        "an <svg> is ${length ~/ 1024} KB, over the "
        "${maxSvgLength ~/ 1024} KB a card's drawing may be",
      );
    }
    return LayoutSvg(drawing, templates, when: when);
  }

  static bool _holdsField(String value) =>
      value.contains("{") || value.contains("}");

  void _checkHref(String value) {
    if (!value.startsWith("#") && !value.startsWith("data:image/")) {
      _problem("an <svg> links to nothing outside itself (\"$value\")");
    }
  }

  /// CSS reaches outside through `url(…)`, which may only name a part of
  /// the drawing itself.
  void _checkStyle(String css) {
    final lower = css.toLowerCase();
    for (
      var at = lower.indexOf("url(");
      at >= 0;
      at = lower.indexOf("url(", at + 4)
    ) {
      final end = css.indexOf(")", at);
      final target = _unquoted(
        css.substring(at + 4, end < 0 ? css.length : end).trim(),
      );
      if (!target.startsWith("#") && !target.startsWith("data:image/")) {
        _problem("an <svg> links to nothing outside itself (\"$target\")");
      }
    }
  }

  static String _unquoted(String text) =>
      text.length >= 2 && (text[0] == "'" || text[0] == '"')
      ? text.substring(1, text.length - 1)
      : text;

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
