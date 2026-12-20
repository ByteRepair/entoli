import "dart:ui" show Offset;

import "../../model/desktop/desktop_host.dart";

/// What the model has drawn over the desktop for the user, kept so a mark
/// with an id replaces its namesake and the host is always handed the
/// whole of it.
class Drawing {
  Drawing(this._host);

  final DesktopHost _host;
  final _marks = <DesktopMark>[];

  Future<void> add(DesktopMark mark) async {
    final background = mark.kind == MarkKind.background;
    _marks.removeWhere(
      (m) =>
          (mark.id != null && m.id == mark.id) ||
          (background && m.kind == MarkKind.background),
    );
    // `bg off` is a background with no colour: it only takes one away.
    if (!background || mark.color != null) _marks.add(mark);
    await _host.mark(List.of(_marks));
  }

  Future<void> clear() async {
    if (_marks.isEmpty) return;
    _marks.clear();
    await _host.mark(const []);
  }
}

/// The drawing commands' grammar:
/// `KIND COORDINATES [COLOR] [OPTION VALUE]… [emphasized]`, a label's text
/// after ` : `, and `bg on [COLOR]` or `bg off`.
abstract final class MarkSyntax {
  /// How many numbers each shape's coordinates are. A polyline takes
  /// pairs, two or more.
  static const _numbers = {
    "rect": 4,
    "box": 4,
    "fill": 4,
    "line": 4,
    "platter": 4,
    "circle": 3,
    "arc": 5,
    "label": 2,
  };

  static const _options = {
    "fill",
    "stroke",
    "tint",
    "width",
    "radius",
    "size",
    "style",
    "font",
    "id",
  };

  static const _styles = {"title": 28.0, "headline": 20.0, "caption": 11.0};

  /// The mark [kind] [rest] describes, or null where it is not written as
  /// the grammar has it.
  static DesktopMark? read(String kind, String rest) {
    String? text;
    if (kind == "label") {
      final colon = rest.indexOf(" : ");
      if (colon < 0) return null;
      text = rest.substring(colon + 3);
      rest = rest.substring(0, colon);
    }
    final words = rest.trim().split(RegExp(r"\s+"));
    if (kind == "bg") return _background(words);
    final (numbers, used) = _coordinates(kind, words);
    if (numbers == null) return null;
    final options = _named(words.skip(used));
    if (options == null) return null;
    final color = options[""];
    return DesktopMark(
      _kinds[kind]!,
      _points(kind, numbers),
      id: options["id"],
      color: options["stroke"] ?? color,
      fill:
          options["fill"] ??
          options["tint"] ??
          (kind == "fill" || kind == "platter" ? color ?? "white" : null),
      width: double.tryParse(options["width"] ?? ""),
      radius: kind == "circle" || kind == "arc"
          ? numbers[2]
          : double.tryParse(options["radius"] ?? ""),
      angles: kind == "arc" ? (numbers[3], numbers[4]) : null,
      text: text,
      size: double.tryParse(options["size"] ?? "") ?? _styles[options["style"]],
      emphasized: options.containsKey("emphasized"),
    );
  }

  static const _kinds = {
    "rect": MarkKind.rect,
    "box": MarkKind.rect,
    "fill": MarkKind.rect,
    "line": MarkKind.line,
    "circle": MarkKind.circle,
    "arc": MarkKind.arc,
    "polyline": MarkKind.polyline,
    "platter": MarkKind.platter,
    "label": MarkKind.label,
  };

  static DesktopMark? _background(List<String> words) => switch (words) {
    ["off"] => const DesktopMark(MarkKind.background, []),
    ["on"] => const DesktopMark(MarkKind.background, [], color: "black"),
    ["on", final color] => DesktopMark(MarkKind.background, [], color: color),
    _ => null,
  };

  /// The numbers [kind] opens with, and how many of [words] they took; null
  /// numbers where they are not the count it takes.
  static (List<double>?, int) _coordinates(String kind, List<String> words) {
    final numbers = <double>[];
    var used = 0;
    for (final word in words) {
      final read = word
          .split(",")
          .where((n) => n.isNotEmpty)
          .map(double.tryParse);
      if (read.isEmpty || read.contains(null)) break;
      numbers.addAll(read.cast<double>());
      used++;
      if (kind != "polyline") break;
    }
    final fits = kind == "polyline"
        ? numbers.length >= 4 && numbers.length.isEven
        : numbers.length == _numbers[kind];
    return (fits ? numbers : null, used);
  }

  static List<Offset> _points(String kind, List<double> numbers) =>
      switch (kind) {
        "circle" || "arc" || "label" => [Offset(numbers[0], numbers[1])],
        _ => [
          for (var i = 0; i + 1 < numbers.length; i += 2)
            Offset(numbers[i], numbers[i + 1]),
        ],
      };

  /// The options after the coordinates by name, a bare colour under "" and
  /// `emphasized` under itself; null for a word that is none of these.
  static Map<String, String>? _named(Iterable<String> words) {
    final options = <String, String>{};
    final rest = words.iterator;
    while (rest.moveNext()) {
      final word = rest.current;
      if (word == "emphasized") {
        options[word] = "";
      } else if (_options.contains(word) && rest.moveNext()) {
        options[word] = rest.current.replaceAll('"', "");
      } else if (!options.containsKey("")) {
        options[""] = word;
      } else {
        return null;
      }
    }
    return options;
  }
}
