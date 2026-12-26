import "dart:convert";

/// A small TOML reader for the files a tool keeps — Codex's `config.toml` and
/// its agent definitions. It reads what those files use: tables and nested
/// tables, basic, literal and multi-line strings, arrays, inline tables and
/// booleans; anything it does not recognise is kept as its trimmed text, since
/// a value odd to us must not stop a file being read.
abstract final class MiniToml {
  static Map<String, Object?> parse(String source) {
    final root = <String, Object?>{};
    var current = root;
    var inArrayOfTables = false;
    final lines = const LineSplitter().convert(source);
    for (var i = 0; i < lines.length; i++) {
      final first = _stripComment(lines[i]).trim();
      if (first.isEmpty) continue;
      if (first.startsWith("[[")) {
        // Arrays of tables are not read; their keys must not land in the
        // table that came before.
        inArrayOfTables = true;
        continue;
      }
      if (first.startsWith("[") && first.endsWith("]")) {
        inArrayOfTables = false;
        final path = _path(first.substring(1, first.length - 1).trim());
        if (path.isNotEmpty) current = _table(root, path);
        continue;
      }
      if (inArrayOfTables) continue;
      var line = first;
      while (_unclosed(line) && i + 1 < lines.length) {
        i++;
        // A continuation inside a multi-line string is all text: a `#` in it
        // is not a comment. Inside an array or inline table it still is.
        final next = lines[i];
        line = "$line\n${_inTriple(line) ? next : _stripComment(next)}";
      }
      // A comment after the closing delimiter of a continuation is still a
      // comment; walking the whole value tells strings from the rest.
      line = _stripComment(line);
      final eq = _indexOutOfQuotes(line, "=");
      if (eq < 0) continue;
      final keys = _path(line.substring(0, eq).trim());
      if (keys.isEmpty) continue;
      _assign(current, keys, _value(line.substring(eq + 1).trim()));
    }
    return root;
  }

  /// Writes [value] at [keys] under [at], making the tables on the way.
  static void _assign(
    Map<String, Object?> at,
    List<String> keys,
    Object? value,
  ) {
    var target = at;
    for (final key in keys.take(keys.length - 1)) {
      target = _table(target, [key]);
    }
    target[keys.last] = value;
  }

  static Map<String, Object?> _table(
    Map<String, Object?> at,
    List<String> path,
  ) {
    var target = at;
    for (final key in path) {
      final existing = target[key];
      if (existing is Map<String, Object?>) {
        target = existing;
      } else if (existing is Map) {
        final copy = Map<String, Object?>.from(existing);
        target[key] = copy;
        target = copy;
      } else {
        final made = <String, Object?>{};
        target[key] = made;
        target = made;
      }
    }
    return target;
  }

  static List<String> _path(String raw) {
    final keys = <String>[];
    for (final part in _split(raw, ".")) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      keys.add(_unquote(trimmed));
    }
    return keys;
  }

  static List<String> _split(String text, String separator) {
    final parts = <String>[];
    var start = 0;
    _walk(text, (i, depth) {
      if (depth == 0 && text[i] == separator) {
        parts.add(text.substring(start, i));
        start = i + 1;
      }
      return false;
    });
    parts.add(text.substring(start));
    return parts;
  }

  static int _indexOutOfQuotes(String text, String char) {
    var found = -1;
    _walk(text, (i, depth) {
      if (depth == 0 && text[i] == char) {
        found = i;
        return true;
      }
      return false;
    });
    return found;
  }

  static String _stripComment(String line) {
    var cut = -1;
    _walk(line, (i, _) {
      if (line[i] == "#") {
        cut = i;
        return true;
      }
      return false;
    });
    return cut < 0 ? line : line.substring(0, cut);
  }

  /// Whether [line] ends inside a multi-line (`"""` or `'''`) string.
  static bool _inTriple(String line) {
    final state = _walk(line, (_, _) => false);
    return state.quote.isNotEmpty && state.triple;
  }

  static bool _unclosed(String line) {
    final state = _walk(line, (_, _) => false);
    return state.quote.isNotEmpty || state.depth > 0;
  }

  /// Walks [text] once, tracking strings, triple quotes and bracket depth, and
  /// hands [onTop] each character outside a string with the depth it sits at;
  /// the walk stops early when [onTop] returns true.
  static ({String quote, bool triple, int depth}) _walk(
    String text,
    bool Function(int i, int depth) onTop,
  ) {
    var quote = "";
    var triple = false;
    var depth = 0;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (quote.isNotEmpty) {
        if (quote == '"' && c == "\\") {
          i++;
          continue;
        }
        if (triple) {
          if (text.startsWith(quote * 3, i)) {
            // TOML lets a multi-line string end in a quote: up to two extra
            // quotes before the closing three belong to the string.
            var run = 3;
            while (run < 5 && i + run < text.length && text[i + run] == quote) {
              run++;
            }
            i += run - 1;
            quote = "";
            triple = false;
          }
          continue;
        }
        if (c == quote) quote = "";
        continue;
      }
      if (text.startsWith('"""', i) || text.startsWith("'''", i)) {
        quote = c;
        triple = true;
        i += 2;
        continue;
      }
      if (c == '"' || c == "'") {
        quote = c;
        continue;
      }
      if (c == "[" || c == "{") {
        depth++;
      } else if (c == "]" || c == "}") {
        depth--;
      }
      if (onTop(i, depth)) {
        return (quote: quote, triple: triple, depth: depth);
      }
    }
    return (quote: quote, triple: triple, depth: depth);
  }

  static Object? _value(String raw) {
    final text = raw.trim();
    if (text.startsWith('"""') && text.endsWith('"""') && text.length >= 6) {
      return _unescape(
        text.substring(3, text.length - 3),
      ).replaceFirst(RegExp(r"^\r?\n"), "");
    }
    if (text.startsWith("'''") && text.endsWith("'''") && text.length >= 6) {
      return text
          .substring(3, text.length - 3)
          .replaceFirst(RegExp(r"^\r?\n"), "");
    }
    if (text.startsWith("[") && text.endsWith("]")) {
      final inner = text.substring(1, text.length - 1).trim();
      if (inner.isEmpty) return <Object?>[];
      return [
        for (final part in _split(inner, ","))
          if (part.trim().isNotEmpty) _value(part),
      ];
    }
    if (text.startsWith("{") && text.endsWith("}")) {
      final map = <String, Object?>{};
      final inner = text.substring(1, text.length - 1).trim();
      if (inner.isEmpty) return map;
      for (final part in _split(inner, ",")) {
        final eq = _indexOutOfQuotes(part, "=");
        if (eq < 0) continue;
        final path = _path(part.substring(0, eq).trim());
        if (path.isEmpty) continue;
        _assign(map, path, _value(part.substring(eq + 1).trim()));
      }
      return map;
    }
    if (text == "true") return true;
    if (text == "false") return false;
    final intValue = int.tryParse(text);
    if (intValue != null) return intValue;
    final doubleValue = double.tryParse(text);
    if (doubleValue != null) return doubleValue;
    return _unquote(text);
  }

  static String _unquote(String text) {
    if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
      return _unescape(text.substring(1, text.length - 1));
    }
    if (text.length >= 2 && text.startsWith("'") && text.endsWith("'")) {
      return text.substring(1, text.length - 1);
    }
    return text;
  }

  static String _unescape(String text) {
    final out = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (c != "\\" || i + 1 >= text.length) {
        out.write(c);
        continue;
      }
      i++;
      final escaped = text[i];
      if (escaped == "\n" ||
          (escaped == "\r" && i + 1 < text.length && text[i + 1] == "\n")) {
        // A line continuation drops the newline and the whitespace after it.
        while (i + 1 < text.length && _isSpace(text[i + 1])) {
          i++;
        }
        continue;
      }
      switch (escaped) {
        case "b":
          out.write("\b");
        case "f":
          out.write("\f");
        case "n":
          out.write("\n");
        case "r":
          out.write("\r");
        case "t":
          out.write("\t");
        case '"':
          out.write('"');
        case "\\":
          out.write("\\");
        case "/":
          out.write("/");
        case "u":
          final hex = i + 4 < text.length
              ? int.tryParse(text.substring(i + 1, i + 5), radix: 16)
              : null;
          if (hex != null) {
            out.writeCharCode(hex);
            i += 4;
          } else {
            out.write(r"\u");
          }
        case "U":
          final hex = i + 8 < text.length
              ? int.tryParse(text.substring(i + 1, i + 9), radix: 16)
              : null;
          if (hex != null && hex <= 0x10FFFF) {
            out.writeCharCode(hex);
            i += 8;
          } else {
            out.write(r"\U");
          }
        default:
          out.write("\\$escaped");
      }
    }
    return out.toString();
  }

  static bool _isSpace(String c) =>
      c == " " || c == "\t" || c == "\n" || c == "\r";
}
