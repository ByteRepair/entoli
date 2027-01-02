import "dart:async";

import "package:flutter/foundation.dart" show ValueListenable, ValueNotifier;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_shell/entoli_shell.dart" show CliProcess, cliOpenMarker;

import "account.dart";

/// One sign-in of a CLI's program, run the way the program runs its own: it
/// prints a page to sign in on, waits while the user does, stores what the
/// page gave it — where every later session of it finds it — and exits 0.
///
/// Apart from `CliProvider` rather than a method on it, since this holds a
/// process for as long as the user takes, and the provider is a value.
class CliSignIn implements AccountSignIn {
  /// [process] is the program started on its sign-in on a terminal: one that
  /// asks for a code reads it as keys from one, and takes nothing written to
  /// a pipe. [signedIn] asks the program's own status, and [stop] ends it.
  /// Where [waitsForAsk], a link only printed waits out [askGrace] for the
  /// page the program may yet ask to open.
  CliSignIn(
    this._process, {
    required Future<bool> Function() signedIn,
    required this._stop,
    required this._waitsForAsk,
  }) {
    _subs = [
      _process.lines.listen(_scan),
      // Error output comes in chunks rather than lines, so it is read a
      // whole line at a time: a link split between two chunks is not taken
      // at its first half.
      _process.errors.listen((chunk) => _scan(_errors.add(chunk))),
    ];
    final ended = _process.exitCode.then((code) {
      final said = _errors.rest.trim();
      _scan(said);
      _grace?.cancel();
      for (final sub in _subs) {
        unawaited(sub.cancel());
      }
      return (code: code, said: said);
    });
    pageDone = ended.then((e) => e.code == 0 && !_cancelled);
    result = ended.then((e) async {
      final done = await pageDone && await signedIn();
      if (!done) {
        _failure =
            "sign-in exited ${e.code}${e.said.isEmpty ? "" : ":\n${e.said}"}";
        logFailure("cli", _failure!);
      }
      return done;
    });
  }

  final CliProcess _process;
  final Future<void> Function() _stop;
  final bool _waitsForAsk;
  late final List<StreamSubscription<String>> _subs;
  final _errors = _Lines();
  final _page = ValueNotifier<SignInPage?>(null);

  /// How long a link only printed is held, where the app is the browser, for
  /// the page the program may yet ask to open: asking starts a script in the
  /// phone's Linux, seconds under an emulator.
  static const askGrace = Duration(seconds: 5);
  Timer? _grace;

  var _cancelled = false;

  String? _failure;

  /// What the program said on its error output as it ended, for a failed
  /// sign-in to explain itself; null once it succeeded.
  @override
  Phrase? get failure => switch (_failure) {
    final said? => Verbatim(said),
    null => null,
  };

  /// The page it asked to open, where its browser is the app's
  /// ([cliOpenMarker]), since that page's callback finishes the sign-in with
  /// no code to paste; else the first link it prints. Either may come first,
  /// so a printed link waits out [askGrace], and one asked for even later
  /// replaces it.
  @override
  ValueListenable<SignInPage?> get page => _page;

  /// Whether the program exited 0 of itself: the page's callback reached
  /// it and it stored what it was given. Its own status, which [result]
  /// waits on, is seconds more under an emulator.
  @override
  late final Future<bool> pageDone;

  /// Whether the program exited 0, and its own status says it is signed in.
  @override
  late final Future<bool> result;

  @override
  void answer(String code) => _process.writeLine(code.trim());

  @override
  Future<void> cancel() {
    _cancelled = true;
    return _stop();
  }

  void _scan(String text) {
    final asked = _asked.firstMatch(text)?[1];
    if (asked != null) {
      _grace?.cancel();
      _page.value = (url: Uri.parse(asked), asked: true, code: null);
      return;
    }
    if (_page.value != null || _grace != null) return;
    final link = _link.firstMatch(text)?[0];
    if (link == null) return;
    final printed = (url: Uri.parse(link), asked: false, code: null);
    if (_waitsForAsk) {
      _grace = Timer(askGrace, () => _page.value = printed);
    } else {
      _page.value = printed;
    }
  }

  /// A page the program's browser was asked to open.
  static final _asked = RegExp("$cliOpenMarker (${_link.pattern})");

  /// A link up to whatever cannot be in one: space, a quote, an angle
  /// bracket, or the escape that starts a terminal colour.
  static final _link = RegExp("https://[^\\s\"'<>\\x1b]+");
}

/// A stream that comes in chunks, read a whole line at a time: only the
/// line not yet ended is kept.
class _Lines {
  var _pending = "";

  String get rest => _pending;

  /// [chunk] added: the lines it ends, and nothing of the one it leaves open.
  String add(String chunk) {
    final text = _pending + chunk;
    final end = text.lastIndexOf("\n");
    if (end < 0) {
      _pending = text;
      return "";
    }
    _pending = text.substring(end + 1);
    return text.substring(0, end);
  }
}
