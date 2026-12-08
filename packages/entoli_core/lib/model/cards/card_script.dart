import "package:lua/lua.dart" as lua;

/// A dynamic card's script, its `ui/<name>.lua`: Lua defining
/// `update(data, event)`, which returns the data the card draws next. It
/// sees the card's data and the event alone and returns plain data, which
/// the layout fills in as it fills in any data, so a script never reaches
/// the drawing. See `docs/cards/scripts.md`.
class CardScript {
  CardScript._(this._chunk);

  final lua.Block _chunk;

  /// How far a press may run: a press runs on the UI thread, so a script
  /// that loops is stopped well before the frame it holds up is noticed.
  static const maxSteps = 100000;

  /// [source] parsed, or a [CardScriptError] saying why not.
  factory CardScript.parse(String source) {
    final lua.Block chunk;
    try {
      chunk = lua.parse(source);
    } on lua.LuaParseException catch (e) {
      throw CardScriptError("${e.message} at ${e.line}:${e.column}");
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

  /// `function update(...)` or `update = function(...)`, global.
  bool get _definesUpdate => _chunk.statements.any(
    (s) => switch (s) {
      lua.FunctionDef(name: "update", isLocal: false) => true,
      lua.Assign(:final names, isLocal: false) => names.contains("update"),
      _ => false,
    },
  );

  /// The data a card holding [data] draws after the event [on], sent with
  /// [value] where its button has one.
  Map<String, dynamic> update(
    Map<String, dynamic> data, {
    required String on,
    String? value,
  }) {
    final env = lua.LuaEnv.withStdlib(maxSteps: maxSteps);
    final Object? next;
    try {
      _chunk.evaluate(env: env);
      final [result, ...] = env.call(env.global("update"), [
        lua.luaFromJson(data),
        lua.luaFromJson({"name": on, "value": ?value}),
      ]);
      next = lua.luaToJson(result);
    } on lua.EvaluationException catch (e) {
      throw CardScriptError(e.message);
    } on ArgumentError catch (e) {
      throw CardScriptError("update returned what is not data: ${e.message}");
    }
    if (next is! Map<String, dynamic>) {
      throw const CardScriptError("update must return a table of fields");
    }
    return next;
  }
}

/// Why a script was refused, or why a press could not move the card.
class CardScriptError implements Exception {
  const CardScriptError(this.problem);

  final String problem;

  @override
  String toString() => problem;
}
