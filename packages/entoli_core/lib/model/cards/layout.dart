import "package:path/path.dart" as p;
import "package:xml/xml.dart";

import "template.dart";

export "template.dart";

/// The most an `<svg>` in a card may be, its markup counted.
const maxSvgLength = 32 * 1024;

/// The folder of a skill that holds its cards.
const skillCardsDir = "ui";

/// [src], relative to a card's file, as a path in its skill; null where it
/// would reach outside the skill.
String? skillPathOf(String src) {
  final path = p.posix.normalize(p.posix.join(skillCardsDir, src));
  if (p.posix.isAbsolute(src) || path.startsWith("..")) return null;
  return path;
}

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

/// The `ToolCard.kind` of [skill]'s card [card], under `skill.` so no skill's
/// name can make it one of the app's `entoli.*` kinds.
String skillCardKind(String skill, String card) => "skill.$skill.$card";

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

  /// Each `<img>` `src` with no `{field}`: the files in the skill it draws,
  /// whatever data it is shown with.
  Set<String> get skillImages {
    final sources = <String>{};
    void walk(LayoutElement element) {
      if (element case LayoutImage(:final src) when src.bindings.isEmpty) {
        sources.add(src.fill(Scope(const {})));
      }
      element.children.forEach(walk);
    }

    walk(root);
    return sources;
  }

  /// Each `<img>`'s `src` filled in from [data], once each, skipping those
  /// an `if` hides and visiting every item of a list: the files a card shown
  /// with [data] draws.
  Set<String> imageSources(Map<String, dynamic> data) {
    final sources = <String>{};
    void walk(LayoutElement element, Scope scope) {
      if (element.when case final test? when !scope.holds(test)) return;
      switch (element) {
        case LayoutImage(:final src):
          final filled = src.fill(scope).trim();
          if (filled.isNotEmpty) sources.add(filled);
        case LayoutList(:final each, as: final name, :final children):
          if (each.valueIn(scope) case final Iterable<Object?> items) {
            for (final item in items) {
              for (final child in children) {
                walk(child, scope.withItem(name, item));
              }
            }
          }
        case _:
          for (final child in element.children) {
            walk(child, scope);
          }
      }
    }

    walk(root, Scope(data));
    return sources;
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

enum TextRole { title, body, label, caption }

/// One element of a card. [when] is its `if`: drawn only where that field
/// holds something.
sealed class LayoutElement {
  const LayoutElement({this.when, this.children = const []});

  final Binding? when;
  final List<LayoutElement> children;

  /// The bindings in its own attributes and text, not its children's.
  List<Binding> get bindings => const [];

  /// Whether it is as wide as what it draws. In a row the others share what
  /// width is left, wrapping or narrowing to fit it.
  bool get ownWidth => false;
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
  const LayoutText(
    this.text, {
    this.role = TextRole.body,
    this.lines,
    super.when,
  });

  final Template text;
  final TextRole role;

  /// The most lines it takes, the rest cut off with an ellipsis; null is
  /// every line.
  final int? lines;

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

  @override
  bool get ownWidth => true;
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
/// [value] filled in. Only a card with a script has one. With [selected] it
/// is one of a set, drawn picked while that field holds something.
final class LayoutButton extends LayoutElement {
  const LayoutButton(
    this.on,
    this.text, {
    this.value,
    this.selected,
    super.when,
  });

  final String on;
  final Template text;
  final Template? value;
  final Binding? selected;

  @override
  List<Binding> get bindings => [...text.bindings, ...?value?.bindings];
}

/// The width a row has left, between what is before it and what is after.
final class LayoutSpacer extends LayoutElement {
  const LayoutSpacer({super.when});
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

/// A raster image: a file in the skill, or one in the workspace named by a
/// `{field}`, copied into the chat's `resources/` when the card is shown
/// (`ToolCard.images`), so the log carries a name and not the bytes.
final class LayoutImage extends LayoutElement {
  const LayoutImage(this.src, {this.alt, super.when});

  final Template src;
  final Template? alt;

  @override
  List<Binding> get bindings => [...src.bindings, ...?alt?.bindings];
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

  @override
  bool get ownWidth => true;

  /// The drawing's markup with its fields filled in from [scope]. Values go
  /// in as attribute values and words, which the XML library escapes, so
  /// data cannot add markup, and an attribute filled with a `url(…)` is left
  /// blank, so data cannot link the drawing outside itself.
  String fill(Scope scope) => _filled(_drawing, scope).toXmlString();

  static String _linkless(String value) =>
      value.toLowerCase().contains("url(") ? "" : value;

  XmlElement _filled(XmlElement element, Scope scope) => XmlElement(
    XmlName.fromString(element.name.qualified),
    [
      for (final attribute in element.attributes)
        XmlAttribute(
          XmlName.fromString(attribute.name.qualified),
          switch (_templates[attribute]) {
            final template? => _linkless(template.fill(scope)),
            null => attribute.value,
          },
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

/// The grammar of the elements: what each takes as attributes and holds,
/// and how it is read once those are checked. The rest of
/// `docs/cards/elements.md` is the meaning of each.
/// Null attributes are any: an `<svg>`'s are SVG's own.
typedef _Shape = ({
  Set<String>? attributes,
  _Content holds,
  LayoutElement Function(_Reader reader, XmlElement element, Binding? when)
  read,
});

const Map<String, _Shape> _shapes = {
  "card": (attributes: {}, holds: _Content.elements, read: _Reader._card),
  "row": (attributes: {"if"}, holds: _Content.elements, read: _Reader._row),
  "column": (
    attributes: {"if"},
    holds: _Content.elements,
    read: _Reader._column,
  ),
  "text": (
    attributes: {"if", "style", "lines"},
    holds: _Content.words,
    read: _Reader._text,
  ),
  "icon": (
    attributes: {"if", "name"},
    holds: _Content.nothing,
    read: _Reader._icon,
  ),
  "rule": (attributes: {"if"}, holds: _Content.nothing, read: _Reader._rule),
  "spacer": (
    attributes: {"if"},
    holds: _Content.nothing,
    read: _Reader._spacer,
  ),
  "progress": (
    attributes: {"if", "value"},
    holds: _Content.nothing,
    read: _Reader._progress,
  ),
  "link": (
    attributes: {"if", "href"},
    holds: _Content.words,
    read: _Reader._link,
  ),
  "button": (
    attributes: {"if", "on", "value", "selected"},
    holds: _Content.words,
    read: _Reader._button,
  ),
  "list": (
    attributes: {"if", "each", "as"},
    holds: _Content.elements,
    read: _Reader._list,
  ),
  "fold": (
    attributes: {"if", "after"},
    holds: _Content.elements,
    read: _Reader._fold,
  ),
  "img": (
    attributes: {"if", "src", "alt"},
    holds: _Content.nothing,
    read: _Reader._img,
  ),
  "svg": (attributes: null, holds: _Content.drawing, read: _Reader._svg),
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
    return _read(element) as LayoutCard;
  }

  /// [element] read by its shape, with it as where problems are, its
  /// attributes and content checked against the shape first.
  LayoutElement _read(XmlElement element) {
    _at.add(element.localName);
    try {
      final shape = _shapes[element.localName]!;
      _checkAttributes(element, shape.attributes);
      _checkContent(element, shape.holds);
      return shape.read(this, element, _test(element, "if"));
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
    return _read(element);
  }

  static LayoutElement _card(_Reader r, XmlElement element, Binding? _) =>
      LayoutCard(children: r._children(element));

  static LayoutElement _row(_Reader r, XmlElement element, Binding? when) =>
      LayoutRow(when: when, children: r._children(element));

  static LayoutElement _column(_Reader r, XmlElement element, Binding? when) =>
      LayoutColumn(when: when, children: r._children(element));

  static LayoutElement _text(_Reader r, XmlElement element, Binding? when) =>
      LayoutText(
        r._template(_words(element)),
        role: r._role(element),
        lines: r._lines(element),
        when: when,
      );

  int? _lines(XmlElement element) => switch (element.getAttribute("lines")) {
    null => null,
    final text => _count("lines", text),
  };

  /// [text] as a whole number from 1, or null and a problem.
  int? _count(String attribute, String text) {
    final count = int.tryParse(text);
    if (count != null && count >= 1) return count;
    _problem("$attribute=\"$text\" is a whole number from 1");
    return null;
  }

  static LayoutElement _rule(_Reader r, XmlElement element, Binding? when) =>
      LayoutRule(when: when);

  static LayoutElement _spacer(_Reader r, XmlElement element, Binding? when) =>
      LayoutSpacer(when: when);

  static LayoutElement _progress(
    _Reader r,
    XmlElement element,
    Binding? when,
  ) => LayoutProgress(r._template(r._required(element, "value")), when: when);

  static LayoutElement _link(_Reader r, XmlElement element, Binding? when) =>
      LayoutLink(
        r._template(r._required(element, "href")),
        r._template(_words(element)),
        when: when,
      );

  static LayoutElement _button(_Reader r, XmlElement element, Binding? when) {
    final on = r._required(element, "on");
    if (on.isNotEmpty && !isFieldName(on)) {
      r._problem("\"$on\" is not an event name; use letters, digits, _ and -");
    }
    return LayoutButton(
      on,
      r._template(_words(element)),
      value: switch (element.getAttribute("value")) {
        final value? => r._template(value),
        null => null,
      },
      selected: r._test(element, "selected"),
      when: when,
    );
  }

  String _required(XmlElement element, String attribute) {
    final value = element.getAttribute(attribute);
    if (value == null) _problem("<${element.localName}> needs \"$attribute\"");
    return value ?? "";
  }

  /// A `<text>` or `<link>`'s words, their runs of space made one.
  static String _words(XmlElement element) =>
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

  static LayoutElement _icon(_Reader r, XmlElement element, Binding? when) {
    final name = r._template(r._required(element, "name"));
    final literal = element.getAttribute("name");
    if (literal != null &&
        name.bindings.isEmpty &&
        CardIcon.values.asNameMap()[literal] == null) {
      r._problem("there is no icon \"$literal\"");
    }
    return LayoutIcon(name, when: when);
  }

  static LayoutElement _list(_Reader r, XmlElement element, Binding? when) {
    final each = r._field(element, "each", required: true);
    final item = r._field(element, "as", required: true);
    if (item != null && item.path.length > 1) {
      r._problem("as=\"${item.path.join(".")}\" is one name, with no dots");
    }
    return LayoutList(
      each ?? const Binding([""]),
      item?.path.first ?? "",
      when: when,
      children: r._children(element),
    );
  }

  static LayoutElement _fold(_Reader r, XmlElement element, Binding? when) {
    final after = r._count("after", r._required(element, "after"));
    return LayoutFold(after ?? 1, when: when, children: r._children(element));
  }

  /// An `<img>`. A literal `src` is a file in the skill, so it may not leave
  /// it; a `{field}` names a workspace file, checked when the card is shown.
  static LayoutElement _img(_Reader r, XmlElement element, Binding? when) {
    final src = r._required(element, "src");
    final template = r._template(src);
    if (template.bindings.isEmpty &&
        src.isNotEmpty &&
        skillPathOf(src) == null) {
      r._problem("src=\"$src\" is not a path inside the skill");
    }
    return LayoutImage(
      template,
      alt: switch (element.getAttribute("alt")) {
        final alt? => r._template(alt),
        null => null,
      },
      when: when,
    );
  }

  /// An `<svg>`, checked to draw from itself alone: nothing that runs, and
  /// nothing it links to outside itself, since a card that reached out would
  /// do so wherever the chat is opened. `{field}`s are read in its attribute
  /// values and its `<text>`'s words, but never in `href` or `style`, where a
  /// value could name something outside it.
  static LayoutElement _svg(_Reader r, XmlElement element, Binding? when) =>
      r._drawing(element, when);

  LayoutElement _drawing(XmlElement element, Binding? when) {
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
      if (name == "style") _checkUrls(node.innerText);
      for (final attribute in node.attributes) {
        final key = attribute.localName;
        final value = attribute.value.trim();
        if (key == "href") _checkHref(value);
        _checkUrls(value);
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

  /// CSS, and an attribute such as `fill` or `filter`, reaches outside
  /// through `url(…)`, which may only name a part of the drawing itself.
  void _checkUrls(String css) {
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

  /// The field [element]'s [attribute] names outright, as `if`, `each` and
  /// `as` name one; null where there is none or it is wrong.
  Binding? _field(
    XmlElement element,
    String attribute, {
    bool required = false,
  }) {
    final path = element.getAttribute(attribute);
    if (path == null) {
      if (required) {
        _problem("<${element.localName}> needs \"$attribute\"");
      }
      return null;
    }
    if (path.trim().isEmpty) {
      _problem("$attribute=\"\" names no field");
      return null;
    }
    try {
      return fieldNamed(path);
    } on TemplateError catch (e) {
      _problem(e.problem);
      return null;
    }
  }

  /// A field to test, which a leading `!` turns around.
  Binding? _test(XmlElement element, String attribute) {
    final text = element.getAttribute(attribute);
    if (text == null || !text.trimLeft().startsWith("!")) {
      return _field(element, attribute);
    }
    try {
      return Binding.not(fieldNamed(text.trimLeft().substring(1)).path);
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
      return Template.empty;
    }
  }
}
