import "dart:convert";

import "package:lua/lua.dart" as lua;
import "package:petitparser/petitparser.dart" show ParserException;

/// The most a card's data may be once a script has moved it, as JSON.
const maxCardStateBytes = 64 * 1024;

/// A dynamic card's script, its `ui/<name>.lua`: Lua defining
/// `update(data, event)`, which returns the data the card draws next. It
/// sees the card's data and the event alone and returns plain data, which
/// the layout fills in as it fills in any data, so a script never reaches
/// the drawing. See `docs/cards/scripts.md`.
class CardScript {
  CardScript._(this._chunk);

  final lua.Block _chunk;

  /// [source] parsed, or a [CardScriptError] saying why not.
  factory CardScript.parse(String source) {
    final lua.Block chunk;
    try {
      chunk = lua.parse(source);
    } on ParserException catch (e) {
      throw CardScriptError(
        "${e.failure.message} at ${e.failure.toPositionString()}",
      );
    }
    final script = CardScript._(chunk);
    if (!script._definesUpdate) {
      throw const CardScriptError(
        "defines no global function update(data, event)",
      );
    }
    return script;
  }

  /// What is wrong with [source]; empty where it parses and defines
  /// `update`. Nothing runs: a script is only run by a press.
  static List<String> problemsOf(String source) {
    try {
      CardScript.parse(source);
      return const [];
    } on CardScriptError catch (e) {
      return [e.problem];
    }
  }

  bool get _definesUpdate => _chunk.statements.any(
    (s) => s is lua.FunctionDef && s.name == "update" && !s.isLocal,
  );

  /// The data a card holding [data] draws after the event [on], sent with
  /// [value] where its button has one.
  Map<String, dynamic> update(
    Map<String, dynamic> data, {
    required String on,
    String? value,
  }) {
    final env = lua.LuaEnv.withStdlib(
      variables: {
        _data: toLua(data),
        _event: toLua({"name": on, "value": ?value}),
      },
    );
    final Object? result;
    try {
      result = lua.Block([
        ..._chunk.statements,
        ..._call.statements,
      ]).evaluate(env: env);
    } on lua.EvaluationException catch (e) {
      throw CardScriptError(e.message);
    }
    final next = fromLua(result);
    if (next is! Map<String, dynamic>) {
      throw const CardScriptError("update must return a table of fields");
    }
    if (utf8.encode(jsonEncode(next)).length > maxCardStateBytes) {
      throw const CardScriptError(
        "update returned more than ${maxCardStateBytes ~/ 1024} KB of data",
      );
    }
    return next;
  }

  // Names a script is unlikely to take for its own.
  static const _data = "__entoli_data";
  static const _event = "__entoli_event";
  static final _call = lua.parse("return update($_data, $_event)");
}

/// Why a script was refused, or why a press could not move the card.
class CardScriptError implements Exception {
  const CardScriptError(this.problem);

  final String problem;

  @override
  String toString() => problem;
}

/// [json] as Lua: a map a table of its fields, a list a table from 1.
Object? toLua(Object? json) => switch (json) {
  final Map<String, dynamic> map => lua.TableInstance.fromMap({
    for (final MapEntry(:key, :value) in map.entries) key: toLua(value),
  }),
  final List<dynamic> list => lua.TableInstance.fromList(list.map(toLua)),
  _ => json,
};

/// [value], from Lua, as JSON: a table keyed 1 to n is a list, an empty one
/// an empty list, and any other a map, its keys made strings.
Object? fromLua(Object? value) {
  if (value is! lua.TableInstance) {
    return switch (value) {
      null || bool() || num() || String() => value,
      _ => throw const CardScriptError(
        "update returned a function, which is not data",
      ),
    };
  }
  final fields = {
    for (final MapEntry(:key, :value) in value.fields.entries) key: ?value,
  };
  final isList = [
    for (var i = 1; i <= fields.length; i++) i,
  ].every(fields.containsKey);
  if (isList) {
    return [for (var i = 1; i <= fields.length; i++) fromLua(fields[i])];
  }
  return <String, dynamic>{
    for (final MapEntry(:key, :value) in fields.entries) "$key": fromLua(value),
  };
}
