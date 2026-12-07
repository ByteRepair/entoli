import "package:xml/xml.dart";

import "../date_words.dart";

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

/// Text with `{field}` and `{field|filter}` in it.
class Template {
  const Template(this._parts);

  final List<Object> _parts;

  List<Binding> get bindings => _parts.whereType<Binding>().toList();

  /// Filled in from [scope], a missing value as nothing.
  String fill(Scope scope) => [
    for (final part in _parts)
      part is Binding ? part.format(scope) : part as String,
  ].join();
}

/// One `{a.b|filter}`.
class Binding {
  const Binding(this.path, [this.filter]);

  final List<String> path;
  final Filter? filter;

  Object? valueIn(Scope scope) => scope.lookup(path);

  String format(Scope scope) {
    final value = valueIn(scope);
    if (value == null) return "";
    return filter?.apply(value, scope.now) ?? "$value";
  }
}

/// How a value is worded. Dates are read as ISO 8601: a date alone is that
/// day, a time with an offset is shown in the device's time zone.
enum Filter {
  date,
  weekday,
  day,
  time,
  number;

  /// [value] worded, or as it is where it is not what this filter reads.
  String apply(Object value, DateTime now) {
    if (this == number) {
      return value is num ? _grouped(value) : "$value";
    }
    final at = value is String ? DateTime.tryParse(value)?.toLocal() : null;
    if (at == null) return "$value";
    return switch (this) {
      date => shortDate(at),
      weekday => shortWeekday(at),
      day => dayWord(at, now),
      time => timeOfDay(at),
      number => "$value",
    };
  }

  static String _grouped(num value) {
    final fixed = value is int
        ? "$value"
        : value.toStringAsFixed(2).replaceFirst(RegExp(r"\.?0+$"), "");
    final [whole, ...fraction] = fixed.split(".");
    final digits = whole.replaceFirst("-", "");
    final grouped = digits.replaceAllMapped(
      RegExp(r"\B(?=(\d{3})+(?!\d))"),
      (_) => ",",
    );
    return [
      "${whole.startsWith("-") ? "-" : ""}$grouped",
      ...fraction,
    ].join(".");
  }
}

/// The values a binding can reach: the card's data, and the items of the
/// lists it is inside.
class Scope {
  Scope(this.data, {DateTime? now})
    : now = now ?? DateTime.now(),
      _items = const {};

  Scope._(this.data, this.now, this._items);

  final Map<String, dynamic> data;
  final DateTime now;
  final Map<String, Object?> _items;

  /// Inside a list's item, named [name].
  Scope withItem(String name, Object? item) =>
      Scope._(data, now, {..._items, name: item});

  Object? lookup(List<String> path) {
    final [first, ...rest] = path;
    Object? value = _items.containsKey(first) ? _items[first] : data[first];
    for (final key in rest) {
      value = value is Map ? value[key] : null;
    }
    return value;
  }

  /// An `if`'s test: present, and not false, blank or empty.
  bool holds(Binding binding) => switch (binding.valueIn(this)) {
    null || false => false,
    final String text => text.trim().isNotEmpty,
    final Iterable<Object?> items => items.isNotEmpty,
    final Map<Object?, Object?> map => map.isNotEmpty,
    _ => true,
  };
}

/// Builds the tree, collecting every problem rather than stopping at the
/// first, so a skill author sees them all at once.
class _Reader {
  final problems = <String>[];

  static const _attributes = {
    "card": <String>{},
    "row": {"if"},
    "column": {"if"},
    "text": {"if", "style"},
    "icon": {"if", "name"},
    "rule": {"if"},
    "progress": {"if", "value"},
    "link": {"if", "href"},
    "list": {"if", "each", "as"},
    "fold": {"if", "after"},
  };

  static final _binding = RegExp(r"\{([^{}]*)\}");
  static final _name = RegExp(r"^[A-Za-z_][\w-]*$");
  static final _path = RegExp(r"^[A-Za-z_][\w-]*(\.[A-Za-z_][\w-]*)*$");

  LayoutCard? root(XmlElement element) {
    if (element.localName != "card") {
      problems.add("the root element is <${element.localName}>, not <card>");
      return null;
    }
    _checkAttributes(element);
    return LayoutCard(children: _children(element));
  }

  List<LayoutElement> _children(XmlElement parent) => [
    for (final child in parent.children)
      if (child is XmlElement)
        ?_element(child)
      else if (child is XmlText && child.value.trim().isNotEmpty)
        ?_strayText(parent, child),
  ];

  LayoutElement? _strayText(XmlElement parent, XmlText text) {
    problems.add(
      "text \"${text.value.trim()}\" in <${parent.localName}>; "
      "put text in a <text>",
    );
    return null;
  }

  LayoutElement? _element(XmlElement element) {
    final name = element.localName;
    if (name == "card") {
      problems.add("<card> is the root alone");
      return null;
    }
    if (!_attributes.containsKey(name)) {
      problems.add("unknown element <$name>");
      return null;
    }
    _checkAttributes(element);
    final when = _optionalBinding(element, "if");
    return switch (name) {
      "row" => LayoutRow(when: when, children: _children(element)),
      "column" => LayoutColumn(when: when, children: _children(element)),
      "text" => LayoutText(
        _template(_textOf(element)),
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
        _template(_textOf(element)),
        when: when,
      ),
      "list" => _list(element, when),
      "fold" => _fold(element, when),
      _ => null,
    };
  }

  void _checkAttributes(XmlElement element) {
    final allowed = _attributes[element.localName]!;
    for (final attribute in element.attributes) {
      if (!allowed.contains(attribute.localName)) {
        problems.add(
          "unknown attribute \"${attribute.localName}\" on "
          "<${element.localName}>",
        );
      }
    }
  }

  String _required(XmlElement element, String attribute) {
    final value = element.getAttribute(attribute);
    if (value == null) {
      problems.add("<${element.localName}> needs \"$attribute\"");
    }
    return value ?? "";
  }

  /// The words of a `<text>` or `<link>`, whose content is text alone.
  String _textOf(XmlElement element) {
    if (element.childElements.isNotEmpty) {
      problems.add("<${element.localName}> holds text only, not elements");
    }
    return element.innerText.trim().replaceAll(RegExp(r"\s+"), " ");
  }

  TextRole _role(XmlElement element) {
    final style = element.getAttribute("style");
    if (style == null) return TextRole.body;
    final role = TextRole.values.asNameMap()[style];
    if (role == null) {
      problems.add(
        "<text> style \"$style\" is not one of "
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
      problems.add("there is no icon \"$literal\"");
    }
    return name;
  }

  LayoutElement _list(XmlElement element, Binding? when) {
    final as = _required(element, "as");
    if (as.isNotEmpty && !_name.hasMatch(as)) {
      problems.add("<list> as=\"$as\" is not a name");
    }
    return LayoutList(
      _fieldAttribute(element, "each") ?? const Binding(["_"]),
      as,
      when: when,
      children: _children(element),
    );
  }

  LayoutElement _fold(XmlElement element, Binding? when) {
    final after = int.tryParse(_required(element, "after"));
    if (after == null || after < 1) {
      problems.add("<fold> after=\"…\" is a whole number from 1");
    }
    return LayoutFold(after ?? 1, when: when, children: _children(element));
  }

  /// An attribute that names a field outright, like `each` and `if`.
  Binding? _fieldAttribute(XmlElement element, String attribute) {
    final value = _required(element, attribute);
    return value.isEmpty ? null : _bindingIn(value, element);
  }

  Binding? _optionalBinding(XmlElement element, String attribute) {
    final value = element.getAttribute(attribute);
    return value == null ? null : _bindingIn(value, element);
  }

  Binding? _bindingIn(String path, XmlElement element) {
    if (!_path.hasMatch(path)) {
      problems.add(
        "\"$path\" on <${element.localName}> is not a field name; "
        "write it without braces",
      );
      return null;
    }
    return Binding(path.split("."));
  }

  Template _template(String text) {
    final parts = <Object>[];
    var at = 0;
    for (final match in _binding.allMatches(text)) {
      if (match.start > at) parts.add(text.substring(at, match.start));
      parts.add(_bindingOf(match.group(1)!.trim()));
      at = match.end;
    }
    final rest = text.substring(at);
    if (rest.contains("{") || rest.contains("}")) {
      problems.add("unmatched brace in \"$text\"");
    }
    if (rest.isNotEmpty) parts.add(rest);
    return Template(parts);
  }

  Binding _bindingOf(String inside) {
    final [path, ...filters] = inside.split("|").map((s) => s.trim()).toList();
    if (!_path.hasMatch(path)) problems.add("\"{$inside}\" names no field");
    if (filters.length > 1) {
      problems.add("\"{$inside}\" has more than one filter");
    }
    Filter? filter;
    if (filters.isNotEmpty) {
      filter = Filter.values.asNameMap()[filters.first];
      if (filter == null) {
        problems.add(
          "unknown filter \"${filters.first}\" (filters: "
          "${Filter.values.map((f) => f.name).join(", ")})",
        );
      }
    }
    return Binding(path.split("."), filter);
  }
}
