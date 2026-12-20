/// What a shell command parses to: the pieces the permission rules match, and
/// the words the read-only check reads. It answers for what it can read and
/// says nothing of the rest; what a command may do is the sandbox's to hold.
library;

import "log.dart" show logFailure;
import "file_tools.dart" show workspaceVariableNames;

/// One command's parse.
class ShellCommandAnalysis {
  ShellCommandAnalysis._(this.modelableSegments);

  /// [isWindows] is a platform whose shell this does not model: nothing there
  /// is read.
  factory ShellCommandAnalysis.parse(String command, {bool isWindows = false}) {
    if (isWindows) return ShellCommandAnalysis._(null);
    try {
      final reasons = <String>[];
      final tokens = _tokenize(command, reasons);
      return ShellCommandAnalysis._(
        reasons.isEmpty ? _segmentsOf(command, tokens) : null,
      );
    } catch (e, trace) {
      // A bug in this parser must not take the turn down with it.
      logFailure("shell", "command parse failed", "$e\n$trace");
      return ShellCommandAnalysis._(null);
    }
  }

  /// The top-level pieces of the command, each what a rule is matched
  /// against. Null where it does not parse: an unterminated quote, a
  /// substitution never closed, a form this parser does not take.
  final List<String>? modelableSegments;

  bool get modelable => modelableSegments != null;
}

/// The top-level pieces [command] parses to: cut at the separators [tokens]
/// found outside a group, so a quote or a substitution stays in the segment
/// it belongs to. A here-document body is cut out of wherever it lies and put
/// back after the segment whose `<<` it feeds, so `cat <<EOF |` followed by a
/// body and `rm x` is `rm x` to a rule, not the body.
List<String> _segmentsOf(String command, List<_Tok> tokens) {
  final texts = <String>[];
  final starts = <int>[];
  final bodies = <_Tok>[];
  var current = StringBuffer();
  var from = 0;
  var start = 0;
  var depth = 0;
  void cut(int end) {
    texts.add((current..write(command.substring(from, end))).toString().trim());
    starts.add(start);
    current = StringBuffer();
  }

  for (final tok in tokens) {
    switch (tok.kind) {
      case _TokKind.word:
        continue;
      case _TokKind.body:
        current.write(command.substring(from, tok.at));
        from = tok.end;
        bodies.add(tok);
      case _TokKind.op:
        switch (tok.text) {
          case "(":
            depth++;
          case ")":
            depth--;
          case "|" || "||" || "&&" || ";" || "&" || ";;" || "\n"
              when depth == 0:
            cut(tok.at);
            from = start = tok.end;
        }
    }
  }
  cut(command.length);
  for (final body in bodies) {
    final owner = starts.lastIndexWhere((at) => at <= body.owner);
    texts[owner] += command.substring(body.at, body.end);
  }
  return [
    for (final text in texts)
      if (text.isNotEmpty) text,
  ];
}

/// [segment] as the read-only tier reads it: its words in order, leading
/// assignments included, and the file each output redirect writes (null for
/// one with no target), the redirects' own syntax and any here-document body
/// left out of the words. Null where any of it is not plain text — an
/// expansion, a substitution, a group — or the segment does not tokenize,
/// the same answer the whole-command parse gives. A word led by a workspace
/// variable is kept as written: see [_plainWord].
({List<String> words, List<String?> writes})? plainCommand(String segment) {
  final reasons = <String>[];
  final tokens = _tokenize(segment, reasons);
  if (reasons.isNotEmpty ||
      tokens.any(
        (t) => t.kind == _TokKind.op && (t.text == "(" || t.text == ")"),
      )) {
    return null;
  }
  final parsed = _Pipeline._of(tokens);
  final words = <String>[];
  for (final word in parsed.argv) {
    final text = _plainWord(word);
    if (text == null) return null;
    words.add(text);
  }
  final writes = <String?>[];
  for (final redirect in parsed.redirects) {
    final target = redirect.target == null ? null : _plain(redirect.target!);
    if (redirect.target != null && target == null) return null;
    if (!redirect.fromInput && !redirect.fdOnly) writes.add(target);
  }
  return (words: words, writes: writes);
}

/// One command a segment runs, as far as its words are plain text: [text]
/// is them joined, and [whole] whether that is all of them.
typedef CommandHead = ({String text, bool whole});

/// Every command [segment] runs, wherever it stands in it: at its start,
/// after an operator or a reserved word (`do rm x`), or inside a substitution.
/// For the rules, which match a segment from its first word and would miss
/// these. One nothing can name has an empty [CommandHead.text].
List<CommandHead> commandHeads(String segment) {
  final reasons = <String>[];
  final heads = <CommandHead>[];
  var words = <String>[];
  var whole = true;
  var target = false;

  void end() {
    if (words.isNotEmpty || !whole) {
      heads.add((text: words.join(" "), whole: whole));
    }
    words = [];
    whole = true;
  }

  for (final tok in _tokenize(segment, reasons)) {
    switch (tok.kind) {
      case _TokKind.body:
        break;
      case _TokKind.op:
        if (_redirectOps.contains(tok.text)) {
          target = true;
        } else {
          end();
        }
      case _TokKind.word:
        for (final piece in tok.pieces!.whereType<_Substitution>()) {
          heads.addAll(commandHeads(piece.source));
        }
        if (target) {
          target = false;
        } else if (words.isNotEmpty || !whole || !_leadsCommand(tok)) {
          final text = _plainWord(tok.pieces!);
          if (text == null) whole = false;
          if (whole) words.add(text!);
        }
    }
  }
  end();
  if (reasons.isNotEmpty) heads.add((text: "", whole: false));
  return heads;
}

/// Whether the word after [tok] still stands where a command does. An
/// assignment's value need not be plain for that.
bool _leadsCommand(_Tok tok) {
  final lead = tok.pieces!.takeWhile((piece) => piece is String).join();
  return _commandPrefixes.contains(_plainOf(tok)) || _isAssignmentWord(lead);
}

const _redirectOps = {">", ">>", "&>", "&>>", ">&", "<", "<<", "<<<", "<&"};

/// Words after which the next word is still the command.
const _commandPrefixes = {
  "{",
  "!",
  "if",
  "then",
  "elif",
  "else",
  "while",
  "until",
  "do",
  "time",
  "command",
  "builtin",
};

/// Whether [command] reads or writes a file the way the file tools would:
/// `cat`, `head`, `tail`, `nl`, `less` or `more` naming a file rather than
/// filtering a pipe, `sed` given a file or `-i`, or `echo`, `printf` or `cat`
/// writing one through a redirect. A guess for a reminder, never a gate.
bool isFileToolWork(String command) {
  const readers = {"cat", "head", "tail", "nl", "less", "more"};
  const writers = {"echo", "printf", "cat"};
  final tokens = _tokenize(command, <String>[]);
  var words = <String?>[];
  var piped = false;
  var redirected = false;
  var target = false;
  var outTarget = false;

  bool judge() {
    final rest = words.skipWhile((w) => w != null && _isAssignmentWord(w));
    final name = rest.firstOrNull?.split("/").last;
    if (name == null) return false;
    final args = rest.skip(1).whereType<String>();
    final operands = args.where((a) => !a.startsWith("-")).length;
    if (redirected && writers.contains(name)) return true;
    if (readers.contains(name)) return !piped && operands > 0;
    if (name == "sed") {
      return args.any((a) => a.startsWith("-i") || a == "--in-place") ||
          (!piped && operands >= 2);
    }
    return false;
  }

  for (final tok in tokens) {
    if (tok.kind == _TokKind.word) {
      if (target) {
        if (outTarget && _plainOf(tok) != "/dev/null") redirected = true;
        target = false;
      } else {
        words.add(_plainOf(tok));
      }
      continue;
    }
    switch (tok.text) {
      case "|" || "||" || "&&" || ";" || "&" || ";;" || "\n":
        if (judge()) return true;
        words = [];
        piped = tok.text == "|";
        redirected = false;
      case ">" || ">>" || "&>" || "&>>":
        target = true;
        outTarget = true;
      case "<" || "<<" || "<<<" || ">&" || "<&":
        target = true;
        outTarget = false;
    }
  }
  return judge();
}

// ---------------------------------------------------------------------------
// The parser. POSIX enough for the commands this app's models write: words,
// quotes, variables, redirects, pipes, sequencing operators, command and
// arithmetic substitutions, here-documents. Deliberately not a whole shell:
// anything outside this shape is left unread, not guessed at.
// ---------------------------------------------------------------------------

enum _TokKind { word, op, body }

/// A word is a list of pieces: [String]s for the literal text and
/// [_Substitution]s where a `$( … )` was read. Operators are their own text.
/// A separator and a here-document body carry their span of the source, and
/// a body the offset of the `<<` it belongs to: [_segmentsOf] cuts by them.
class _Tok {
  const _Tok.op(this.text, [this.at = 0])
    : kind = _TokKind.op,
      end = at + text.length,
      owner = 0,
      pieces = null;
  const _Tok.word(this.pieces)
    : kind = _TokKind.word,
      text = "",
      at = 0,
      end = 0,
      owner = 0;
  const _Tok.body(this.at, this.end, this.owner)
    : kind = _TokKind.body,
      text = "",
      pieces = null;
  final _TokKind kind;
  final String text;
  final int at;
  final int end;
  final int owner;
  final List<Object>? pieces;
}

class _Substitution {
  const _Substitution(this.source);
  final String source;
}

/// What a run of commands is made of, its separators dropped: every word
/// that is not a redirect's target, assignments included, and the redirects.
class _Pipeline {
  _Pipeline._(this.argv, this.redirects);

  factory _Pipeline._of(List<_Tok> tokens) {
    final argv = <List<Object>>[];
    final redirects = <_Redirect>[];
    var expectWord = false;
    for (final tok in tokens) {
      if (tok.kind == _TokKind.word) {
        if (expectWord) {
          final last = redirects.removeLast();
          // A duplication names a descriptor, or `-` to close one; anything
          // else after `>&` is a file it writes.
          final fdOnly =
              last.fdOnly && _descriptor.hasMatch(_plain(tok.pieces!) ?? "");
          redirects.add(_Redirect(tok.pieces!, last.fromInput, fdOnly));
          expectWord = false;
        } else {
          argv.add(tok.pieces!);
        }
        continue;
      }
      switch (tok.text) {
        case "||" || "&&" || "|" || ";" || "&" || ";;" || "\n":
          // A redirect cut off before its target (`>|`) keeps a null one:
          // the next command's first word is not it.
          expectWord = false;
        case ">" || ">>" || "&>" || "&>>":
          expectWord = true;
          redirects.add(const _Redirect(null, false, false));
        case ">&":
          expectWord = true;
          redirects.add(const _Redirect(null, false, true));
        case "<" || "<<" || "<<<":
          expectWord = true;
          redirects.add(const _Redirect(null, true, false));
        case "<&":
          expectWord = true;
          redirects.add(const _Redirect(null, true, true));
      }
    }
    return _Pipeline._(argv, redirects);
  }

  final List<List<Object>> argv;
  final List<_Redirect> redirects;
}

/// A redirect with its target as written, or [fdOnly] where it names a file
/// descriptor rather than a file.
class _Redirect {
  const _Redirect(this.target, this.fromInput, this.fdOnly);
  final List<Object>? target;
  final bool fromInput;
  final bool fdOnly;
}

/// An assignment is a word of name=value shape whose name is a valid variable
/// name — a shell name, letters, digits and underscores. A git config key is
/// not one: `include.path=x` is a command word to the shell, and it is `git
/// config`'s business, not an environment rewrite.
bool _isAssignmentWord(String word) {
  final eq = word.indexOf("=");
  if (eq <= 0) return false;
  return RegExp(r"^[A-Za-z_][A-Za-z0-9_]*$").hasMatch(word.substring(0, eq));
}

/// The word's whole text, where it has no substitutions in it. Null where it
/// does, because an assignment whose value is a substitution is not read here
/// as one — it is a word like any other.
String? _plainOf(_Tok tok) => _plain(tok.pieces!);

String? _plain(List<Object> pieces) =>
    pieces.every((piece) => piece is String) ? pieces.join() : null;

/// [_plain], except that a word led by a workspace variable is read as the
/// variable's name and the text after it. The app sets those last, after
/// every setting, to an absolute workspace path, so the word names a path
/// and never a flag — which is all a reading of the words needs. Only in
/// the lead: `-o$ENTOLI_CHAT_WORKSPACE/x` would make the variable part of a
/// flag, and stays unread.
String? _plainWord(List<Object> pieces) {
  if (pieces.firstOrNull case _Expansion(
    :final name,
  ) when workspaceVariableNames.contains(name)) {
    final rest = _plain(pieces.sublist(1));
    return rest == null ? null : "\$$name$rest";
  }
  return _plain(pieces);
}

final _descriptor = RegExp(r"^(\d+|-)$");

/// Splits [source] into words and operators. Incomplete — an unterminated
/// quote, a `$( ` never closed — appends to [reasons] and stops: the caller
/// leaves it unread rather than guessing what the rest meant.
///
/// A here-document's body is text, not shell: it is skipped, and only the
/// substitutions an unquoted delimiter leaves live in it come out, as a word
/// of the command it feeds, which ends after the body's closing line.
List<_Tok> _tokenize(String source, List<String> reasons) {
  final tokens = <_Tok>[];
  var pieces = <Object>[];
  var wordOpen = false;
  var quoted = false;
  // Set by `<<`: the next word is a delimiter, its body read at the newline.
  var delimiterNext = false;
  var delimiterAt = 0;
  var dash = false;
  final pending = <_Heredoc>[];

  // `2>`: the descriptor written against a redirect is the redirect's, not a
  // word of the command.
  void dropDescriptor() {
    if (wordOpen &&
        !quoted &&
        RegExp(r"^\d+$").hasMatch(_plain(pieces) ?? "")) {
      pieces = <Object>[];
      wordOpen = false;
    }
  }

  void flush() {
    if (wordOpen) {
      final word = _Tok.word(pieces);
      tokens.add(word);
      if (delimiterNext) {
        delimiterNext = false;
        final delimiter = _plainOf(word);
        if (delimiter == null) {
          reasons.add("a here-document delimiter with an expansion in it");
        }
        pending.add(
          _Heredoc(
            delimiter ?? "",
            at: delimiterAt,
            quoted: quoted,
            dash: dash,
          ),
        );
      }
    }
    pieces = <Object>[];
    wordOpen = false;
    quoted = false;
  }

  var i = 0;
  while (i < source.length) {
    final c = source[i];
    switch (c) {
      case " " || "\t" || "\r":
        flush();
        i++;
      case "\n":
        flush();
        if (delimiterNext) {
          reasons.add("a here-document with no delimiter");
          return tokens;
        }
        // After an operator that wants more, or before anything, a newline is
        // a line break rather than the end of a command.
        final last = tokens.lastOrNull;
        final carriesOn =
            last == null ||
            (last.kind == _TokKind.op && _carriesOn.contains(last.text));
        var end = i;
        if (pending.isNotEmpty) {
          final read = _readBodies(source, i + 1, pending, tokens, reasons);
          if (read == null) return tokens;
          pending.clear();
          end = read;
        }
        if (!carriesOn && end < source.length) tokens.add(_Tok.op("\n", end));
        i = end + 1;
      case ";" || "&" || "|" || "(" || ")":
        flush();
        final two = i + 1 < source.length ? source[i + 1] : "";
        if ((c == ";" || c == "&" || c == "|") && two == c) {
          tokens.add(_Tok.op(c + c, i));
          i += 2;
        } else if (c == "&" && two == ">") {
          tokens.add(
            _Tok.op(
              i + 2 < source.length && source[i + 2] == ">" ? "&>>" : "&>",
            ),
          );
          i += i + 2 < source.length && source[i + 2] == ">" ? 3 : 2;
        } else {
          tokens.add(_Tok.op(c, i));
          i++;
        }
      case ">":
        dropDescriptor();
        flush();
        if (i + 1 < source.length && source[i + 1] == ">") {
          tokens.add(_Tok.op(">>"));
          i += 2;
        } else if (i + 1 < source.length && source[i + 1] == "&") {
          tokens.add(_Tok.op(">&"));
          i += 2;
        } else {
          tokens.add(_Tok.op(">"));
          i++;
        }
      case "<":
        dropDescriptor();
        flush();
        final two = i + 1 < source.length ? source[i + 1] : "";
        final three = i + 2 < source.length ? source[i + 2] : "";
        if (two == "<" && three == "<") {
          tokens.add(const _Tok.op("<<<"));
          i += 3;
        } else if (two == "<") {
          tokens.add(const _Tok.op("<<"));
          delimiterNext = true;
          delimiterAt = i;
          // `<<-` strips leading tabs from the body and its closing line.
          dash = three == "-";
          i += dash ? 3 : 2;
        } else if (two == "&") {
          tokens.add(_Tok.op("<&"));
          i += 2;
        } else {
          tokens.add(_Tok.op("<"));
          i++;
        }
      case "\"":
        wordOpen = true;
        quoted = true;
        i++;
        while (i < source.length && source[i] != "\"") {
          if (source[i] == "\\" && i + 1 < source.length) {
            final next = source[i + 1];
            if (next == "\"" || next == "\\" || next == "\$" || next == "`") {
              pieces.add(next);
              i += 2;
              continue;
            }
          }
          if (source[i] == "\$") {
            final read = _readExpansion(source, i, reasons);
            if (read == null) return tokens;
            if (read.$1 is! String) pieces.add(read.$1);
            i = read.$2;
            continue;
          }
          pieces.add(source[i]);
          i++;
        }
        if (i >= source.length) {
          reasons.add("an unterminated double quote");
          return tokens;
        }
        i++;
      case "'":
        wordOpen = true;
        quoted = true;
        i++;
        final end = source.indexOf("'", i);
        if (end < 0) {
          reasons.add("an unterminated single quote");
          return tokens;
        }
        pieces.add(source.substring(i, end));
        i = end + 1;
      case "\$":
        final read = _readExpansion(source, i, reasons);
        if (read == null) return tokens;
        wordOpen = true;
        pieces.add(read.$1);
        i = read.$2;
      case "`":
        reasons.add("a backtick substitution");
        return tokens;
      case "#":
        if (!wordOpen) {
          final end = source.indexOf("\n", i);
          i = end < 0 ? source.length : end;
        } else {
          pieces.add(c);
          i++;
        }
      case "\\":
        if (i + 1 >= source.length) {
          reasons.add("a trailing backslash");
          return tokens;
        }
        // A line continuation joins the lines; it is no character at all.
        if (source[i + 1] != "\n") {
          wordOpen = true;
          quoted = true;
          pieces.add(source[i + 1]);
        }
        i += 2;
      default:
        wordOpen = true;
        pieces.add(c);
        i++;
    }
  }
  flush();
  if (delimiterNext || pending.isNotEmpty) {
    reasons.add("a here-document with no closing delimiter");
  }
  return tokens;
}

/// What a newline after them continues rather than ends.
const _carriesOn = {"|", "||", "&&", ";", "&", ";;", "(", "\n"};

class _Heredoc {
  const _Heredoc(
    this.delimiter, {
    required this.at,
    required this.quoted,
    required this.dash,
  });
  final String delimiter;

  /// Where its `<<` is, which decides the segment the body goes back on.
  final int at;

  /// A quoted delimiter leaves the body inert; an unquoted one still runs the
  /// substitutions in it.
  final bool quoted;
  final bool dash;
}

/// Reads the bodies of [pending], in order, starting at [i]: the line after
/// the one that named them. Returns the end of the last closing line, or null
/// where one never closes. Each body goes into [tokens] as its span, from the
/// newline before it to the end of its closing line; an unquoted body's
/// substitutions follow it as one word, so the parse walks them like any
/// other.
int? _readBodies(
  String source,
  int i,
  List<_Heredoc> pending,
  List<_Tok> tokens,
  List<String> reasons,
) {
  for (final doc in pending) {
    final start = i;
    int? bodyEnd;
    while (bodyEnd == null && i < source.length) {
      final newline = source.indexOf("\n", i);
      final lineEnd = newline < 0 ? source.length : newline;
      var from = i;
      while (doc.dash && from < lineEnd && source[from] == "\t") {
        from++;
      }
      if (lineEnd - from == doc.delimiter.length &&
          source.startsWith(doc.delimiter, from)) {
        bodyEnd = i;
      }
      i = lineEnd + 1;
    }
    if (bodyEnd == null) {
      reasons.add("a here-document with no closing ${doc.delimiter}");
      return null;
    }
    tokens.add(_Tok.body(start - 1, i - 1, doc.at));
    if (doc.quoted) continue;
    final body = source.substring(start, bodyEnd);
    final live = <Object>[];
    for (var j = 0; j < body.length;) {
      switch (body[j]) {
        case "\\":
          j += 2;
        case "`":
          reasons.add("a backtick substitution");
          return null;
        case "\$":
          final read = _readExpansion(body, j, reasons);
          if (read == null) return null;
          if (read.$1 is _Substitution) live.add(read.$1);
          j = read.$2;
        default:
          j++;
      }
    }
    if (live.isNotEmpty) tokens.add(_Tok.word(live));
  }
  return i - 1;
}

/// Reads one `$…` starting at [i] (where the `\$` is). Returns the piece —
/// a [String] for a plain expansion, a [_Substitution] for `$( … )` — and the
/// index past it. An expansion is carried as the name read, never as a value:
/// a parse that guesses values is a parse that lies.
(Object, int)? _readExpansion(String source, int i, List<String> reasons) {
  i++; // past '$'
  if (i >= source.length) return ("", i);
  final c = source[i];
  if (c == "(") {
    var depth = 0;
    final inner = StringBuffer();
    while (i < source.length) {
      final ch = source[i];
      if (ch == "(") depth++;
      if (ch == ")") {
        depth--;
        if (depth == 0) {
          i++;
          break;
        }
      }
      inner.write(ch);
      i++;
    }
    if (depth != 0) {
      reasons.add("an unterminated \$( ) substitution");
      return null;
    }
    return (_Substitution(inner.toString()), i);
  }
  if (c == "{") {
    final end = source.indexOf("}", i);
    if (end < 0) {
      reasons.add("an unterminated \${ } expansion");
      return null;
    }
    final inner = source.substring(i + 1, end);
    // `${VAR:-word}` and friends: the word side is text the parse keeps, the
    // name is what it reads. Either way it is one opaque piece — no value is
    // resolved.
    return (_Expansion.text(inner), end + 1);
  }
  final name = _expansionName.matchAsPrefix(source, i);
  if (name == null) return ("", i + 1);
  return (_Expansion.text(name.group(0)!), name.end);
}

final _expansionName = RegExp(r"[A-Za-z_][A-Za-z0-9_]*|[0-9@*#?$!_-]");

/// A plain `$NAME` / `${…}` expansion, carried as its own text.
class _Expansion {
  const _Expansion.text(this.name);
  final String name;
}
