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
    final lines = const LineSplitter().convert(source);
    for (var i = 0; i < lines.length; i++) {
      final first = _stripComment(lines[i]).trim();
      if (first.isEmpty) continue;
      if (first.startsWith("[[")) continue; // arrays of tables: not read
      if (first.startsWith("[") && first.endsWith("]")) {
        final path = _path(first.substring(1, first.length - 1).trim());
        if (path.isNotEmpty) current = _table(root, path);
        continue;
      }
      var line = first;
      while (_unclosed(line) && i + 1 < lines.length) {
        i++;
        // A continuation inside a multi-line string is all text: a `#` in it
        // is not a comment. Inside an array or inline table it still is.
        final next = lines[i];
        line = "$line\n${_inTriple(line) ? next : _stripComment(next)}";
      }
      final eq = _indexOutOfQuotes(line, "=");
      if (eq < 0) continue;
      final keys = _path(line.substring(0, eq).trim());
      if (keys.isEmpty) continue;
      var target = current;
      for (final key in keys.take(keys.length - 1)) {
        target = _table(target, [key]);
      }
      target[keys.last] = _value(line.substring(eq + 1).trim());
    }
    return root;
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
    var depth = 0;
    var quote = "";
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (quote.isNotEmpty) {
        if (c == "\\" && quote == '"') {
          i++;
        } else if (c == quote) {
          quote = "";
        }
        continue;
      }
      if (c == '"' || c == "'") {
        quote = c;
      } else if (c == "[" || c == "{") {
        depth++;
      } else if (c == "]" || c == "}") {
        depth--;
      } else if (c == separator && depth == 0) {
        parts.add(text.substring(start, i));
        start = i + 1;
      }
    }
    parts.add(text.substring(start));
    return parts;
  }

  static int _indexOutOfQuotes(String text, String char) {
    var quote = "";
    var depth = 0;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (quote.isNotEmpty) {
        if (c == "\\" && quote == '"') {
          i++;
        } else if (c == quote) {
          quote = "";
        }
        continue;
      }
      if (c == '"' || c == "'") {
        quote = c;
      } else if (c == "[" || c == "{") {
        depth++;
      } else if (c == "]" || c == "}") {
        depth--;
      } else if (c == char && depth == 0) {
        return i;
      }
    }
    return -1;
  }

  static String _stripComment(String line) {
    var quote = "";
    var triple = false;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (quote.isNotEmpty) {
        if (triple && line.startsWith(quote * 3, i)) {
          i += 2;
          quote = "";
          triple = false;
          continue;
        }
        if (!triple && c == "\\" && quote == '"') {
          i++;
        } else if (!triple && c == quote) {
          quote = "";
        }
        continue;
      }
      if (line.startsWith('"""', i) || line.startsWith("'''", i)) {
        quote = c;
        triple = true;
        i += 2;
      } else if (c == '"' || c == "'") {
        quote = c;
      } else if (c == "#") {
        return line.substring(0, i);
      }
    }
    return line;
  }

  /// Whether [line] ends inside a multi-line (`"""` or `'''`) string.
  static bool _inTriple(String line) {
    var quote = "";
    var triple = false;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (quote.isNotEmpty) {
        if (triple && line.startsWith(quote * 3, i)) {
          i += 2;
          quote = "";
          triple = false;
          continue;
        }
        if (!triple && c == "\\" && quote == '"') {
          i++;
        } else if (!triple && c == quote) {
          quote = "";
        }
        continue;
      }
      if (line.startsWith('"""', i) || line.startsWith("'''", i)) {
        quote = c;
        triple = true;
        i += 2;
      } else if (c == '"' || c == "'") {
        quote = c;
      }
    }
    return quote.isNotEmpty && triple;
  }

  static bool _unclosed(String line) {
    var quote = "";
    var triple = false;
    var depth = 0;
    for (var i = 0; i < line.length; i++) {
      final c = line[i];
      if (quote.isNotEmpty) {
        if (triple && line.startsWith(quote * 3, i)) {
          i += 2;
          quote = "";
          triple = false;
          continue;
        }
        if (!triple && c == "\\" && quote == '"') {
          i++;
        } else if (!triple && c == quote) {
          quote = "";
        }
        continue;
      }
      if (line.startsWith('"""', i) || line.startsWith("'''", i)) {
        quote = c;
        triple = true;
        i += 2;
      } else if (c == '"' || c == "'") {
        quote = c;
      } else if (c == "[" || c == "{") {
        depth++;
      } else if (c == "]" || c == "}") {
        depth--;
      }
    }
    return quote.isNotEmpty || depth > 0;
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
    if (text.startsWith('"') && text.endsWith('"') && text.length >= 2) {
      return _unescape(text.substring(1, text.length - 1));
    }
    if (text.startsWith("'") && text.endsWith("'") && text.length >= 2) {
      return text.substring(1, text.length - 1);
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
        var target = map;
        for (final key in path.take(path.length - 1)) {
          target = _table(target, [key]);
        }
        target[path.last] = _value(part.substring(eq + 1).trim());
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

  static String _unescape(String text) => text
      .replaceAll(r"\n", "\n")
      .replaceAll(r"\r", "\r")
      .replaceAll(r"\t", "\t")
      .replaceAll(r'\"', '"')
      .replaceAll(r"\\", "\\");
}
