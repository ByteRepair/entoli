import "package:petitparser/petitparser.dart";

import "../date_words.dart";
import "../l10n/translation.dart";

/// Text in a card with fields of its data in it, in this grammar:
///
///     template := part* EOF
///     part     := "{{" | "}}" | binding | literal
///     binding  := "{" path ("|" name)? "}"      spaces allowed inside it
///     path     := name ("." name)*
///     name     := [A-Za-z_] [A-Za-z0-9_-]*
///     literal  := [^{}]+
///
/// `{{` and `}}` are a brace itself.
class Template {
  const Template._(this._parts);

  /// Nothing, for text that was refused.
  static const empty = Template._([]);

  /// [text] parsed, or a [TemplateError] saying what is wrong with it.
  factory Template.parse(String text) => switch (_template.parse(text)) {
    Success(:final value) => Template._(value),
    final Failure failure => throw TemplateError(
      _wrongAt(text, failure.position),
    ),
  };

  final List<_Part> _parts;

  List<Binding> get bindings => _parts.whereType<Binding>().toList();

  /// Filled in from [scope], a missing value as nothing.
  String fill(Scope scope) => _parts.map((part) => part.fill(scope)).join();
}

/// Why a template or a field name was refused.
class TemplateError implements Exception {
  const TemplateError(this.problem);

  final String problem;

  @override
  String toString() => problem;
}

/// A field named outright, as `if` and `each` name one: [path] parsed by
/// the grammar's `path`.
Binding fieldNamed(String path) {
  final result = _path.trim(_space).end().parse(path);
  if (result is Failure) {
    throw TemplateError("\"$path\" is not a field name");
  }
  return Binding(result.value);
}

/// Whether [text] is one name, as a field's segment is.
bool isFieldName(String text) => _name.end().accept(text);

final _space = char(" ");
final _name = (pattern("A-Za-z_") & pattern("A-Za-z0-9_-").star()).flatten(
  message: "a field name expected",
);
final _path = _name.plusSeparated(char(".")).map((names) => names.elements);
final _filter = _name
    .where(
      (name) => Filter.values.asNameMap().containsKey(name),
      factory: (context, name) => context.failure(
        "unknown filter \"${name.value}\" (filters: "
        "${Filter.values.map((f) => f.name).join(", ")})",
      ),
    )
    .map(Filter.values.byName);
final _close = char("}").skip(before: _space.star());

/// The filter is a choice with the bare close, the farther failure kept, so
/// an unknown filter is what is said rather than a missing "}".
final Parser<Binding> _binding = seq3(
  char("{").skip(after: _space.star()),
  _path,
  <Parser<Filter?>>[
    seq2(char("|").trim(_space), _filter).map2((_, f) => f).skip(after: _close),
    _close.map((_) => null),
  ].toChoiceParser(failureJoiner: selectFarthest),
).map3((_, path, filter) => Binding(path, filter));
final Parser<List<_Part>> _template = <Parser<_Part>>[
  string("{{").map((_) => const _Literal("{")),
  string("}}").map((_) => const _Literal("}")),
  _binding,
  noneOf("{}").plus().flatten().map(_Literal.new),
].toChoiceParser().star().end();

/// What is wrong in [text] at [position], where the grammar stopped: always
/// at a brace, since everything else is a literal. At a `{`, the field
/// grammar says where and why it would not read one.
String _wrongAt(String text, int position) {
  final column = position + 1;
  if (text[position] == "}") {
    return "\"$text\": the \"}\" at column $column closes nothing; "
        "write \"}}\" for a brace";
  }
  final why = _binding.parseOn(Context(text, position)) as Failure;
  return "\"$text\": at column ${why.position + 1}, ${why.message}, so the "
      "\"{\" at column $column does not start a field like {name} or "
      "{name|filter}; write \"{{\" for a brace";
}

/// A piece of a template: words as written, or a field filled in.
sealed class _Part {
  const _Part();

  String fill(Scope scope);
}

final class _Literal extends _Part {
  const _Literal(this.text);

  final String text;

  @override
  String fill(Scope scope) => text;
}

/// One `{a.b|filter}`, or a test of a field, which [negated] turns around.
final class Binding extends _Part {
  const Binding(this.path, [this.filter]) : negated = false;

  const Binding.not(this.path) : filter = null, negated = true;

  final List<String> path;
  final Filter? filter;
  final bool negated;

  Object? valueIn(Scope scope) => scope.lookup(path);

  @override
  String fill(Scope scope) {
    final value = valueIn(scope);
    if (value == null) return "";
    return filter?.apply(value, scope) ?? "$value";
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
  String apply(Object value, Scope scope) {
    final at = value is String ? DateTime.tryParse(value)?.toLocal() : null;
    return switch (this) {
      number => value is num ? _grouped(value) : "$value",
      _ when at == null => "$value",
      date => shortDate(at, scope.tr),
      weekday => shortWeekday(at, scope.tr),
      day => dayWord(at, scope.now, scope.tr),
      time => timeOfDay(at, scope.tr),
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
  Scope(this.data, {DateTime? now, Translations? tr})
    : now = now ?? DateTime.now(),
      tr = tr ?? AppLanguage.english.translations,
      _items = const {};

  Scope._(this.data, this.now, this.tr, this._items);

  final Map<String, dynamic> data;
  final DateTime now;
  final Translations tr;
  final Map<String, Object?> _items;

  /// Inside a list's item, named [name].
  Scope withItem(String name, Object? item) =>
      Scope._(data, now, tr, {..._items, name: item});

  Object? lookup(List<String> path) {
    final [first, ...rest] = path;
    Object? value = _items.containsKey(first) ? _items[first] : data[first];
    for (final key in rest) {
      value = value is Map ? value[key] : null;
    }
    return value;
  }

  /// An `if`'s test: present, and not false, blank or empty.
  bool holds(Binding binding) =>
      binding.negated !=
      switch (binding.valueIn(this)) {
        null || false => false,
        final String text => text.trim().isNotEmpty,
        final Iterable<Object?> items => items.isNotEmpty,
        final Map<Object?, Object?> map => map.isNotEmpty,
        _ => true,
      };
}
